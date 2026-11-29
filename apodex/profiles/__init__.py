"""YAML-driven agent profiles for apodex.

A *profile* is everything that makes the terminal behave as one kind of agent
(coding, research, …): the LLM to use, the tools it may call, the skills to
inject, and the system prompt. Profiles are YAML files — model/base_url/tools/
skills live in the YAML; **secrets (API keys) live only in ``.env``**, pulled in
via ``config/providers.yaml`` (``llm.provider:``) or explicit ``${VAR}`` refs.

Discovery: built-in profiles ship next to this file; a user's
``~/.apodex/profiles/<name>.yaml`` overrides a built-in of the same name.

This mirrors how the shipped workflows load their profile YAMLs (see any
``workflows/<name>/profile.py`` and ``config/providers.yaml``); we reuse ``frontier_agent.infra.config._resolve_env_vars`` for ``${VAR}`` expansion
and ``frontier_agent.infra.providers.resolve_provider`` for credential injection.

The public API is ``AgentProfile`` / ``get_profile`` / ``profile_names``.
"""

from __future__ import annotations

import importlib
import logging
import os
import re
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field, replace
from functools import cache
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from apodex.config import (
    ModelConfig,
    RuntimeConfigStatus,
    apply_closed_book_filter,
    inspect_runtime_config,
)
from frontier_agent.infra.providers import environment_variable_source

logger = logging.getLogger(__name__)

_PKG_DIR = Path(__file__).resolve().parent
_USER_DIR = Path(os.path.expanduser("~/.apodex/profiles"))
_TERMINAL_WORKFLOW_MODES = ("react", "agent_team")

# ``workflow:`` → the module and loader that resolve its ``workflow_profile:``.
# Add a row when a new workflow ships a profile loader.
_WORKFLOW_PROFILE_LOADERS = {
    "stateful-react-agent": (
        "workflows.stateful_react_agent.profile", "load_react_profile",
    ),
    "agent_team": ("workflows.agent_team.profile", "load_swarm_profile"),
}
# Where a workflow profile lists the tools it binds: one allowlist for the ReAct
# agent, one per role for the team.
_WORKFLOW_TOOL_KEYS = ("agent_tools", "main_agent_tools", "sub_agent_tools")


@cache
def _workflow_tool_names(workflow: str, workflow_profile: str) -> tuple[str, ...]:
    """The tools ``workflow`` binds under ``workflow_profile``.

    Resolved through the workflow's own loader rather than by reading the YAML
    path, so profile aliases, ``${VAR}`` expansion and shipped overrides give
    the same answer here as they do at dispatch — one source of truth instead
    of a second list to keep in step.
    """
    entry = _WORKFLOW_PROFILE_LOADERS.get(workflow)
    if entry is None or not workflow_profile:
        return ()
    module_path, loader_name = entry
    # The loaders log their own config diagnostics (provider label mismatches,
    # empty keys). Dispatch loads the same profile again and logs them there,
    # where ``_route_engine_logs`` puts them in front of the user; emitting them
    # here as well only doubles them onto a stderr the TUI is about to cover.
    previous = logging.root.manager.disable
    try:
        loader = getattr(importlib.import_module(module_path), loader_name)
        logging.disable(logging.WARNING)
        agent = (loader(workflow_profile) or {}).get("agent") or {}
    except Exception:
        # A preflight reports on the run; it must never be the thing that stops
        # one. An unreadable workflow profile simply checks no tool credentials.
        return ()
    finally:
        logging.disable(previous)
    names = [str(t) for key in _WORKFLOW_TOOL_KEYS for t in (agent.get(key) or [])]
    return tuple(dict.fromkeys(names))


@dataclass(frozen=True)
class ModelChoice:
    """One selectable ``/model`` entry resolved to the endpoint it runs on.

    A bare entry (``gpt-5-mini``) keeps the profile's own endpoint. A
    ``provider:model`` entry (``deepseek:deepseek-chat``) resolves the named
    ``config/providers.yaml`` entry, so switching moves the base URL and API
    key with the model — the credentials come from ``.env`` exactly as they do
    for ``llm.provider:``.
    """

    name: str          # what the picker shows and ``/model`` accepts
    model: str         # the id sent on the wire
    base_url: str | None
    api_key: str
    provider: str
    #: What the picker prefixes the model with ("``<label> -> <model>``") so the
    #: endpoint is confirmable before switching: the explicitly named provider,
    #: else the endpoint's host. Empty falls back to ``provider``.
    label: str = ""
    #: False when this endpoint cannot be adopted at runtime — a native
    #: Anthropic/Bedrock wire protocol the OpenAI-compatible session client
    #: and workflow render cannot follow, or a provider whose key is unset.
    #: ``reason`` carries the actionable message for the failed switch.
    switchable: bool = True
    reason: str = ""
    protocol: str = "chat_completions"
    reasoning_effort: str = ""

    @property
    def display(self) -> str:
        """``<provider> -> <model>`` for the ``/model`` listing and picker."""
        return f"{self.label or self.provider} -> {self.model}"


