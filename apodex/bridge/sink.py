"""A ``Renderer``-shaped sink that emits JSONL events instead of drawing.

The output seam in ``apodex`` is pure duck typing — there is no Protocol or ABC.
``TuiSink`` proves the pattern: it is a drop-in for ``Renderer`` that does not
subclass it (``apodex/tui/sink.py``). This class is the third implementation,
targeting a native GUI over a pipe.

Two deliberate no-ops: ``thinking_delta`` and ``content_delta``. Both receive a
bare string, but the GUI needs the ``turn`` / ``attempt_id`` / ``attempt_index``
that only ``LLMDeltaContext`` carries — without them it cannot discard deltas
from a retry attempt the engine later threw away. Those two events are emitted
by :class:`~apodex.bridge.observer.BridgeDeltaObserver` instead, which sees the
context object directly.
"""

from __future__ import annotations

import contextlib
from typing import Any

from apodex.bridge.protocol import EventWriter


def _todo_items(items: list[Any]) -> list[dict[str, Any]]:
    """Normalise todo entries to plain dicts.

    Mirrors ``Renderer.todos``, which reads these fields off each item with
    ``getattr`` defaults rather than assuming a type — the same list carries
    local ``todo_write`` items and Agent Team task-board rows.
    """
    out: list[dict[str, Any]] = []
    for it in items:
        out.append(
            {
                "content": str(getattr(it, "content", it)),
                "status": str(getattr(it, "status", "pending")),
                "glyph": str(getattr(it, "glyph", "")),
                "id": str(getattr(it, "id", "")),
                "owner": str(getattr(it, "owner", "")),
            }
        )
    return out


def _change_rows(stats: list[Any]) -> list[dict[str, Any]]:
    """Normalise ``(path, added, removed)`` triples into dicts."""
    rows: list[dict[str, Any]] = []
    for row in stats:
        try:
            path, added, removed = row
        except (TypeError, ValueError):
            continue
        rows.append({"path": str(path), "added": int(added), "removed": int(removed)})
    return rows


