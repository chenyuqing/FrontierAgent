"""Tests for the JSONL GUI bridge.

The behaviours worth pinning here are the ones that fail *silently* if they
regress: a polluted event stream still parses line-by-line until the one stray
print lands, and an approval gate that auto-rejects looks like a model that
declined to use its tools.
"""

from __future__ import annotations

import asyncio
import json
import os
from types import SimpleNamespace

import pytest

from apodex.bridge.approver import JsonlApprover
from apodex.bridge.control import ControlChannel
from apodex.bridge.observer import BridgeDeltaObserver
from apodex.bridge.protocol import PROTOCOL_VERSION, EventWriter
from apodex.bridge.runner import BridgeRunner, StopController
from apodex.bridge.sink import JsonlSink
from apodex.observers import Decision


class RecordingWriter(EventWriter):
    """Captures events in memory instead of writing to an fd."""

    def __init__(self) -> None:
        super().__init__()
        self.events: list[dict] = []

    def emit(self, event_type: str, payload: dict | None = None) -> None:
        self._seq += 1
        record = {"v": PROTOCOL_VERSION, "t": event_type, "seq": self._seq}
        if payload:
            record.update(payload)
        self.events.append(record)

    def types(self) -> list[str]:
        return [e["t"] for e in self.events]

    def first(self, event_type: str) -> dict:
        return next(e for e in self.events if e["t"] == event_type)


# ── protocol ─────────────────────────────────────────────────────────────
def test_capture_stdout_moves_fd1_to_stderr(tmp_path, capfd) -> None:
    """A stray ``print`` must not reach the event stream.

    ``Renderer._w`` writes ``sys.stdout`` directly and ``cli.py`` prints on
    several paths, so the bridge takes fd 1 away from all of them rather than
    trying to police every writer.
    """
    writer = EventWriter()
    saved_stdout = os.dup(1)
    try:
        writer.capture_stdout()
        os.write(1, b"stray output\n")
        # The private fd still works and is NOT fd 1.
        writer.emit("probe", {"x": 1})
    finally:
        os.dup2(saved_stdout, 1)
        os.close(saved_stdout)
        writer.close()

    out, err = capfd.readouterr()
    assert "stray output" in err
    assert "stray output" not in out


def test_emit_survives_a_closed_pipe() -> None:
    """A GUI that quits mid-run must not kill the agent with EPIPE."""
    writer = EventWriter()
    read_fd, write_fd = os.pipe()
    os.close(read_fd)
    writer._fd = write_fd  # simulate a captured fd whose reader is gone
    writer.emit("into-the-void", {"a": 1})  # must not raise
    writer.close()


def test_seq_is_monotonic() -> None:
    writer = RecordingWriter()
    for _ in range(5):
        writer.emit("tick")
    assert [e["seq"] for e in writer.events] == [1, 2, 3, 4, 5]


# ── sink ─────────────────────────────────────────────────────────────────
def test_sink_emits_every_renderer_event() -> None:
    writer = RecordingWriter()
    sink = JsonlSink(writer)

    sink.tool_call("bash", {"command": "ls"}, "runs a command", False, call_id="c1")
    sink.tool_result("bash", "out", is_error=False, ms=12, call_id="c1")
    sink.diff_preview("--- a\n+++ b\n", stats=(3, 1))
    sink.final("done", turns=2, tool_calls=1, stopped_by="no_tool")
    sink.note("hello")
    sink.error("bad")
    sink.llm_failure("no key", configuration_error=True)

    assert writer.types() == [
        "tool_call", "tool_result", "diff", "final", "note", "error", "llm_failure",
    ]
    assert writer.first("diff")["added"] == 3
    assert writer.first("tool_result")["ms"] == 12
    assert writer.first("llm_failure")["configuration_error"] is True


def test_sink_deltas_are_noops() -> None:
    """Deltas come from the observer, which can see their ``attempt_id``.

    If the sink emitted them too, every token would arrive twice — and the copy
    from here would be untagged, so the GUI could not tell which attempt it
    belonged to.
    """
    writer = RecordingWriter()
    sink = JsonlSink(writer)
    sink.thinking_delta("thinking")
    sink.content_delta("content")
    assert writer.events == []


def test_sink_normalises_duck_typed_todos() -> None:
    """``Renderer.todos`` reads these fields with getattr defaults; so do we."""
    writer = RecordingWriter()
    sink = JsonlSink(writer)
    sink.todos([
        SimpleNamespace(content="first", status="completed", glyph="x"),
        SimpleNamespace(content="second", status="pending"),
    ])
    items = writer.first("todos")["items"]
    assert [i["content"] for i in items] == ["first", "second"]
    assert items[0]["status"] == "completed"
    assert items[1]["glyph"] == ""


