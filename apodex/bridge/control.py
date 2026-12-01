"""The inbound half of the bridge: commands from the GUI.

Reads newline-delimited JSON from stdin and dispatches. stdin is safe to own
here, which is worth recording because it looks contested at first glance:

* ``SteerInbox.attach()`` returns ``False`` when ``not sys.stdin.isatty()``
  (``apodex/steer.py``), and a pipe is not a TTY — so the type-ahead reader
  never registers an ``add_reader`` and there is nothing to race against.
* ``JsonlApprover`` does not inherit ``Approver._ask``, so the no-TTY
  ``input("")`` fallback that *would* eat this stream is never reachable.

EOF means the GUI is gone: shut down rather than block forever. ``os.getppid()``
is polled as a belt-and-braces check for a force-quit that leaves the pipe open
in some other process.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
import sys
import threading
from collections.abc import Awaitable, Callable
from typing import Any

from apodex.bridge.protocol import EventWriter

#: How often to check whether our parent (the GUI) is still alive.
_ORPHAN_POLL_S = 2.0

# Prompts and browser results share this channel. JSON-escaped Chinese text can
# exceed asyncio's 64 KiB default with only a few pages of pasted material.
_MAX_COMMAND_BYTES = 16 * 1024 * 1024

CommandHandler = Callable[[dict[str, Any]], Awaitable[None]]


class ControlChannel:
    """Decodes stdin commands and dispatches them to registered handlers."""

    def __init__(self, writer: EventWriter) -> None:
        self.w = writer
        self._handlers: dict[str, CommandHandler] = {}
        self._shutdown = asyncio.Event()
        self._orphan_task: asyncio.Task[None] | None = None

    # ── registration ─────────────────────────────────────────────────────
    def on(self, command: str, handler: CommandHandler) -> None:
        self._handlers[command] = handler

    @property
    def shutting_down(self) -> bool:
        return self._shutdown.is_set()

    def request_shutdown(self) -> None:
        self._shutdown.set()

    async def wait_shutdown(self) -> None:
        await self._shutdown.wait()

    # ── reading ──────────────────────────────────────────────────────────
    async def _stdin_reader(self) -> asyncio.StreamReader:
        """Wrap stdin in a StreamReader without a thread.

        ``connect_read_pipe`` keeps everything on the event loop, so a blocked
        read cannot wedge a worker thread and the reader dies with the loop.
        """
        loop = asyncio.get_running_loop()
        reader = asyncio.StreamReader(limit=_MAX_COMMAND_BYTES)
        if os.name == "nt":
            # Windows anonymous stdin pipes cannot be registered with IOCP.
            # Bootstrap and pump both use raw fd reads: no prefetched commands
            # are lost, and no BufferedReader lock survives interpreter shutdown
            # while the GUI still holds the input pipe open.
            def pump() -> None:
                try:
                    while data := os.read(0, 65536):
                        loop.call_soon_threadsafe(reader.feed_data, data)
                    loop.call_soon_threadsafe(reader.feed_eof)
                except (OSError, RuntimeError):
                    if not loop.is_closed():
                        loop.call_soon_threadsafe(reader.feed_eof)
            threading.Thread(target=pump, name="fa-control-stdin", daemon=True).start()
            return reader
        await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
        return reader

    async def _watch_parent(self) -> None:
        """Set shutdown if the GUI process disappears.

        A force-quit can leave the pipe held open elsewhere, so EOF alone is not
        a reliable orphan signal. Reparenting to init (ppid 1) is.
        """
        original = os.getppid()
        while not self._shutdown.is_set():
            await asyncio.sleep(_ORPHAN_POLL_S)
            ppid = os.getppid()
            if ppid != original or ppid == 1:
                self.w.emit("note", {"msg": "parent process gone; shutting down"})
                self._shutdown.set()
                return

    async def run(self) -> None:
        """Read and dispatch until EOF, ``shutdown``, or an orphaned parent."""
        try:
            reader = await self._stdin_reader()
        except Exception as exc:
            self.w.emit("error", {"msg": f"cannot read control channel: {exc}"})
            self._shutdown.set()
            return

        self._orphan_task = asyncio.create_task(self._watch_parent())
        reading = asyncio.create_task(self._read_commands(reader))
        shutdown = asyncio.create_task(self._shutdown.wait())
        try:
            done, _ = await asyncio.wait((reading, shutdown), return_when=asyncio.FIRST_COMPLETED)
            if reading in done:
                await reading
        finally:
            self._shutdown.set()
            for task in (reading, shutdown):
                task.cancel()
            await asyncio.gather(reading, shutdown, return_exceptions=True)
            if self._orphan_task is not None:
                self._orphan_task.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await self._orphan_task
                self._orphan_task = None

    async def _read_commands(self, reader: asyncio.StreamReader) -> None:
        discarding = False
        while not self._shutdown.is_set():
            try:
                line = await reader.readuntil(b"\n")
            except asyncio.LimitOverrunError as exc:
                # Drop the ENTIRE oversized frame, including fragments that
                # happen to be valid JSON, before accepting another command.
                await reader.readexactly(exc.consumed)
                if not discarding:
                    self.w.emit("error", {"msg": f"command exceeds {_MAX_COMMAND_BYTES} bytes"})
                discarding = True
                continue
            except asyncio.IncompleteReadError as exc:
                line = exc.partial
                if not line:
                    self.w.emit("note", {"msg": "control channel closed"})
                    self._shutdown.set()
                    return
            if discarding:
                discarding = False
                continue
            await self._dispatch(line)

    async def _dispatch(self, raw: bytes) -> None:
        """Decode and route one line. Malformed input is reported, not fatal."""
        text = raw.decode("utf-8", errors="replace").strip()
        if not text:
            return
        try:
            command = json.loads(text)
        except ValueError:
            self.w.emit("error", {"msg": "malformed command (not JSON)"})
            return
        if not isinstance(command, dict):
            self.w.emit("error", {"msg": "malformed command (not an object)"})
            return

        name = str(command.get("t", ""))
        handler = self._handlers.get(name)
        if handler is None:
            self.w.emit("error", {"msg": f"unknown command {name!r}"})
            return
        try:
            await handler(command)
        except Exception as exc:  # a bad command must not kill the session
            self.w.emit("error", {"msg": f"command {name!r} failed: {exc}"})


__all__ = ["CommandHandler", "ControlChannel"]
