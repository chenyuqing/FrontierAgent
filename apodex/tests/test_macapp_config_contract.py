"""The Swift settings and Python session must agree on the runtime contract."""

from __future__ import annotations

import json
import re
from dataclasses import replace
from pathlib import Path

import pytest

from apodex import profiles
from apodex.config import inspect_runtime_config
from apodex.llm import build_llm
from apodex.userenv import EnvResolution

REPO = Path(__file__).resolve().parents[2]


@pytest.fixture(autouse=True)
def selected_model_environment(isolated_openai_env, monkeypatch):
    monkeypatch.setattr(profiles, "_CACHE", {})
    monkeypatch.setenv("OPENAI_MODEL", "test-model")
    monkeypatch.setenv("OPENAI_API_KEY", "test-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://models.example.invalid/v1")
    monkeypatch.setenv("OPENAI_CONTEXT_WINDOW", "8192")
    monkeypatch.setenv("OPENAI_MAX_TOKENS", "1024")


def test_macapp_only_advertises_supported_terminal_modes():
    source = (REPO / "macapp/Sources/FrontierAgentCore/Model/AppModel.swift").read_text()
    match = re.search(r"availableModes\s*=\s*(\[[^\]]+\])", source)
    assert match, "Could not locate the macOS mode list"
    assert json.loads(match[1]) == profiles.terminal_mode_names()


@pytest.mark.parametrize("mode", ["react", "agent_team"])
@pytest.mark.parametrize("protocol,client_name", [
    ("chat_completions", "OpenAIClient"),
    ("anthropic", "AnthropicClient"),
    ("responses", "OpenAIResponsesClient"),
])
def test_selected_settings_reach_session_auxiliary_client(monkeypatch, mode, protocol, client_name):
    monkeypatch.setenv("OPENAI_PROTOCOL", protocol)
    profile = profiles.get_profile(mode)
    cfg = profile.model_config
    assert (cfg.protocol, cfg.context_window, cfg.max_tokens) == (protocol, 8192, 1024)
    assert inspect_runtime_config(cfg, profile=profile).ok
    client = build_llm(cfg)
    assert type(client).__name__ == client_name
    assert client.default_max_tokens == 1024


@pytest.mark.parametrize("context,output", [(0, 1024), (8192, 0), (8192, -1), (8192, 8192), (8192, 32768)])
def test_preflight_explains_invalid_model_limits(context, output):
    profile = profiles.get_profile("react")
    cfg = replace(profile.model_config, context_window=context, max_tokens=output)
    status = inspect_runtime_config(cfg, profile=profile)
    issue = next(item for item in status.errors if item.code == "invalid_token_budget")
    assert "OPENAI_MAX_TOKENS" in issue.message
    assert "OPENAI_CONTEXT_WINDOW" in issue.message


def test_preflight_rejects_unknown_protocol(monkeypatch):
    monkeypatch.setenv("OPENAI_PROTOCOL", "unknown-protocol")
    profile = profiles.get_profile("react")
    status = inspect_runtime_config(profile.model_config, profile=profile)
    assert any(issue.code == "invalid_protocol" for issue in status.errors)
    with pytest.raises(ValueError, match="Unsupported session protocol"):
        build_llm(profile.model_config)


def test_protocol_and_budget_names_are_forwarded_to_container():
    settings = {
        "OPENAI_PROTOCOL": "responses",
        "OPENAI_CONTEXT_WINDOW": "8192",
        "OPENAI_MAX_TOKENS": "1024",
        "OPENAI_MAX_INPUT_TOKENS": "6144",
        "OPENAI_FALLBACK_PROTOCOL": "anthropic",
    }
    resolution = EnvResolution.empty()
    assert set(settings) <= set(resolution.forwarded_names(settings))
