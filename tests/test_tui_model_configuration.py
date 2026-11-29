"""Interactive settings must reach the actual workflow clients and budgets."""

from __future__ import annotations

import importlib
import os
import sys

import pytest

from frontier_agent.infra.llm import LLMFallbackChain, build_aux_llm
from workflows.agent_team.profile import (
    build_swarm_model_profile,
    create_swarm_llm,
    load_swarm_profile,
)
from workflows.stateful_react_agent.profile import (
    build_react_model_profile,
    create_react_llm,
    load_react_profile,
)

WORKFLOWS = [
    pytest.param(load_react_profile, create_react_llm, build_react_model_profile, id="react"),
    pytest.param(load_swarm_profile, create_swarm_llm, build_swarm_model_profile, id="team"),
]
PROTOCOLS = [
    ("chat_completions", "OpenAIClient", "tag"),
    ("anthropic", "AnthropicClient", "content_block"),
    ("responses", "OpenAIResponsesClient", "content_block"),
    ("codex_cli", "CodexCLIClient", "none"),
]


@pytest.fixture(autouse=True)
def isolated_model_environment(monkeypatch):
    monkeypatch.setattr("dotenv.load_dotenv", lambda *args, **kwargs: None)
    for name in list(os.environ):
        if name.startswith("OPENAI_") or name == "FRONTIER_AGENT_PROVIDERS_PATH":
            monkeypatch.delenv(name)
    monkeypatch.setenv("OPENAI_MODEL", "test-model")
    monkeypatch.setenv("OPENAI_API_KEY", "test-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://models.example.invalid/v1")
    monkeypatch.setenv("FRONTIER_AGENT_CODEX_BIN", sys.executable)


def unwrap(client):
    while isinstance(client, LLMFallbackChain) or hasattr(client, "inner"):
        if isinstance(client, LLMFallbackChain):
            assert len(client.entries) == 1
            client = client.entries[0].model
        else:
            client = client.inner
    return client


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
@pytest.mark.parametrize("protocol,client_name,thinking_format", PROTOCOLS)
def test_selected_protocol_and_limits_reach_workflow_client(
    monkeypatch, load, create, model_profile, protocol, client_name, thinking_format,
):
    monkeypatch.setenv("OPENAI_PROTOCOL", protocol)
    monkeypatch.setenv("OPENAI_CONTEXT_WINDOW", "8192")
    monkeypatch.setenv("OPENAI_MAX_TOKENS", "1024")
    monkeypatch.setenv("OPENAI_REASONING_EFFORT", "xhigh" if protocol == "codex_cli" else "")

    profile = load("tui")
    client = unwrap(create(profile))
    capability = model_profile(profile)

    assert type(client).__name__ == client_name
    assert client.model == "test-model"
    assert client.default_max_tokens == 1024
    if protocol == "codex_cli":
        assert client.effort == "xhigh"
        if "report_llm" in profile:
            assert type(unwrap(build_aux_llm(profile["report_llm"]))) is type(client)
    assert capability.protocol == ("chat_completions" if protocol == "codex_cli" else protocol)
    assert capability.thinking_format == thinking_format
    assert profile["agent"]["max_input_tokens"] == 7168
    assert 0 < profile["agent"]["reasoning_only_max_tokens"] < 1024


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
@pytest.mark.parametrize("requested,expected", [(None, 229376), ("4096", 4096), ("999999", 229376)])
def test_input_budget_fits_selected_window(monkeypatch, load, create, model_profile, requested, expected):
    if requested is not None:
        monkeypatch.setenv("OPENAI_MAX_INPUT_TOKENS", requested)
    profile = load("tui")
    assert profile["agent"]["max_input_tokens"] == expected
    assert int(profile["agent"]["max_len"]) == 262144
    assert profile["agent"]["reasoning_only_max_tokens"] == 16384


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
@pytest.mark.parametrize("context,output", [(0, 1024), (8192, 0), (8192, -1), (8192, 8192), (8192, 32768)])
def test_invalid_budgets_fail_before_building_a_client(monkeypatch, load, create, model_profile, context, output):
    monkeypatch.setenv("OPENAI_CONTEXT_WINDOW", str(context))
    monkeypatch.setenv("OPENAI_MAX_TOKENS", str(output))
    with pytest.raises(ValueError, match=r"OPENAI_MAX_TOKENS.*OPENAI_CONTEXT_WINDOW"):
        load("tui")


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
def test_explicit_overrides_are_included_in_budget_resolution(load, create, model_profile):
    profile = load("tui", overrides={"agent": {"max_len": 8192}, "llm": {"max_tokens": 2048}})
    assert profile["agent"]["max_input_tokens"] == 6144
    assert profile["agent"]["reasoning_only_max_tokens"] == 2047


