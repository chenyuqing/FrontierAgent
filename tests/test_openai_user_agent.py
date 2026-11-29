"""FRONTIER_AGENT_LLM_USER_AGENT must reach every OpenAI-compatible client.

Some gateways block the SDK's default ``AsyncOpenAI/Python`` User-Agent. The
override is installed on AgentCore's client by ``frontier_agent.infra.openai_client``.
"""

from __future__ import annotations

import pytest

from frontier_agent.infra.openai_client import OpenAIClient


def _sent_user_agent(client: OpenAIClient) -> str:
    return client._client.default_headers["User-Agent"]


def test_env_override_replaces_sdk_user_agent(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("FRONTIER_AGENT_LLM_USER_AGENT", "frontier-agent/1.0")
    client = OpenAIClient("m", api_key="k", base_url="https://gw.example/v1")
    assert _sent_user_agent(client) == "frontier-agent/1.0"


def test_env_override_merges_with_factory_headers(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("FRONTIER_AGENT_LLM_USER_AGENT", "frontier-agent/1.0")
    client = OpenAIClient(
        "m", api_key="k", base_url="https://gw.example/v1",
        default_headers={"X-Title": "FrontierAgent"},
    )
    assert _sent_user_agent(client) == "frontier-agent/1.0"
    assert client._client.default_headers["X-Title"] == "FrontierAgent"


def test_explicit_header_wins_over_env(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("FRONTIER_AGENT_LLM_USER_AGENT", "frontier-agent/1.0")
    client = OpenAIClient(
        "m", api_key="k", default_headers={"User-Agent": "custom/2"},
    )
    assert _sent_user_agent(client) == "custom/2"


def test_unset_env_keeps_sdk_default(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("FRONTIER_AGENT_LLM_USER_AGENT", raising=False)
    client = OpenAIClient("m", api_key="k")
    assert _sent_user_agent(client).startswith("AsyncOpenAI/Python")