@dataclass(frozen=True)
class AgentProfile:
    """A resolved profile: LLM config + prompt + tools + skills + observers.

    ``system_prompt`` / ``tools`` stay callables (bound at load time) so the
    session's per-run call sites — ``profile.system_prompt(cwd)`` /
    ``profile.tools()`` — are unchanged.
    """

    name: str
    description: str
    model_config: ModelConfig                  # active LLM config (default model)
    models: list[str]                          # selectable models (/model); [0] = default
    system_prompt: Callable[[str], str]        # (cwd) -> system prompt
    tools: Callable[[], list[Any]]             # () -> [Tool]
    skills: list[str]                          # skill ids; [] none, ["*"] all
    extra_observers: Callable[[list[str]], list[Any]]  # (tool_names) -> [observer]
    max_turns: int | None = None               # profile default (CLI overrides)
    provider: str = "custom"
    api_key_env: str | None = None
    base_url_env: str | None = None
    model_env: str | None = None
    #: ``models`` entry → the endpoint it resolves to (``ModelChoice``). A
    #: ``provider:model`` entry carries its own base_url/api_key, which is what
    #: lets ``/model`` switch between providers rather than just model ids.
    model_choices: Mapping[str, ModelChoice] = field(default_factory=dict)
    path: str = ""
    # Optional native workflow selector.  Profiles without one continue to use
    # the lightweight terminal ReAct loop.
    workflow: str | None = None
    workflow_profile: str | None = None
    # The tool names the YAML declares. ``tools`` is a factory that imports and
    # builds the tool registry, which a local config preflight has no reason to
    # pay for, so the declared names are kept alongside it. Read
    # ``tool_names`` — not this — for what the profile actually runs with.
    declared_tools: tuple[str, ...] = ()

    @property
    def tool_names(self) -> tuple[str, ...]:
        """The tool names this profile actually runs with.

        A workflow-backed profile (``react``, ``agent_team``) never binds
        ``declared_tools``: dispatch hands the run to the native workflow, whose
        own profile carries the allowlists. Reading the top-level list would
        report on tools that are not bound and miss tools that are.

        Closed-book env flags (``REACT_NO_WEB`` / ``SWARM_NO_WEB``) drop the
        web tools before they are bound at runtime, so they are dropped here
        too — otherwise the preflight warns about credentials for tools that
        will not run. The raw workflow read stays cached; only this filtering
        re-reads the live environment per access.
        """
        if self.workflow:
            raw = _workflow_tool_names(self.workflow, self.workflow_profile or "")
            effective = apply_closed_book_filter(
                raw, workflow=self.workflow, mode=self.name, env=os.environ,
            )
            # Preserve the workflow profile's order, not the frozenset order.
            keep = set(effective)
            return tuple(t for t in raw if t in keep)
        return self.declared_tools

    def runtime_config(
        self, cfg: ModelConfig, *, mode: str | None = None,
    ) -> RuntimeConfigStatus:
        """Return the safe, local preflight view for ``cfg``."""
        return inspect_runtime_config(cfg, profile=self, mode=mode)


def _robustness_observers(tool_names: list[str]) -> list[Any]:
    """Generic, reusable hardening shared by all profiles (best-effort: any
    observer that fails to import is simply skipped).

    - TextRepetitionGuard (hint-only): nudge a model that loops on the same
      output. We keep the DEFAULT (``enable_stop=False``) because this is a
      top-level interactive agent — a false-positive stop would cut a
      legitimate session short.
    - LeakedToolCallRetryObserver: recover tool calls a (weaker) model emits as
      plain text instead of structured tool_calls.
    """
    obs: list[Any] = []
    try:
        from frontier_agent.components.observers.text_repetition_guard import (
            TextRepetitionGuard,
        )
        obs.append(TextRepetitionGuard())  # hint-only (main-agent default)
    except Exception:
        pass
    try:
        from frontier_agent.components.observers.leaked_tool_call_retry import (
            LeakedToolCallRetryObserver,
        )
        obs.append(LeakedToolCallRetryObserver(tool_names=tool_names))
    except Exception:
        pass
    return obs


def _static_prompt(text: str) -> Callable[[str], str]:
    def _p(_cwd: str) -> str:
        return text
    return _p


