"""Session driver for the GUI bridge.

Replaces ``session.repl()`` for GUI runs. It cannot reuse it: ``repl`` calls
``input(_PROMPT)`` (``apodex/session.py``), which would consume the control
channel this module reads commands from.

One process serves one session for its whole life, multi-turn, so history and
the module-level todo store (``apodex/todo.py``) stay coherent. It deliberately
does *not* serve two sessions: that store is a process-global.
"""

from __future__ import annotations

import asyncio
import contextlib
import os
from typing import Any

from apodex.bridge.approver import JsonlApprover
from apodex.bridge.control import ControlChannel
from apodex.bridge.observer import BridgeDeltaObserver
from apodex.bridge.protocol import EventWriter
from apodex.bridge.sink import JsonlSink
from apodex.observers import Decision
from apodex.run_layout import run_dir

# ``(auto_approve, auto_for_me)`` per mode. The one place that knows the runtime
# models this axis as two booleans; mirrored by ``PermissionMode.bridgeFlags`` in
# the macOS client.
#
# ``bypass`` sets both rather than only ``auto_for_me`` so that a client and a
# runtime at different versions degrade to ``auto``, never to ``ask``.
#
# No mode disables the hard denylist: writes outside the working directory and
# destructive system commands are refused throughout (``apodex/agent_tools.py``).
_PERMISSION_FLAGS: dict[str, tuple[bool, bool]] = {
    "ask": (False, False),
    "auto": (True, False),
    "bypass": (True, True),
}


class StopController:
    """Cooperative stop, landed at a turn boundary.

    ``pause_check`` is probed by the engine *after* ``on_turn_complete``
    (``frontier_agent/core/runtime/loop/agent_loop.py``), so the per-turn
    checkpoint is already written when the pause is honoured — a stopped run is
    resumable from the last completed turn, with partial work intact.

    This is why Stop is not SIGINT. A signal raises ``CancelledError``, which
    gets one bounded observer-teardown pass and loses the current turn.
    """

    def __init__(self) -> None:
        self._stop = asyncio.Event()

    def request(self) -> None:
        self._stop.set()

    def clear(self) -> None:
        self._stop = asyncio.Event()

    @property
    def requested(self) -> bool:
        return self._stop.is_set()

    async def should_pause(self) -> bool:
        """The ``PauseCheckHook``: ``Callable[[], Awaitable[bool]]``."""
        return self._stop.is_set()