class JsonlSink:
    """Drop-in for ``Renderer`` that writes JSONL events to the GUI.

    Every method is synchronous and returns ``None``, matching ``Renderer``.
    Signatures are copied verbatim — ``TerminalObserver`` introspects them with
    ``_accepts_keyword`` before passing ``call_id``, so a drifted signature
    silently loses data rather than raising.
    """

    def __init__(self, writer: EventWriter) -> None:
        self.w = writer
        self.verbose = True
        self._usage: Any = None
        self._window = 0

    # ── usage / modes ────────────────────────────────────────────────────
    def set_usage(self, usage: Any, window: int) -> None:
        """Keep the live ``Usage`` so turn boundaries can report token state."""
        self._usage = usage
        self._window = window

    def set_verbose(self, on: bool) -> None:
        self.verbose = on

    def emit_usage(self) -> None:
        """Emit a ``usage`` event from the retained ``Usage``, if any.

        Called at turn boundaries by the runner rather than by the engine —
        ``Renderer`` only reads this state when it paints a footer.
        """
        if self._usage is None:
            return
        payload: dict[str, Any] = {}
        usage: Any = self._usage
        # ``Usage`` is imported lazily elsewhere and reaches us as ``Any``; the
        # getattr dance keeps this working against a stub in tests, where the
        # session is a ``SimpleNamespace``.
        to_dict: Any = getattr(usage, "to_dict", None)
        if callable(to_dict):
            with contextlib.suppress(Exception):
                payload["usage"] = to_dict()
        total: Any = getattr(usage, "total", None)
        if callable(total):
            with contextlib.suppress(Exception):
                # Bound through an ``Any`` local: ``callable()`` narrows to a
                # callable returning ``object``, which ``int()`` rejects.
                total_value: Any = total()
                payload["total"] = int(total_value)
        if self._window:
            pct: Any = getattr(usage, "context_pct_left", None)
            if callable(pct):
                with contextlib.suppress(Exception):
                    payload["context_pct_left"] = pct(self._window)
            payload["window"] = self._window
        self.w.emit("usage", payload)

    # ── spinner (no-ops: the GUI drives its own progress) ─────────────────
    def working_on(self) -> None:
        self.w.emit("working", {"active": True})

    def working_off(self) -> None:
        self.w.emit("working", {"active": False})

    # ── chrome ───────────────────────────────────────────────────────────
    def banner(self, *, model: str, cwd: str, auto_approve: bool, mode: str = "coding") -> None:
        self.w.emit(
            "banner",
            {"model": model, "cwd": cwd, "auto_approve": auto_approve, "mode": mode},
        )

    def rule(self) -> None:
        self.w.emit("rule")

    def echo_user(self, text: str) -> None:
        self.w.emit("echo_user", {"text": text})

    # ── streaming ────────────────────────────────────────────────────────
    def thinking_delta(self, s: str) -> None:
        """No-op. See the module docstring: ``BridgeDeltaObserver`` emits these."""

    def content_delta(self, s: str) -> None:
        """No-op. See the module docstring: ``BridgeDeltaObserver`` emits these."""

    def end_turn_text(self) -> None:
        self.w.emit("turn_end")

    def turn_text_fallback(self, ai_text: str, thinking: str) -> None:
        """Whole-turn text from a provider that did not stream."""
        self.w.emit("turn_text", {"ai_text": ai_text, "thinking": thinking})

    # ── tools ────────────────────────────────────────────────────────────
    def activity_call(self, name: str, args: dict, *, call_id: str = "") -> None:
        self.w.emit("activity", {"kind": "call", "name": name, "args": args, "call_id": call_id})

    def tool_call(
        self, name: str, args: dict, risk_reason: str = "", danger: bool = False,
        *, call_id: str = "",
    ) -> None:
        self.w.emit(
            "tool_call",
            {
                "name": name,
                "args": args,
                "risk_reason": risk_reason,
                "danger": danger,
                "call_id": call_id,
            },
        )

    def diff_preview(self, diff_text: str, *, stats: tuple[int, int] | None = None) -> None:
        payload: dict[str, Any] = {"diff_text": diff_text}
        if stats is not None:
            payload["added"], payload["removed"] = int(stats[0]), int(stats[1])
        self.w.emit("diff", payload)

    def activity_result(
        self, name: str, *, call_id: str = "", is_error: bool,
        ms: int = 0, outcome: str = "",
    ) -> None:
        self.w.emit(
            "activity",
            {
                "kind": "result",
                "name": name,
                "call_id": call_id,
                "is_error": is_error,
                "ms": ms,
                "outcome": outcome,
            },
        )

    def tool_result(
        self, name: str, result: str, *, is_error: bool, ms: int = 0,
        call_id: str = "",
    ) -> None:
        body = result if isinstance(result, str) else str(result)
        self.w.emit(
            "tool_result",
            {
                "name": name,
                "result": body,
                "is_error": is_error,
                "ms": ms,
                "call_id": call_id,
            },
        )

    # ── panels ───────────────────────────────────────────────────────────
    def todos(self, items: list) -> None:
        self.w.emit("todos", {"items": _todo_items(items)})

    def changes(self, stats: list) -> None:
        self.w.emit("changes", {"stats": _change_rows(stats)})

    def plan_review(self, plan: str) -> None:
        self.w.emit("plan_review", {"plan": plan})

    # ── terminal states ──────────────────────────────────────────────────
    def final(self, text: str, *, turns: int = 0, tool_calls: int = 0, stopped_by: str = "") -> None:
        self.w.emit(
            "final",
            {"text": text, "turns": turns, "tool_calls": tool_calls, "stopped_by": stopped_by},
        )

    def incomplete(
        self, text: str, *, turns: int = 0, tool_calls: int = 0, stopped_by: str = "",
    ) -> None:
        self.w.emit(
            "incomplete",
            {"text": text, "turns": turns, "tool_calls": tool_calls, "stopped_by": stopped_by},
        )

    # ── messages ─────────────────────────────────────────────────────────
    def note(self, msg: str) -> None:
        self.w.emit("note", {"msg": msg})

    def queued(self, text: str) -> None:
        self.w.emit("queued", {"text": text})

    def error(self, msg: str) -> None:
        self.w.emit("error", {"msg": msg})

    def llm_failure(self, msg: str, *, configuration_error: bool = False) -> None:
        self.w.emit("llm_failure", {"msg": msg, "configuration_error": configuration_error})


__all__ = ["JsonlSink"]
