"""Resolve interactive model settings after profile interpolation and overrides."""

from __future__ import annotations

from typing import Any

from frontier_agent.infra.protocol_client import (
    is_codex_cli,
    protocol_of,
    thinking_format_for_protocol,
)
from plugins.tools.ego_browser import ego_browser_enabled


def configure_tui_profile(profile: dict[str, Any]) -> None:
    """Keep native reasoning and input/output budgets consistent for both UIs."""
    llm = profile["llm"]
    agent = profile["agent"]
    # The desktop browser is an interactive native capability, never a host
    # escape for container/benchmark workers. Explicit custom tool lists stay narrow.
    if not ego_browser_enabled():
        for key in ("agent_tools", "sub_agent_tools"):
            if isinstance(agent.get(key), list):
                agent[key] = [name for name in agent[key] if name != "ego_browser"]
    native_format = thinking_format_for_protocol(protocol_of(llm))
    if is_codex_cli(llm):
        agent["thinking_format"] = "none"
    elif native_format:
        # Native adapters return signed/encrypted blocks, not Qwen-style tags.
        agent["thinking_format"] = native_format

    for section in (llm, llm.get("fallback"), profile.get("report_llm")):
        if not isinstance(section, dict):
            continue
        if "max_tokens" in section:
            # Environment interpolation yields strings. Responses forwards this
            # value directly to JSON, where the API requires an integer.
            section["max_tokens"] = int(section["max_tokens"])
        if protocol_of(section) == "responses":
            # The TUI's sampling defaults are for Chat Completions. Responses
            # reasoning models must be allowed to use their own sampling policy.
            section.pop("temperature", None)

    context_window = int(agent["max_len"])
    agent["max_len"] = context_window
    output_tokens = int(llm["max_tokens"])
    if context_window <= 0 or not 0 < output_tokens < context_window:
        raise ValueError(
            "OPENAI_MAX_TOKENS must be positive and smaller than OPENAI_CONTEXT_WINDOW"
        )
    input_budget = context_window - output_tokens
    requested = int(agent.get("max_input_tokens") or 0)
    agent["max_input_tokens"] = min(requested, input_budget) if requested > 0 else input_budget
    watchdog = int(agent.get("reasoning_only_max_tokens") or 0)
    if watchdog > 0:
        agent["reasoning_only_max_tokens"] = min(watchdog, output_tokens - 1)