def test_sink_skips_malformed_change_rows() -> None:
    writer = RecordingWriter()
    JsonlSink(writer).changes([("a.py", 3, 1), "not-a-triple", ("b.py", 0, 4)])
    assert [r["path"] for r in writer.first("changes")["stats"]] == ["a.py", "b.py"]


def test_sink_usage_tolerates_a_stub() -> None:
    writer = RecordingWriter()
    sink = JsonlSink(writer)
    sink.set_usage(SimpleNamespace(total=lambda: 42, context_pct_left=lambda w: 80), 1000)
    sink.emit_usage()
    event = writer.first("usage")
    assert event["total"] == 42
    assert event["context_pct_left"] == 80
    assert event["window"] == 1000


# ── approver ─────────────────────────────────────────────────────────────
async def test_approver_is_always_interactive() -> None:
    """The trap this class exists to avoid.

    ``Approver.confirm`` returns ``Decision(False)`` when ``interactive`` is
    false, and the CLI derives that from ``stdin.isatty()`` — false for a pipe.
    Inheriting it would auto-reject every gated tool call for the whole session.
    """
    approver = JsonlApprover(RecordingWriter())
    assert approver.interactive is True


async def test_approver_round_trip() -> None:
    writer = RecordingWriter()
    approver = JsonlApprover(writer)

    task = asyncio.create_task(approver.confirm("create_file", "/tmp/x", "writes a file"))
    await asyncio.sleep(0)  # let confirm emit and suspend

    request = writer.first("approval_request")
    assert request["name"] == "create_file"
    assert approver.resolve(request["id"], Decision(True, remember=True))

    decision = await task
    assert decision.approved is True
    assert decision.remember is True


async def test_approver_forwards_redirect_feedback() -> None:
    """Free text instead of yes/no is a redirect, fed back as the tool result."""
    writer = RecordingWriter()
    approver = JsonlApprover(writer)
    task = asyncio.create_task(approver.confirm("bash", "rm -rf /", "destructive"))
    await asyncio.sleep(0)
    approver.resolve(
        writer.first("approval_request")["id"],
        Decision(False, feedback="do it differently"),
    )
    decision = await task
    assert decision.approved is False
    assert decision.feedback == "do it differently"


async def test_approver_auto_approve_skips_the_round_trip() -> None:
    writer = RecordingWriter()
    approver = JsonlApprover(writer, auto_approve=True)
    assert (await approver.confirm("bash", "ls", "safe")).approved is True
    assert writer.events == []


async def test_approver_cancel_all_fails_closed() -> None:
    """No one left to ask means reject, not hang."""
    writer = RecordingWriter()
    approver = JsonlApprover(writer)
    task = asyncio.create_task(approver.confirm("bash", "ls", "safe"))
    await asyncio.sleep(0)
    approver.cancel_all(reason="stopped")
    decision = await task
    assert decision.approved is False
    assert "stopped" in decision.feedback
    assert writer.first("approval_cancel")["id"] == writer.first("approval_request")["id"]
    assert not approver.resolve(writer.first("approval_request")["id"], Decision(True))


async def test_approval_timeout_dismisses_only_the_cancelled_prompt() -> None:
    writer = RecordingWriter()
    approver = JsonlApprover(writer)
    first = asyncio.create_task(approver.confirm("bash", "first", "safe"))
    second = asyncio.create_task(approver.confirm("bash", "second", "safe"))
    await asyncio.sleep(0)
    requests = [e for e in writer.events if e['t'] == 'approval_request']
    first.cancel()
    with pytest.raises(asyncio.CancelledError):
        await first
    assert writer.first('approval_cancel')['id'] == requests[0]['id']
    assert approver.pending_count == 1
    assert approver.resolve(requests[1]['id'], Decision(True))
    assert (await second).approved
    assert writer.types().count('approval_cancel') == 1


async def test_approver_rejects_an_unknown_id() -> None:
    approver = JsonlApprover(RecordingWriter())
    assert approver.resolve("nope", Decision(True)) is False