@pytest.mark.parametrize("load,alias", [(load_react_profile, "Apodex1.1-solve"), (load_swarm_profile, "Apodex1.1-discover")])
def test_saved_tui_profile_aliases_receive_the_same_configuration(monkeypatch, load, alias):
    monkeypatch.setenv("OPENAI_PROTOCOL", "responses")
    profile = load(alias)
    assert profile["agent"]["thinking_format"] == "content_block"
    assert profile["agent"]["max_input_tokens"] == 229376


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
def test_inline_and_benchmark_profiles_keep_their_explicit_settings(load, create, model_profile):
    settings = {
        "llm": {"protocol": "responses", "max_tokens": 2048, "temperature": 0.5},
        "agent": {"thinking_format": "none", "max_len": 8192, "max_input_tokens": 4000},
    }
    inline = load("tui", inline=settings)
    benchmark = load("benchmark", overrides=settings)
    for profile in (inline, benchmark):
        assert profile["agent"]["thinking_format"] == "none"
        assert profile["agent"]["max_input_tokens"] == 4000
        assert profile["llm"]["temperature"] == 0.5


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
@pytest.mark.parametrize("fallback_protocol,expected", [(None, "OpenAIClient"), ("responses", "OpenAIResponsesClient")])
def test_fallback_has_an_independent_protocol(monkeypatch, load, create, model_profile, fallback_protocol, expected):
    monkeypatch.setenv("OPENAI_PROTOCOL", "anthropic")
    monkeypatch.setenv("OPENAI_FALLBACK_MODEL", "backup-model")
    monkeypatch.setenv("OPENAI_FALLBACK_API_KEY", "backup-key")
    monkeypatch.setenv("OPENAI_FALLBACK_BASE_URL", "https://backup.example.invalid/v1")
    if fallback_protocol:
        monkeypatch.setenv("OPENAI_FALLBACK_PROTOCOL", fallback_protocol)
    chain = create(load("tui"))
    assert isinstance(chain, LLMFallbackChain)
    assert len(chain.entries) == 2
    assert type(unwrap(chain.entries[0].model)).__name__ == "AnthropicClient"
    backup = unwrap(chain.entries[1].model)
    assert type(backup).__name__ == expected
    assert backup.model == "backup-model"
    assert backup.default_max_tokens == 32768


@pytest.mark.parametrize("protocol,client_name,thinking_format", PROTOCOLS)
def test_team_reporter_uses_selected_protocol(monkeypatch, protocol, client_name, thinking_format):
    monkeypatch.setenv("OPENAI_PROTOCOL", protocol)
    monkeypatch.setenv("OPENAI_MAX_TOKENS", "2048")
    section = load_swarm_profile("tui")["report_llm"]
    client = unwrap(build_aux_llm(section))
    assert type(client).__name__ == client_name
    assert client.default_max_tokens == 2048


@pytest.mark.parametrize("load,create,model_profile", WORKFLOWS)
def test_responses_request_omits_chat_sampling_and_uses_integer_limit(monkeypatch, load, create, model_profile):
    monkeypatch.setenv("OPENAI_PROTOCOL", "responses")
    monkeypatch.setenv("OPENAI_MAX_TOKENS", "2048")
    profile = load("tui")
    clients = [unwrap(create(profile))]
    if "report_llm" in profile:
        clients.append(unwrap(build_aux_llm(profile["report_llm"])))
    for client in clients:
        request = client._build_kwargs(
            [], tools=None, temperature=None, max_tokens=None, extra_headers=None, timeout=None,
        )
        assert request["max_output_tokens"] == 2048
        assert "temperature" not in request
        assert "extra_body" not in request
        assert request["include"] == ["reasoning.encrypted_content"]
        assert request["store"] is False


@pytest.mark.parametrize("module", ["stateful_react_agent", "agent_team"])
def test_cached_workflow_follows_protocol_budget_and_fallback_changes(monkeypatch, module):
    node = importlib.import_module(f"workflows.{module}.nodes.main_agent")
    monkeypatch.setattr(node, "_llm_cache", {})
    monkeypatch.setenv("OPENAI_CONTEXT_WINDOW", "8192")
    monkeypatch.setenv("OPENAI_MAX_TOKENS", "1024")

    first, _, _ = node._resolve_llm_and_profile("tui")
    assert node._resolve_llm_and_profile("tui")[0] is first

    monkeypatch.setenv("OPENAI_PROTOCOL", "responses")
    switched, _, capability = node._resolve_llm_and_profile("tui")
    assert switched is not first
    assert type(unwrap(switched)).__name__ == "OpenAIResponsesClient"
    assert capability.thinking_format == "content_block"

    monkeypatch.setenv("OPENAI_CONTEXT_WINDOW", "16384")
    _, enlarged, _ = node._resolve_llm_and_profile("tui")
    assert enlarged["agent"]["max_input_tokens"] == 15360
    monkeypatch.setenv("OPENAI_MAX_INPUT_TOKENS", "4096")
    _, constrained, _ = node._resolve_llm_and_profile("tui")
    assert constrained["agent"]["max_input_tokens"] == 4096

    monkeypatch.setenv("OPENAI_FALLBACK_MODEL", "backup-model")
    monkeypatch.setenv("OPENAI_FALLBACK_API_KEY", "backup-key")
    monkeypatch.setenv("OPENAI_FALLBACK_BASE_URL", "https://backup.example.invalid/v1")
    fallback, _, _ = node._resolve_llm_and_profile("tui")
    assert len(fallback.entries) == 2
    assert type(unwrap(fallback.entries[1].model)).__name__ == "OpenAIClient"
    monkeypatch.setenv("OPENAI_FALLBACK_PROTOCOL", "responses")
    native_fallback, _, _ = node._resolve_llm_and_profile("tui")
    assert native_fallback is not fallback
    assert type(unwrap(native_fallback.entries[1].model)).__name__ == "OpenAIResponsesClient"
