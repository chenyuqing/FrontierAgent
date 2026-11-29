"""FA transports, including the official local Codex CLI, over AgentCore clients."""

from __future__ import annotations

from typing import Any

from agent_core.providers import protocol_client as core
from agent_core.runtime.loop.model_profile import ThinkingFormat, WireProtocol

from frontier_agent.core.llm import LLMClient


def is_codex_cli(cfg: dict[str, Any]) -> bool:
    return str(cfg.get("protocol") or "").strip().lower() == "codex_cli"


def protocol_of(cfg: dict[str, Any]) -> WireProtocol:
    # CLI output uses ordinary text and OpenAI-shaped function calls.
    return "chat_completions" if is_codex_cli(cfg) else core.protocol_of(cfg)


def thinking_format_for_protocol(protocol: str) -> ThinkingFormat | None:
    return core.thinking_format_for_protocol(protocol)


def provider_label(cfg: dict[str, Any]) -> str:
    return core.provider_label(cfg)


def build_protocol_client(
    cfg: dict[str, Any], *, title: str = "FrontierAgent",
) -> LLMClient | None:
    if is_codex_cli(cfg):
        from frontier_agent.infra.codex_cli_client import CodexCLIClient

        return CodexCLIClient(
            model=str(cfg["model"]), effort=str(cfg.get("effort") or ""),
            max_tokens=int(cfg.get("max_tokens") or 32768),
        )
    return core.build_protocol_client(cfg, title=title)


__all__ = [
    "build_protocol_client", "is_codex_cli", "protocol_of", "provider_label",
    "thinking_format_for_protocol",
]