class BridgeRunner:
    """Owns the session, the control channel, and one task at a time."""

    def __init__(self, session: Any, writer: EventWriter, sink: JsonlSink,
                 approver: JsonlApprover) -> None:
        self.session = session
        self.w = writer
        self.sink = sink
        self.approver = approver
        self.control = ControlChannel(writer)
        self.stop = StopController()
        self._task: asyncio.Task[None] | None = None

        self.control.on("task", self._cmd_task)
        self.control.on("approval_response", self._cmd_approval)
        self.control.on("steer", self._cmd_steer)
        self.control.on("stop", self._cmd_stop)
        self.control.on("shutdown", self._cmd_shutdown)
        self.control.on("ping", self._cmd_ping)
        self.control.on("set_permission_mode", self._cmd_permission_mode)
        self.browser_relay = None
        if os.environ.get("FRONTIER_AGENT_BROWSER_TRANSPORT") == "desktop_pipe":
            from frontier_agent.infra.desktop_browser_relay import DesktopBrowserRelay, install

            self.browser_relay = DesktopBrowserRelay(writer.emit)
            install(self.browser_relay)
            self.control.on("browser_response", self._cmd_browser_response)

    # ── lifecycle ────────────────────────────────────────────────────────
    def emit_hello(self) -> None:
        """Announce identity and the paths the GUI needs.

        ``outputs_dir`` comes from the environment variable the session itself
        sets (``_activate_session_outputs``), never from a hand-built path —
        the layout differs between native and container runs, and the GUI's
        "Reveal in Finder" must point at the real host directory.
        """
        session_id = getattr(self.session, "session_id", "")
        try:
            rd = str(run_dir(session_id, self.session.cwd, create=False))
        except Exception:
            rd = ""
        self.w.emit(
            "hello",
            {
                "pid": os.getpid(),
                "session_id": session_id,
                "cwd": getattr(self.session, "cwd", ""),
                "mode": getattr(self.session, "mode", ""),
                "model": getattr(getattr(self.session, "cfg", None), "model", ""),
                "run_dir": rd,
                "outputs_dir": os.environ.get("FRONTIER_AGENT_OUTPUTS_DIR", ""),
                "host_outputs_dir": os.environ.get("APODEX_HOST_OUTPUTS_DIR", ""),
                "trace_path": getattr(self.session, "trace_path", ""),
                "sandbox": os.environ.get("SANDBOX_BACKEND", ""),
                "auto_approve": bool(getattr(self.approver, "auto_approve", False)),
                "permission_mode": self._permission_mode(),
            },
        )

    def _permission_mode(self) -> str:
        """The two approver booleans collapsed to one name for the GUI.

        Reverse lookup against ``_PERMISSION_FLAGS`` so the mapping is stated
        once. An unrecognised pair — settings.json can set ``auto_for_me`` alone —
        reports the closest weaker mode rather than inventing a name.
        """
        flags = (
            bool(getattr(self.approver, "auto_approve", False)),
            bool(getattr(self.approver, "auto_for_me", False)),
        )
        for mode, candidate in _PERMISSION_FLAGS.items():
            if candidate == flags:
                return mode
        return "bypass" if flags[1] else "auto"

    async def serve(self, initial_task: str | None = None) -> int:
        """Run until shutdown. Returns the process exit code."""
        self.emit_hello()
        try:
            if initial_task:
                self._start_task(initial_task)
            await self.control.run()
            # EOF/shutdown means the GUI is gone, unlike the cooperative Stop
            # button. No human can answer an approval and no browser host can
            # reply now. Cancel the live loop so teardown can reap its tools.
            self.approver.cancel_all(reason="shutdown")
            if self._task is not None and not self._task.done():
                self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._await_current_task()
        finally:
            self.approver.cancel_all()
            if self.browser_relay is not None:
                from frontier_agent.infra.desktop_browser_relay import install

                install(None)
            self.w.emit("exit", {"code": 0})
        return 0

    # ── task management ──────────────────────────────────────────────────
    def _start_task(self, text: str) -> None:
        self.stop.clear()
        self._task = asyncio.create_task(self._run_task(text))

    async def _run_task(self, text: str) -> None:
        self.w.emit("task_begin", {"text": text})
        cancelled = False
        try:
            await self.session.run_task(text)
        except asyncio.CancelledError:
            cancelled = True
            raise
        except Exception as exc:
            self.w.emit("error", {"msg": f"task failed: {exc}"})
        finally:
            with contextlib.suppress(Exception):
                self.sink.emit_usage()
            self.w.emit("task_end", {"stopped": self.stop.requested, "cancelled": cancelled})

    async def _await_current_task(self) -> None:
        """Let an in-flight task finish landing, then drop the reference."""
        task, self._task = self._task, None
        if task is None or task.done():
            return
        self.stop.request()
        with contextlib.suppress(Exception):
            await task

    # ── command handlers ─────────────────────────────────────────────────
    async def _cmd_task(self, command: dict[str, Any]) -> None:
        text = str(command.get("text", "")).strip()
        if not text:
            self.w.emit("error", {"msg": "task requires non-empty 'text'"})
            return
        if self._task is not None and not self._task.done():
            # A run is active: queue it as steering rather than starting a
            # second loop. Concurrency is not available — the todo store is a
            # process-global (``apodex/todo.py``).
            await self._cmd_steer({"text": text})
            return
        attachments = command.get("attachments")
        if isinstance(attachments, list) and attachments:
            await self._attach(attachments)
        self._start_task(text)

    async def _attach(self, paths: list[Any]) -> None:
        manager = getattr(self.session, "attachments", None)
        if manager is None:
            return
        try:
            added = manager.attach_many([str(p) for p in paths])
        except Exception as exc:
            self.w.emit("error", {"msg": f"attach failed: {exc}"})
            return
        self.w.emit(
            "attachments",
            {
                "items": [
                    {
                        "relative_path": getattr(a, "relative_path", ""),
                        "agent_path": getattr(a, "agent_path", ""),
                        "size": getattr(a, "size", 0),
                    }
                    for a in added
                ]
            },
        )

    async def _cmd_approval(self, command: dict[str, Any]) -> None:
        request_id = str(command.get("id", ""))
        decision = Decision(
            approved=bool(command.get("approved", False)),
            feedback=str(command.get("feedback", "")),
            remember=bool(command.get("remember", False)),
        )
        if not self.approver.resolve(request_id, decision):
            # A click can cross an approval timeout/stop notification in flight.
            # Ignore it without turning an otherwise valid task into a failure.
            self.w.emit("note", {"msg": f"ignored stale approval {request_id!r}"})

    async def _cmd_steer(self, command: dict[str, Any]) -> None:
        """Queue an instruction for the next safe turn boundary."""
        text = str(command.get("text", "")).strip()
        if not text:
            return
        inbox = getattr(self.session, "_inbox", None)
        if inbox is None:
            self.w.emit("error", {"msg": "no active run to steer"})
            return
        try:
            inbox.enqueue(text)
        except Exception as exc:
            self.w.emit("error", {"msg": f"steer failed: {exc}"})
            return
        self.w.emit("queued", {"text": text})

    async def _cmd_stop(self, command: dict[str, Any]) -> None:
        if self._task is None or self._task.done():
            self.w.emit("note", {"msg": "nothing running"})
            return
        self.stop.request()
        self.approver.cancel_all(reason="stopped")
        self.w.emit("stopping", {})

    async def _cmd_shutdown(self, command: dict[str, Any]) -> None:
        self.stop.request()
        self.control.request_shutdown()

    async def _cmd_ping(self, command: dict[str, Any]) -> None:
        self.w.emit("pong", {"echo": command.get("echo", "")})

    async def _cmd_browser_response(self, command: dict[str, Any]) -> None:
        if self.browser_relay is not None:
            self.browser_relay.resolve(command)

    async def _cmd_permission_mode(self, command: dict[str, Any]) -> None:
        """Switch how much gets confirmed, effective on the next tool call.

        Mutating the approver is enough: ``TerminalObserver.on_tool_start`` reads
        ``auto_for_me`` off it per call and ``confirm`` reads ``auto_approve`` per
        call, so a mode set mid-run applies to the rest of that run without
        restarting the child.

        Already-pending requests are deliberately left alone. Resolving them here
        would approve a call the user is still looking at.
        """
        mode = str(command.get("mode", "")).strip().lower()
        flags = _PERMISSION_FLAGS.get(mode)
        if flags is None:
            self.w.emit("error", {"msg": f"unknown permission mode {mode!r}"})
            return
        self.approver.auto_approve, self.approver.auto_for_me = flags
        self.w.emit("permission_mode", {"mode": mode, "pending": self.approver.pending_count})


