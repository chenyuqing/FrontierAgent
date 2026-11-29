from __future__ import annotations

from frontier_agent.core.runtime.registries.agents import AgentRegistry
from frontier_agent.core.runtime.registries.workflows import WorkflowContext
from frontier_agent.scheduling.pipeline_registry import PipelineRegistry
from workflows._shared.citation import (
    citation_numbers,
    coerce_title,
    coerce_url,
    strip_trailing_references,
)
from workflows._shared.sdk_shim import ReporterDeltaEmitter
from workflows.stateful_react_agent import register
from workflows.stateful_react_agent.profile import load_react_profile


def test_stateful_workflow_registers_public_pipeline() -> None:
    pipelines = PipelineRegistry()
    agents = AgentRegistry()
    register(WorkflowContext(pipelines, agents))

    assert pipelines.has("stateful-react-agent")
    assert agents.has("stateful_react")
    assert "bash" in agents.get_tools_for("stateful_react")


def test_stateful_profile_overrides_merge_recursively() -> None:
    profile = load_react_profile(
        "unused",
        inline={"llm": {"model": "test", "temperature": 0}, "agent": {"max_turns": 4}},
        overrides={"llm": {"temperature": 0.5}},
    )
    assert profile["llm"] == {"model": "test", "temperature": 0.5}
    assert profile["agent"]["max_turns"] == 4


def test_retired_stateful_profile_names_remain_aliases() -> None:
    assert load_react_profile("keep5") == load_react_profile("benchmark")
    assert load_react_profile("Apodex1.1-solve") == load_react_profile("tui")


