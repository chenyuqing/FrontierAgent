# pyright: reportWildcardImportFromLibrary=false
"""FrontierAgent composition of AgentCore's OpenAI Chat Completions client.

Importing this module wires FrontierAgent's session-affinity policy into the
shared provider. Every ``OpenAIClient`` in the product must be constructed
through this module; building ``agent_core.providers.openai_chat.OpenAIClient``
directly before this import silently drops the session id.
"""

import functools
import os
import sys
from typing import Any

import agent_core.providers.openai_chat as _implementation
from agent_core.providers.openai_chat import *  # noqa: F403

from frontier_agent.infra.session_context import get_task_session_id, mirror_session_query

_implementation.configure_session_query_resolver(mirror_session_query)
_implementation.configure_session_scope_resolver(get_task_session_id)

USER_AGENT_ENV = "FRONTIER_AGENT_LLM_USER_AGENT"


def _install_user_agent_override(cls: Any) -> None:
    """Apply ``FRONTIER_AGENT_LLM_USER_AGENT`` to every client ``cls`` builds.

    Some OpenAI-compatible gateways reject the SDK's default
    ``User-Agent: AsyncOpenAI/Python …`` outright ("Your request was blocked")
    while accepting an identical body from any other client. AgentCore exposes
    no hook for this, so the constructor is wrapped once, the same way the
    session resolvers above are installed at import. An explicit per-factory
    ``User-Agent`` header still wins over the environment fallback.
    """
    original = cls.__init__
    if getattr(original, "_frontier_agent_user_agent", False):
        return

    @functools.wraps(original)
    def __init__(self: Any, *args: Any, default_headers: dict[str, str] | None = None, **kwargs: Any) -> None:
        headers = dict(default_headers or {})
        override = os.environ.get(USER_AGENT_ENV, "").strip()
        if override and not any(key.lower() == "user-agent" for key in headers):
            headers["User-Agent"] = override
        original(self, *args, default_headers=headers or None, **kwargs)

    __init__._frontier_agent_user_agent = True  # type: ignore[attr-defined]
    cls.__init__ = __init__


_install_user_agent_override(_implementation.OpenAIClient)

sys.modules[__name__] = _implementation