# ── observer ─────────────────────────────────────────────────────────────
async def test_observer_tags_deltas_with_their_attempt() -> None:
    writer = RecordingWriter()
    observer = BridgeDeltaObserver(writer)
    await observer.on_llm_delta(
        SimpleNamespace(
            delta="hello", thinking_delta="hmm", turn=2,
            attempt_id="a1", attempt_index=1,
        )
    )
    thinking, content = writer.events
    assert thinking["channel"] == "thinking"
    assert content["channel"] == "content"
    assert content["attempt_id"] == "a1"
    assert content["turn"] == 2


async def test_observer_marks_discarded_attempts() -> None:
    """The GUI must drop text from an attempt the engine threw away."""
    writer = RecordingWriter()
    observer = BridgeDeltaObserver(writer)
    await observer.on_llm_attempt(
        SimpleNamespace(
            turn=1, attempt_id="a1", attempt_index=1, phase="finished",
            outcome="discarded", reason="runaway", recovery_action="resample",
            duration_ms=10, ttft_ms=5, finish_reason="length",
        )
    )
    assert writer.first("attempt")["discard"] is True


async def test_observer_wants_deltas() -> None:
    """``agent_loop`` probes this attribute to decide whether to stream."""
    assert BridgeDeltaObserver.wants_llm_delta is True


# ── stop controller ──────────────────────────────────────────────────────
async def test_stop_controller_is_an_async_predicate() -> None:
    """``PauseCheckHook`` is ``Callable[[], Awaitable[bool]]`` — awaited by the
    engine, so a bare ``Event.is_set`` would raise."""
    stop = StopController()
    assert await stop.should_pause() is False
    stop.request()
    assert await stop.should_pause() is True
    stop.clear()
    assert await stop.should_pause() is False


# ── control channel ──────────────────────────────────────────────────────
async def test_control_dispatches_registered_commands() -> None:
    writer = RecordingWriter()
    channel = ControlChannel(writer)
    seen: list[dict] = []

    async def handler(command: dict) -> None:
        seen.append(command)

    channel.on("task", handler)
    await channel._dispatch(json.dumps({"t": "task", "text": "go"}).encode())
    assert seen == [{"t": "task", "text": "go"}]


@pytest.mark.parametrize(
    "raw", [b"not json", b"[1,2,3]", b'{"t":"unregistered"}'],
)
async def test_control_reports_bad_input_without_dying(raw: bytes) -> None:
    writer = RecordingWriter()
    channel = ControlChannel(writer)
    await channel._dispatch(raw)
    assert writer.types() == ["error"]


async def test_control_survives_a_throwing_handler() -> None:
    writer = RecordingWriter()
    channel = ControlChannel(writer)

    async def boom(command: dict) -> None:
        raise RuntimeError("handler bug")

    channel.on("task", boom)
    await channel._dispatch(b'{"t":"task"}')
    assert "handler bug" in writer.first("error")["msg"]


@pytest.mark.parametrize("partial_eof", [False, True])
async def test_control_discards_oversized_frame_then_recovers(monkeypatch, partial_eof) -> None:
    writer = RecordingWriter()
    channel = ControlChannel(writer)
    reader = asyncio.StreamReader(limit=128)
    seen = []

    async def stdin():
        return reader

    async def ping(command):
        seen.append(command["echo"])

    monkeypatch.setattr(channel, "_stdin_reader", stdin)
    channel.on("ping", ping)
    task = asyncio.create_task(channel.run())
    # Force multiple overrun fragments. A valid-looking suffix still belongs
    # to the rejected frame and must never execute as its own command.
    for _ in range(3):
        reader.feed_data(b"x" * 200)
        await asyncio.sleep(0)
    reader.feed_data(b'{"t":"ping","echo":"discarded"}')
    if not partial_eof:
        reader.feed_data(b'\n{"t":"ping","echo":"next"}\n')
    reader.feed_eof()
    await asyncio.wait_for(task, timeout=1)
    assert seen == ([] if partial_eof else ["next"])
    assert writer.types().count("error") == 1
    assert channel.shutting_down


async def test_control_shutdown_wakes_idle_pipe(monkeypatch) -> None:
    channel = ControlChannel(RecordingWriter())
    reader = asyncio.StreamReader()
    started = asyncio.Event()

    async def stdin():
        started.set()
        return reader

    monkeypatch.setattr(channel, "_stdin_reader", stdin)
    task = asyncio.create_task(channel.run())
    await started.wait()
    channel.request_shutdown()
    await asyncio.wait_for(task, timeout=1)
    assert channel._orphan_task is None