def build_bridge(
    session: Any,
    *,
    auto_approve: bool = False,
    permission_mode: str | None = None,
) -> tuple[BridgeRunner, EventWriter]:
    """Wire a session for GUI operation and return its runner.

    Mirrors what the TUI does at ``apodex/tui/app.py`` — swap ``session.r`` and
    ``session.approver``, then let the existing ``TerminalObserver`` drive both.

    ``permission_mode`` wins over ``auto_approve`` when both are given: the mode
    is the newer, more specific axis, and ``--yes`` remains the shorthand for
    ``auto``. An unknown name falls back to ``auto_approve`` rather than raising,
    so a newer client cannot make an older runtime fail to start.
    """
    flags = _PERMISSION_FLAGS.get(permission_mode or "", (auto_approve, False))

    writer = EventWriter()
    writer.capture_stdout()

    sink = JsonlSink(writer)
    approver = JsonlApprover(writer, auto_approve=flags[0], auto_for_me=flags[1])
    session.r = sink
    session.approver = approver

    runner = BridgeRunner(session, writer, sink, approver)
    # The two front-end extension points on ``TaskRunnerMixin``. Both paths
    # (generic loop and native workflow) read these, so Stop and delta
    # provenance work identically in ReAct and Agent Team modes.
    session.bridge_observers = (BridgeDeltaObserver(writer),)
    session.bridge_pause_check = runner.stop.should_pause
    return runner, writer


__all__ = ["BridgeRunner", "StopController", "build_bridge"]