def _prompt_builder(base: str) -> Callable[[str], str]:
    from apodex.prompts import build_research_prompt, build_system_prompt
    return {
        "coding": build_system_prompt,
        "research": build_research_prompt,
    }.get(base, build_system_prompt)


def _tool_factory(names: list[str]) -> Callable[[], list[Any]]:
    def _factory() -> list[Any]:
        from apodex.agent_tools import terminal_tool_registry
        reg = terminal_tool_registry()
        out: list[Any] = []
        for n in names:
            if n not in reg:
                raise KeyError(
                    f"unknown tool {n!r} in profile; "
                    f"available: {', '.join(sorted(reg))}"
                )
            out.append(reg[n])
        return out
    return _factory


def _model_list(llm: dict[str, Any]) -> list[str]:
    """The selectable models: ``llm.models`` (list) or the single ``llm.model``.
    First entry is the default. Duplicates removed, order preserved.

    A candidate may itself be a comma-separated list — env files are flat, so
    several ids reach the profile through one ``${VAR}`` (``${OPENAI_MODELS}``
    in the shipped modes) and fan out here.
    """
    raw = llm.get("models")
    candidates = list(raw) if isinstance(raw, list) else []
    single = llm.get("model")
    if single:
        candidates.append(single)
    out: list[str] = []
    for m in candidates:
        for part in str(m).split(","):
            s = part.strip()
            if s and s not in out:
                out.append(s)
    return out


def _endpoint_label(base_url: str | None) -> str:
    """``host[:port]`` for the picker's provider label; "" when unusable."""
    if not base_url:
        return ""
    parts = urlsplit(base_url)
    host = parts.hostname or ""
    if host and parts.port:
        host = f"{host}:{parts.port}"
    return host


def _model_choices(
    llm: dict[str, Any], base: ModelConfig, base_provider: str,
) -> dict[str, ModelChoice]:
    """Resolve every selectable name to the endpoint it actually runs on.

    ``<provider>:<model>`` where ``<provider>`` names a ``providers.yaml``
    entry resolves that entry's credentials; a bare name keeps the profile's
    own endpoint. The provider prefix is only treated as one when it matches a
    registered name, so a model id that merely contains a colon (Bedrock
    versions, for one) stays a same-endpoint entry.
    """
    from frontier_agent.infra.providers import (
        load_providers,
        provider_metadata,
        resolve_provider,
    )

    try:
        providers = load_providers()
    except Exception as exc:  # registry optional — bare entries still resolve
        logger.debug("providers registry unavailable for model choices: %s", exc)
        providers = {}

    # Explicitly named provider wins; otherwise the host tells the user which
    # endpoint a switch would actually hit.
    base_label = (
        os.environ.get("OPENAI_PROVIDER", "").strip()
        or _endpoint_label(base.base_url)
    )

    choices: dict[str, ModelChoice] = {}
    for name in _model_list(llm):
        provider_name, sep, model_id = name.partition(":")
        if not (sep and provider_name in providers):
            choices[name] = ModelChoice(
                name=name,
                model=name,
                base_url=base.base_url,
                api_key=base.api_key,
                provider=base_provider,
                label=base_label,
                protocol=base.protocol,
                reasoning_effort=base.reasoning_effort,
            )
            continue

        provider_type = str(providers[provider_name].get("type") or "openai_compat").lower()
        creds = resolve_provider(provider_name)
        api_key = str(creds.get("api_key") or "")
        switchable, reason = True, ""
        if provider_type not in ("openai", "openai_compat"):
            switchable = False
            reason = (
                f"provider {provider_name!r} speaks the {provider_type!r} wire "
                "protocol, which runtime switching cannot adopt; use an "
                "OpenAI-compatible entry for this model instead"
            )
        elif not api_key:
            switchable = False
            try:
                key_env = provider_metadata(provider_name).api_key_env
            except Exception:
                key_env = None
            reason = (
                f"no API key for provider {provider_name!r} — set "
                f"{key_env or 'its key variable'} in .env"
            )
        choices[name] = ModelChoice(
            name=name,
            model=model_id,
            base_url=(str(creds["base_url"]) if creds.get("base_url") else None),
            api_key=api_key,
            provider=provider_name,
            label=provider_name,
            switchable=switchable,
            reason=reason,
        )
    return choices


# ``OPENAI_MODEL_2`` / ``OPENAI_BASE_URL_2`` / ``OPENAI_API_KEY_2`` — one
# numbered triple per extra endpoint, all inside .env.
_INDEXED_SLOT_RE = re.compile(r"^OPENAI_MODEL_(\d+)$")


