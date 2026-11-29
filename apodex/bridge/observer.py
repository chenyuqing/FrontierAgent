"""Engine observers that feed the GUI what a ``Renderer`` cannot express.

``JsonlSink`` covers everything the terminal renderer draws, but two kinds of
information never reach it:

* **Delta provenance.** ``Renderer.thinking_delta(s)`` / ``content_delta(s)``
  take a bare string. The engine knows the ``turn``, ``attempt_id`` and
  ``attempt_index`` each delta belongs to, and deltas from an attempt the engine
  later *discards* do arrive — that is precisely why those fields exist. A GUI
  that cannot tell them apart will render retried text twice.
* **Turn boundaries.** The GUI needs "turn N of max" for its progress display
  before the turn produces any output, so it can show motion during a long
  first token.
"""

from __future__ import annotations

from apodex.bridge.protocol import EventWriter
from frontier_agent.core.loop_types import (
    ATTEMPT_DISCARDED,
    AgentLoopResult,
    BaseObserver,
    Intervention,
    LLMAttemptContext,
    LLMDeltaContext,
    LoopConfig,
    TurnContext,
)


class BridgeDeltaObserver(BaseObserver):
    """Streams deltas, attempt lifecycle, and turn boundaries to the GUI.

    Not ``critical``: this observer only reports. A crash here is logged by the
    engine and suppressed, which is the right trade — losing a progress update
    must never fail a run.
    """

    #: Probed by ``agent_loop.py`` to decide whether to stream at all.
    wants_llm_delta = True

    def __init__(self, writer: EventWriter) -> None:
        self.w = writer

    async def on_loop_start(self, config: LoopConfig) -> None:
        self.w.emit("loop_start", {"max_turns": getattr(config, "max_turns", 0)})

    async def on_llm_delta(self, ctx: LLMDeltaContext) -> Intervention | None:
        """Emit one event per non-empty channel, tagged with its attempt."""
        if ctx.thinking_delta:
            self.w.emit(
                "delta",
                {
                    "channel": "thinking",
                    "text": ctx.thinking_delta,
                    "turn": ctx.turn,
                    "attempt_id": ctx.attempt_id,
                    "attempt_index": ctx.attempt_index,
                },
            )
        if ctx.delta:
            self.w.emit(
                "delta",
                {
                    "channel": "content",
                    "text": ctx.delta,
                    "turn": ctx.turn,
                    "attempt_id": ctx.attempt_id,
                    "attempt_index": ctx.attempt_index,
                },
            )
        return None

    async def on_llm_attempt(self, ctx: LLMAttemptContext) -> Intervention | None:
        """Report attempt outcomes so the GUI can drop discarded text.

        ``discard: true`` tells the GUI to delete every delta it has buffered
        for this ``attempt_id`` — the engine threw that attempt away and will
        resample, so leaving the text on screen would show work twice.
        """
        self.w.emit(
            "attempt",
            {
                "turn": ctx.turn,
                "attempt_id": ctx.attempt_id,
                "attempt_index": ctx.attempt_index,
                "phase": ctx.phase,
                "outcome": ctx.outcome,
                "discard": ctx.outcome == ATTEMPT_DISCARDED,
                "reason": ctx.reason,
                "recovery_action": ctx.recovery_action,
                "duration_ms": ctx.duration_ms,
                "ttft_ms": ctx.ttft_ms,
                "finish_reason": ctx.finish_reason,
            },
        )
        return None

    async def on_llm_response(self, ctx: TurnContext) -> Intervention | None:
        """Turn boundary. Emitted after the response so ``turn`` is settled."""
        self.w.emit(
            "turn",
            {
                "turn": getattr(ctx, "turn", 0),
                "max_turns": getattr(ctx, "max_turns", 0),
                "tool_calls": len(getattr(ctx, "tool_calls", ()) or ()),
            },
        )
        return None

    async def on_loop_end(self, result: AgentLoopResult) -> None:
        self.w.emit(
            "loop_end",
            {
                "stopped_by": getattr(result, "stopped_by", ""),
                "turns": getattr(result, "turns", 0),
            },
        )

    async def on_loop_cancelled(self) -> None:
        self.w.emit("loop_cancelled")


__all__ = ["BridgeDeltaObserver"]
