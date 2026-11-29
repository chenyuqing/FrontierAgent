"""Build a session client using the selected wire protocol.

Chat Completions keeps its reasoning-content adapter; native Anthropic and
Responses use the same protocol builders as the task workflows. Streaming is
a per-call concern, so there is no client-construction streaming flag.
"""

from __future__ import annotations

import os
from collections.abc import MutableMapping
from typing import Any

from apodex.config import ModelConfig
from frontier_agent.core.llm import LLMClient


def build_llm(cfg: ModelConfig) -> LLMClient:
    """Use the session's selected protocol for auxiliary calls as well as tasks."""
    if cfg.protocol != "chat_completions":
        from frontier_agent.infra.protocol_client import build_protocol_client

        client = build_protocol_client({
            "protocol": cfg.protocol,
            "model": cfg.model,
            "api_key": cfg.api_key,
            "base_url": cfg.base_url,
            "max_tokens": cfg.max_tokens,
            "effort": cfg.reasoning_effort,
        }, title="FrontierAgent-Session")
        if client is None:
            raise ValueError(f"Unsupported session protocol: {cfg.protocol!r}")
        return client
    # Imported lazily so ``--help`` / config errors don't pull the LLM stack.
    from frontier_agent.infra.openai_client import OpenAIClient

    kwargs: dict[str, Any] = {
        "model": cfg.model,
        "temperature": cfg.temperature,
        # langchain ``max_tokens`` maps onto OpenAI ``max_completion_tokens``.
        "max_completion_tokens": cfg.max_tokens,
    }
    # Neither is an ``OpenAIClient`` parameter, and neither is a
    # Chat-Completions field, so both ride ``extra_body`` — the same route the
    # workflow profile loaders use. Omitted entirely when unset, so a profile
    # that says nothing keeps the server's own defaults.
    extra_body: dict[str, Any] = {}
    if cfg.top_p is not None:
        extra_body["top_p"] = cfg.top_p
    if cfg.top_k is not None:
        extra_body["top_k"] = cfg.top_k
    if extra_body:
        kwargs["extra_body"] = extra_body
    if cfg.api_key:
        kwargs["api_key"] = cfg.api_key
    if cfg.base_url:
        kwargs["base_url"] = cfg.base_url
    return OpenAIClient(**kwargs)


def publish_model_overrides(
    cfg: ModelConfig, *, environ: MutableMapping[str, str] | None = None,
    provider: str | None = None, endpoint: bool = False,
) -> None:
    """Republish the resolved model settings into the environment.

    Reaching ``ModelConfig`` is not enough on its own. The native workflows
    build their own LLM config from their profile YAML, which interpolates
    ``${OPENAI_MODEL}`` / ``${OPENAI_BASE_URL}`` / ``${OPENAI_API_KEY}`` /
    ``${OPENAI_MAX_TOKENS}`` from the environment
    (``workflows/stateful_react_agent/profiles/tui.yaml``), and never consults
    this object — so an in-session ``/model`` switch (like the CLI's
    ``--model`` / ``--max-tokens``) has to be written back here for the next
    task's profile render to see it.

    ``endpoint=True`` additionally republishes the base URL / API key (and,
    when given, the provider label). A switch that moves between providers has
    to move all of them, and switching back to a same-endpoint choice has to
    restore them — the workflow and the ``report_llm`` pass both render from
    these variables per task.

    Writing unconditionally is safe because these fields resolve *from* these
    same variables, so with no switch in play this restates the value that was
    already there.
    """
    env = os.environ if environ is None else environ
    if cfg.model:
        env["OPENAI_MODEL"] = cfg.model
    if cfg.max_tokens:
        env["OPENAI_MAX_TOKENS"] = str(cfg.max_tokens)
    env["OPENAI_PROTOCOL"] = cfg.protocol
    env["OPENAI_REASONING_EFFORT"] = cfg.reasoning_effort
    if endpoint:
        env["OPENAI_BASE_URL"] = cfg.base_url or ""
        env["OPENAI_API_KEY"] = cfg.api_key
        if provider:
            env["OPENAI_PROVIDER"] = provider