def _env_slot_choices(base: ModelConfig, base_provider: str) -> list[ModelChoice]:
    """Extra endpoints from numbered ``OPENAI_MODEL_<n>`` .env triples.

    Every group of ``OPENAI_MODEL_<n>`` (plus optional ``OPENAI_BASE_URL_<n>``,
    ``OPENAI_API_KEY_<n>``, ``OPENAI_PROVIDER_<n>``) is one more endpoint in the
    ``/model`` picker — the whole provider lives in .env, no registry edit. A
    slot that omits the URL or key falls back to the profile's own, so one can
    also just name another model on the base endpoint.

    ``OPENAI_MODEL_<n>`` accepts a comma-separated list: several models served
    by one provider share the slot's URL and key (``OPENAI_MODEL_2=a,b``).
    Returns choices in slot order (listed order within a slot); the caller
    merges them, so a model id that also exists on another endpoint stays
    selectable under a disambiguated name instead of being dropped.
    """
    slots: list[tuple[int, str]] = []
    for key, value in os.environ.items():
        match = _INDEXED_SLOT_RE.match(key)
        if match and value.strip():
            slots.append((int(match.group(1)), value))

    choices: list[ModelChoice] = []
    for number, raw in sorted(slots):
        base_url = os.environ.get(f"OPENAI_BASE_URL_{number}", "").strip()
        api_key = os.environ.get(f"OPENAI_API_KEY_{number}", "").strip()
        provider = os.environ.get(f"OPENAI_PROVIDER_{number}", "").strip()
        protocol = os.environ.get(f"OPENAI_PROTOCOL_{number}", "").strip().lower() or (
            "chat_completions" if base_url else base.protocol
        )
        effort = os.environ.get(f"OPENAI_REASONING_EFFORT_{number}", "").strip()
        if not base_url and f"OPENAI_REASONING_EFFORT_{number}" not in os.environ:
            effort = base.reasoning_effort
        api_key = api_key or base.api_key
        # The slot's own provider name, else the host the models will actually
        # be called at (the slot's URL, or the base one it falls back to).
        label = provider or _endpoint_label(base_url or base.base_url)
        switchable, reason = True, ""
        if not api_key and protocol != "codex_cli":
            switchable = False
            reason = f"no API key — set OPENAI_API_KEY_{number} in .env"
        for part in raw.split(","):
            model = part.strip()
            if not model:
                continue
            choices.append(ModelChoice(
                name=model,
                model=model,
                base_url=base_url or base.base_url,
                api_key=api_key,
                provider=provider or base_provider,
                label=label,
                switchable=switchable,
                reason=reason,
                protocol=protocol,
                reasoning_effort=effort,
            ))
    return choices


def _merge_choice(
    choices: dict[str, ModelChoice], choice: ModelChoice,
) -> str:
    """Add ``choice`` under a unique selectable name; "" for an exact duplicate.

    Two endpoints that serve the same model id both stay selectable — the
    later one under ``<model>@<label>`` — because dropping it would hide a
    provider the user configured. Same endpoint (model + URL + key) is a real
    duplicate and is skipped.
    """
    existing = choices.get(choice.name)
    if existing is None:
        choices[choice.name] = choice
        return choice.name
    if (existing.model, existing.base_url, existing.api_key, existing.protocol, existing.reasoning_effort) == (
        choice.model, choice.base_url, choice.api_key, choice.protocol, choice.reasoning_effort,
    ):
        return ""

    base_alias = f"{choice.model}@{choice.label or choice.provider}"
    alias, counter = base_alias, 2
    while alias in choices:
        alias = f"{base_alias}-{counter}"
        counter += 1
    choices[alias] = replace(choice, name=alias)
    return alias


def _model_env_source(llm: dict[str, Any]) -> str | None:
    raw = llm.get("models")
    if isinstance(raw, list) and raw:
        return environment_variable_source(raw[0])
    return environment_variable_source(llm.get("model"))