def test_stateful_llm_cache_follows_a_runtime_model_switch(monkeypatch) -> None:
    """A live ``/model`` switch republishes ``OPENAI_MODEL``; the cache must rebuild.

    The workflow renders ``${OPENAI_MODEL}`` from the environment at the start
    of every task, but the built client is cached by profile name — so the
    model-relevant environment has to be part of the cache key, or the next task
    replays the client built for the previous model (which is exactly what an
    in-session switch looked like before).
    """
    from workflows.stateful_react_agent.nodes import main_agent as node

    monkeypatch.setenv("OPENAI_API_KEY", "test-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "http://127.0.0.1:9/v1")
    monkeypatch.setenv("OPENAI_MODEL", "model-a")
    node._llm_cache.clear()
    try:
        llm_a, profile_a, _ = node._resolve_llm_and_profile("tui")
        assert profile_a["llm"]["model"] == "model-a"

        # Unchanged environment → the cached client is reused.
        llm_again, _, _ = node._resolve_llm_and_profile("tui")
        assert llm_again is llm_a

        # ``publish_model_overrides`` writes the switched id back here.
        monkeypatch.setenv("OPENAI_MODEL", "model-b")
        llm_b, profile_b, _ = node._resolve_llm_and_profile("tui")
        assert profile_b["llm"]["model"] == "model-b"
        assert llm_b is not llm_a
    finally:
        node._llm_cache.clear()


def test_react_llm_wraps_a_fallback_chain_when_configured(monkeypatch) -> None:
    """``llm.fallback:`` in ``tui.yaml`` is env-driven and must reach the builder."""
    from workflows.stateful_react_agent.profile import (
        create_react_llm,
        load_react_profile,
    )

    monkeypatch.setenv("OPENAI_MODEL", "primary-model")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://primary.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY", "primary-key")
    monkeypatch.setenv("OPENAI_FALLBACK_MODEL", "")

    # Unset → only the provider stamp wraps the client.
    plain = create_react_llm(load_react_profile("tui"))
    assert len(plain.entries) == 1

    monkeypatch.setenv("OPENAI_FALLBACK_MODEL", "fallback-model")
    monkeypatch.setenv("OPENAI_FALLBACK_BASE_URL", "https://fallback.example/v1")
    monkeypatch.setenv("OPENAI_FALLBACK_API_KEY", "fallback-key")
    chained = create_react_llm(load_react_profile("tui"))

    assert len(chained.entries) == 2
    # Each leg is provider-stamped (a one-entry barrier chain); the 524 test
    # below proves the fallback leg actually calls its own base_url.
    assert chained.entries[1].model.model == "fallback-model"


def test_react_llm_falls_over_when_the_primary_answers_524(monkeypatch) -> None:
    """A Cloudflare 524 on the primary must retry on the fallback leg.

    This is the production failure being fixed: a gateway stalls into a 524,
    the per-turn retry budget is spent on the same dead endpoint, and the run
    ends mid-task. With ``llm.fallback:`` set, the 524 is classified as a 5xx
    and the same call is served by the other endpoint — including the
    ``force_final_answer`` rescue, which shares this client.
    """
    import asyncio

    from frontier_agent.core.llm import LLMResponse
    from frontier_agent.core.messages import user_msg
    from workflows.stateful_react_agent.profile import create_react_llm

    calls: list[str] = []

    class _Status524(Exception):
        status_code = 524

    class _FakeClient:
        def __init__(self, *, model: str, base_url: str | None = None, **kwargs):
            self.model = model
            self.base_url = base_url

        async def chat(self, messages, **kwargs) -> LLMResponse:
            calls.append(str(self.base_url))
            if self.base_url == "https://primary.example/v1":
                raise _Status524("Error code: 524")
            return LLMResponse(content="served by the fallback leg")

    monkeypatch.setattr(
        "frontier_agent.infra.openai_client.OpenAIClient", _FakeClient,
    )

    llm = create_react_llm({
        "llm": {
            "model": "primary-model",
            "base_url": "https://primary.example/v1",
            "api_key": "primary-key",
            "fallback": {
                "model": "fallback-model",
                "base_url": "https://fallback.example/v1",
                "api_key": "fallback-key",
            },
        },
    })

    response = asyncio.run(llm.chat([user_msg("hi")]))

    assert calls == ["https://primary.example/v1", "https://fallback.example/v1"]
    assert response.content == "served by the fallback leg"
    assert response.response_metadata["fallback_used"] == 1


def test_figure_format_note_follows_the_environment(monkeypatch) -> None:
    """``FRONTIER_AGENT_FIGURE_FORMAT=svg`` asks both workflows for vector charts.

    Charts come from model-written plotting code, so the format is a prompt
    directive; unset (or any other value) leaves the raster default untouched.
    """
    from workflows.agent_team.prompts import (
        figure_format_note as agent_team_note,
    )
    from workflows.stateful_react_agent._runtime import (
        render_system_prompt_notes,
    )

    monkeypatch.delenv("FRONTIER_AGENT_FIGURE_FORMAT", raising=False)
    react_default = render_system_prompt_notes(sandbox_mode="container", tool_names=[])
    assert "FIGURE FORMAT" not in react_default
    assert agent_team_note() == ""

    monkeypatch.setenv("FRONTIER_AGENT_FIGURE_FORMAT", "SVG")
    react_svg = render_system_prompt_notes(sandbox_mode="container", tool_names=[])
    assert "FIGURE FORMAT" in react_svg
    assert "`.svg`" in react_svg
    assert "Figure format" not in react_svg  # the directive, once

    note = agent_team_note()
    assert "FIGURE FORMAT" in note
    assert "`.svg`" in note


def test_retired_default_profile_keeps_its_retention() -> None:
    """``default`` resolves to ``simple`` WITHOUT adopting its last-5 blanking.

    Eight ``scripts/evaluate-*.sh`` runs are pinned to ``--profile default``; a
    rename that also switched retention would make them incomparable.
    """
    default = load_react_profile("default")
    simple = load_react_profile("simple")

    assert default["agent"]["keep_last_k"] == -1
    assert simple["agent"]["keep_last_k"] == 5
    assert {k: v for k, v in default["agent"].items() if k != "keep_last_k"} == {
        k: v for k, v in simple["agent"].items() if k != "keep_last_k"
    }
    assert default["llm"] == simple["llm"]


def test_explicit_override_still_beats_alias_retention() -> None:
    profile = load_react_profile("default", overrides={"agent": {"keep_last_k": 3}})
    assert profile["agent"]["keep_last_k"] == 3


def test_shared_citation_helpers_are_deterministic() -> None:
    assert coerce_url('["bad", "https://example.com/a"]') == "https://example.com/a"
    assert coerce_title("Info: Example", "https://example.com") == "Example"
    assert citation_numbers("Claim [1, 3] and [2].") == [1, 3, 2]
    body = "A sufficiently long report body with a cited claim [1].\n\n## References\n[1] x"
    assert strip_trailing_references(body).endswith("[1].")


def test_sdk_reporter_shim_is_safe_without_emitter() -> None:
    stream = ReporterDeltaEmitter(None)
    stream.start(max_turns=1)
    stream.reasoning("working")
    stream.stream_output("answer")
    stream.finish(final_content="answer")