# ── runner wiring ────────────────────────────────────────────────────────
def _session(tmp_path) -> SimpleNamespace:
    return SimpleNamespace(
        session_id="20260101-000000+0000-react-test",
        cwd=str(tmp_path),
        mode="react",
        cfg=SimpleNamespace(model="test-model"),
        trace_path="",
        attachments=None,
        _inbox=None,
        r=None,
        approver=None,
        bridge_observers=(),
        bridge_pause_check=None,
    )


def test_build_bridge_installs_both_hooks(tmp_path, monkeypatch) -> None:
    """The seam: swap the sink and approver, then wire the two hooks that make
    Stop and delta provenance work on both the generic and workflow paths."""
    from apodex.bridge import runner as runner_module

    monkeypatch.setattr(EventWriter, "capture_stdout", lambda self: None)
    session = _session(tmp_path)
    bridge, _writer = runner_module.build_bridge(session)

    assert isinstance(session.r, JsonlSink)
    assert isinstance(session.approver, JsonlApprover)
    assert len(session.bridge_observers) == 1
    assert isinstance(session.bridge_observers[0], BridgeDeltaObserver)
    assert session.bridge_pause_check == bridge.stop.should_pause


def test_hello_reports_the_outputs_dir_from_the_environment(tmp_path, monkeypatch) -> None:
    """"Reveal in Finder" depends on this. The layout differs between native and
    container runs, so the path must come from the variable the session sets,
    never from one the GUI builds."""
    monkeypatch.setenv("FRONTIER_AGENT_OUTPUTS_DIR", "/somewhere/outputs")
    writer = RecordingWriter()
    session = _session(tmp_path)
    bridge = BridgeRunner(session, writer, JsonlSink(writer), JsonlApprover(writer))
    bridge.emit_hello()
    assert writer.first("hello")["outputs_dir"] == "/somewhere/outputs"


async def test_stop_command_requests_a_pause_and_clears_approvals(tmp_path) -> None:
    writer = RecordingWriter()
    session = _session(tmp_path)
    approver = JsonlApprover(writer)
    bridge = BridgeRunner(session, writer, JsonlSink(writer), approver)

    # A task that never finishes, so stop has something to act on.
    async def forever() -> None:
        await asyncio.Event().wait()

    bridge._task = asyncio.create_task(forever())
    pending = asyncio.create_task(approver.confirm("bash", "ls", "safe"))
    await asyncio.sleep(0)

    await bridge._cmd_stop({})

    assert bridge.stop.requested is True
    assert (await pending).approved is False
    assert "stopping" in writer.types()
    bridge._task.cancel()


async def test_a_second_task_is_queued_as_steering(tmp_path) -> None:
    """One process serves one run: the todo store is a module-level global."""
    writer = RecordingWriter()
    session = _session(tmp_path)
    queued: list[str] = []
    session._inbox = SimpleNamespace(enqueue=queued.append)
    bridge = BridgeRunner(session, writer, JsonlSink(writer), JsonlApprover(writer))

    async def forever() -> None:
        await asyncio.Event().wait()

    bridge._task = asyncio.create_task(forever())
    await bridge._cmd_task({"t": "task", "text": "second thing"})

    assert queued == ["second thing"]
    assert "queued" in writer.types()
    bridge._task.cancel()


async def test_approval_response_for_an_unknown_id_is_reported(tmp_path) -> None:
    writer = RecordingWriter()
    session = _session(tmp_path)
    bridge = BridgeRunner(session, writer, JsonlSink(writer), JsonlApprover(writer))
    await bridge._cmd_approval({"t": "approval_response", "id": "ghost", "approved": True})
    assert "ignored stale approval" in writer.first("note")["msg"]
    assert "error" not in writer.types()


async def test_parent_shutdown_cancels_task_waiting_for_approval(tmp_path) -> None:
    writer = RecordingWriter()
    session = _session(tmp_path)
    approver = JsonlApprover(writer)
    bridge = BridgeRunner(session, writer, JsonlSink(writer), approver)
    started = asyncio.Event()
    cancelled = asyncio.Event()

    async def task(_text: str) -> None:
        try:
            started.set()
            await approver.confirm("bash", "fixture", "needs consent")
            await asyncio.Event().wait()
        finally:
            cancelled.set()

    async def parent_disappears() -> None:
        await started.wait()

    session.run_task = task
    bridge.control.run = parent_disappears
    await asyncio.wait_for(bridge.serve("fixture"), timeout=1)
    assert cancelled.is_set()
    assert approver.pending_count == 0
    ends = [e for e in writer.events if e['t'] == 'task_end']
    assert len(ends) == 1 and ends[0]['cancelled']
    assert writer.types()[-1] == "exit"