def _resolve_llm(
    llm: dict[str, Any], source_llm: dict[str, Any],
) -> tuple[ModelConfig, list[str], str, str | None, str | None, str | None]:
    """Build the active :class:`ModelConfig` + the selectable model list from a
    profile's (env-expanded) ``llm`` block.

    ``llm.provider`` (a ``config/providers.yaml`` name) injects api_key/base_url;
    explicit ``api_key`` / ``base_url`` (incl. ``${VAR}`` refs) win.
    """
    provider = llm.get("provider")
    provider_name = str(provider) if provider else "custom"
    api_key_env = environment_variable_source(source_llm.get("api_key"))
    base_url_env = environment_variable_source(source_llm.get("base_url"))
    if provider:
        from frontier_agent.infra.providers import provider_metadata, resolve_provider
        creds = resolve_provider(str(provider))
        metadata = provider_metadata(str(provider))
        llm.setdefault("api_key", creds.get("api_key") or "")
        llm.setdefault("base_url", creds.get("base_url"))
        if "api_key" not in source_llm:
            api_key_env = metadata.api_key_env
        if "base_url" not in source_llm:
            base_url_env = metadata.base_url_env
    models = _model_list(llm)
    cfg = ModelConfig(
        model=models[0] if models else "",  # preflight reports an actionable error
        api_key=str(llm.get("api_key") or ""),
        base_url=(str(llm["base_url"]) if llm.get("base_url") else None),
        temperature=float(llm.get("temperature", 0.0)),
        # Absent stays absent rather than becoming a default: sending an explicit
        # top_p/top_k a profile never asked for would change sampling for every
        # existing mode.
        top_p=(float(llm["top_p"]) if llm.get("top_p") is not None else None),
        top_k=(
            int((llm.get("extra_body") or {})["top_k"])
            if (llm.get("extra_body") or {}).get("top_k") is not None
            else None
        ),
        max_tokens=int(llm.get("max_tokens", 8192)),
        context_window=int(llm.get("context_window", 128_000)),
        protocol=str(llm.get("protocol") or "chat_completions").strip().lower(),
        reasoning_effort=str(llm.get("effort") or "").strip(),
    )
    return (
        cfg,
        models,
        provider_name,
        api_key_env,
        base_url_env,
        _model_env_source(source_llm),
    )


def _profile_path(name: str) -> Path:
    for d in (_USER_DIR, _PKG_DIR):  # user dir wins over built-in
        p = d / f"{name}.yaml"
        if p.is_file():
            return p
    raise KeyError(
        f"unknown mode {name!r}; available: {', '.join(profile_names())}"
    )


def _build(name: str) -> AgentProfile:
    import yaml

    from frontier_agent.infra.config import _resolve_env_vars

    path = _profile_path(name)
    source = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    raw = _resolve_env_vars(source)
    if not isinstance(raw, dict):
        raise ValueError(f"profile {path} must be a YAML mapping")

    agent = dict(raw.get("agent") or {})
    override = str(agent.get("system_prompt") or "").strip()
    system_prompt = (
        _static_prompt(override) if override
        else _prompt_builder(str(agent.get("base_prompt") or "coding"))
    )
    max_turns = agent.get("max_turns")
    llm_block = dict(raw.get("llm") or {})
    model_config, models, provider, api_key_env, base_url_env, model_env = _resolve_llm(
        llm_block, dict(source.get("llm") or {}),
    )
    model_choices = _model_choices(llm_block, model_config, provider)
    for slot in _env_slot_choices(model_config, provider):
        name = _merge_choice(model_choices, slot)
        if name:
            models.append(name)
    return AgentProfile(
        name=str(raw.get("name") or name),
        description=str(raw.get("description") or ""),
        model_config=model_config,
        models=models,
        model_choices=model_choices,
        system_prompt=system_prompt,
        tools=_tool_factory([str(t) for t in (raw.get("tools") or [])]),
        declared_tools=tuple(str(t) for t in (raw.get("tools") or [])),
        skills=[str(s) for s in (raw.get("skills") or [])],
        extra_observers=_robustness_observers,
        max_turns=int(max_turns) if max_turns is not None else None,
        provider=provider,
        api_key_env=api_key_env,
        base_url_env=base_url_env,
        model_env=model_env,
        path=str(path),
        workflow=(str(raw["workflow"]) if raw.get("workflow") else None),
        workflow_profile=(str(raw["workflow_profile"]) if raw.get("workflow_profile") else None),
    )


_CACHE: dict[str, AgentProfile] = {}


def profile_names() -> list[str]:
    """All discoverable profile names (built-in + user override dir)."""
    names: set[str] = set()
    for d in (_PKG_DIR, _USER_DIR):
        if d.is_dir():
            names.update(p.stem for p in d.glob("*.yaml"))
    return sorted(names)


def terminal_mode_names() -> list[str]:
    """The deliberately small mode surface exposed by the terminal product."""
    available = set(profile_names())
    return [name for name in _TERMINAL_WORKFLOW_MODES if name in available]


def get_profile(name: str) -> AgentProfile:
    """Return the profile for ``name`` (built once, cached). Raises ``KeyError``
    for an unknown name."""
    if name not in _CACHE:
        _CACHE[name] = _build(name)
    return _CACHE[name]


__all__ = ["AgentProfile", "get_profile", "profile_names"]
