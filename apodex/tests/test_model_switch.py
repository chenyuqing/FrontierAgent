"""``/model`` switching between *providers*, not just model ids.

A bare ``OPENAI_MODELS`` entry keeps the profile's own endpoint; a
``provider:model`` entry resolves the named ``config/providers.yaml`` entry, so
a switch moves the base URL and API key too. These tests pin both halves: the
loader resolving each entry to its endpoint, and a live session republishing
the switched endpoint into the environment the workflows render from.
"""

from __future__ import annotations

import asyncio
import os

import pytest

import apodex.profiles as P
from apodex.config import ModelConfig
from apodex.render import Renderer
from frontier_agent.infra import providers

# The profile/provider loaders pull the checkout's .env into os.environ
# (``load_dotenv``), so a developer's real numbered slots (``OPENAI_MODEL_2`` …)
# and ``OPENAI_MODELS`` would otherwise appear mid-test. These tests own the
# ``OPENAI_*`` namespace for their duration — see ``isolated_openai_env``.
pytestmark = pytest.mark.usefixtures("isolated_openai_env")

_REGISTRY = """\
providers:
  openai:
    type: openai
    api_key: ${OPENAI_API_KEY}
    base_url: ${OPENAI_BASE_URL:-https://base.example/v1}
  mini:
    type: openai_compat
    api_key: ${MINI_KEY}
    base_url: ${MINI_URL:-https://mini.example/v1}
  keyless:
    type: openai_compat
    api_key: ${KEYLESS_KEY}
    base_url: https://keyless.example/v1
  native:
    type: anthropic
    api_key: ${NATIVE_KEY}
    base_url: https://api.anthropic.com
"""


@pytest.fixture(autouse=True)
def _fresh_caches():
    P._CACHE.clear()
    providers._reset_cache()
    yield
    P._CACHE.clear()
    providers._reset_cache()


@pytest.fixture
def registry(tmp_path, monkeypatch):
    """A small two-provider registry plus the .env values it expands."""
    path = tmp_path / "providers.yaml"
    path.write_text(_REGISTRY, encoding="utf-8")
    monkeypatch.setenv("FRONTIER_AGENT_PROVIDERS_PATH", str(path))
    monkeypatch.setenv("OPENAI_API_KEY", "base-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://base.example/v1")
    monkeypatch.setenv("OPENAI_MODEL", "base-model")
    monkeypatch.setenv("MINI_KEY", "mini-key")
    monkeypatch.setenv("MINI_URL", "https://mini.example/v1")
    monkeypatch.delenv("KEYLESS_KEY", raising=False)
    monkeypatch.delenv("NATIVE_KEY", raising=False)
    return path


def _react_profile(monkeypatch, models: str) -> P.AgentProfile:
    monkeypatch.setenv("OPENAI_MODELS", models)
    return P.get_profile("react")


def test_provider_qualified_choice_carries_its_own_endpoint(registry, monkeypatch):
    profile = _react_profile(monkeypatch, "mini:mini-chat,plain-b")

    mini = profile.model_choices["mini:mini-chat"]
    assert (mini.model, mini.base_url, mini.api_key, mini.provider) == (
        "mini-chat", "https://mini.example/v1", "mini-key", "mini",
    )
    assert mini.switchable

    # A bare entry keeps the profile's endpoint; the default stays first.
    plain = profile.model_choices["plain-b"]
    assert (plain.model, plain.base_url, plain.api_key, plain.provider) == (
        "plain-b", "https://base.example/v1", "base-key", "openai",
    )
    assert profile.models == ["base-model", "mini:mini-chat", "plain-b"]
    assert profile.model_config.model == "base-model"


def test_unswitchable_choices_say_why(registry, monkeypatch):
    profile = _react_profile(
        monkeypatch, "native:claude-sonnet-4-6,keyless:some-model",
    )

    native = profile.model_choices["native:claude-sonnet-4-6"]
    assert not native.switchable
    assert "anthropic" in native.reason

    keyless = profile.model_choices["keyless:some-model"]
    assert not keyless.switchable
    assert "KEYLESS_KEY" in keyless.reason


def test_session_model_switch_moves_provider_and_publishes_env(
    registry, tmp_path, monkeypatch,
):
    from workflows.stateful_react_agent.profile import load_react_profile

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    # Set before the session builds its profile — the choice table is resolved
    # at profile load time.
    monkeypatch.setenv("OPENAI_MODELS", "mini:mini-chat,plain-b,native:claude-sonnet-4-6")
    from apodex.session import TerminalSession

    cfg = ModelConfig(
        model="base-model", api_key="base-key",
        base_url="https://base.example/v1", max_tokens=32768,
    )
    session = TerminalSession(
        cfg=cfg, cwd=str(tmp_path), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )

    asyncio.run(session._slash("/model mini:mini-chat"))

    assert (session.cfg.model, session.cfg.base_url, session.cfg.api_key) == (
        "mini-chat", "https://mini.example/v1", "mini-key",
    )
    assert session.model_label == "mini:mini-chat"
    # The workflow renders its LLM block from the environment per task.
    import os
    assert os.environ["OPENAI_MODEL"] == "mini-chat"
    assert os.environ["OPENAI_BASE_URL"] == "https://mini.example/v1"
    assert os.environ["OPENAI_API_KEY"] == "mini-key"
    assert os.environ["OPENAI_PROVIDER"] == "mini"
    rendered = load_react_profile("tui")["llm"]
    assert (rendered["model"], rendered["base_url"], rendered["api_key"]) == (
        "mini-chat", "https://mini.example/v1", "mini-key",
    )

    # Switching back to a same-endpoint entry restores the base provider.
    asyncio.run(session._slash("/model plain-b"))
    assert (session.cfg.model, session.cfg.base_url) == (
        "plain-b", "https://base.example/v1",
    )
    assert os.environ["OPENAI_BASE_URL"] == "https://base.example/v1"
    assert os.environ["OPENAI_PROVIDER"] == "openai"

    # An unsupported protocol is refused without changing anything.
    asyncio.run(session._slash("/model native:claude-sonnet-4-6"))
    assert session.cfg.model == "plain-b"


def test_numbered_env_slots_are_selectable_endpoints(tmp_path, monkeypatch):
    """``OPENAI_MODEL_2`` + URL/key in .env is a whole provider, no registry edit.

    The slot's model value takes a comma-separated list, so one provider with
    several models keeps its URL/key written once.
    """
    monkeypatch.setenv("OPENAI_API_KEY", "base-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://base.example/v1")
    monkeypatch.setenv("OPENAI_MODEL", "base-model")
    monkeypatch.delenv("OPENAI_MODELS", raising=False)
    monkeypatch.setenv("OPENAI_MODEL_2", "glm-5.3-flash, glm-5.3")
    monkeypatch.setenv("OPENAI_BASE_URL_2", "https://hub.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY_2", "hub-key")
    monkeypatch.setenv("OPENAI_MODEL_3", "second-model")  # falls back to base key/url

    profile = P.get_profile("react")

    assert profile.models == [
        "base-model", "glm-5.3-flash", "glm-5.3", "second-model",
    ]
    for name in ("glm-5.3-flash", "glm-5.3"):
        slot = profile.model_choices[name]
        assert (slot.model, slot.base_url, slot.api_key, slot.switchable) == (
            name, "https://hub.example/v1", "hub-key", True,
        )
    fallback = profile.model_choices["second-model"]
    assert (fallback.base_url, fallback.api_key) == (
        "https://base.example/v1", "base-key",
    )
    assert profile.model_config.model == "base-model"


def test_session_switch_to_a_numbered_slot(tmp_path, monkeypatch):
    """The .env-only form must drive the same switch as a registry choice."""
    from apodex.session import TerminalSession

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("OPENAI_API_KEY", "base-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://base.example/v1")
    monkeypatch.setenv("OPENAI_MODEL", "base-model")
    monkeypatch.delenv("OPENAI_MODELS", raising=False)
    monkeypatch.setenv("OPENAI_MODEL_2", "glm-5.3-flash,glm-5.3")
    monkeypatch.setenv("OPENAI_BASE_URL_2", "https://hub.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY_2", "hub-key")

    session = TerminalSession(
        cfg=ModelConfig(
            model="base-model", api_key="base-key",
            base_url="https://base.example/v1", max_tokens=32768,
        ),
        cwd=str(tmp_path), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )

    asyncio.run(session._slash("/model 2"))

    assert (session.cfg.model, session.cfg.base_url, session.cfg.api_key) == (
        "glm-5.3-flash", "https://hub.example/v1", "hub-key",
    )
    assert session.model_label == "glm-5.3-flash"
    assert os.environ["OPENAI_BASE_URL"] == "https://hub.example/v1"
    assert os.environ["OPENAI_API_KEY"] == "hub-key"

    # The slot's second model switches by name and keeps the same endpoint.
    asyncio.run(session._slash("/model glm-5.3"))
    assert (session.cfg.model, session.cfg.base_url, session.cfg.api_key) == (
        "glm-5.3", "https://hub.example/v1", "hub-key",
    )


def test_same_model_id_on_two_endpoints_stays_selectable(tmp_path, monkeypatch, capsys):
    """A duplicate id gets a ``model@host`` alias instead of being dropped."""
    from apodex.session import TerminalSession

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("OPENAI_API_KEY", "base-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://base.example/v1")
    monkeypatch.setenv("OPENAI_MODEL", "base-model")
    monkeypatch.delenv("OPENAI_MODELS", raising=False)
    monkeypatch.setenv("OPENAI_MODEL_2", "shared-model,other")
    monkeypatch.setenv("OPENAI_BASE_URL_2", "https://hub.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY_2", "hub-key")
    monkeypatch.setenv("OPENAI_MODEL_3", "shared-model")
    monkeypatch.setenv("OPENAI_BASE_URL_3", "https://second.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY_3", "second-key")

    profile = P.get_profile("react")
    assert profile.models == [
        "base-model", "shared-model", "other", "shared-model@second.example",
    ]
    first = profile.model_choices["shared-model"]
    second = profile.model_choices["shared-model@second.example"]
    assert (first.base_url, first.api_key) == ("https://hub.example/v1", "hub-key")
    assert (second.model, second.base_url, second.api_key) == (
        "shared-model", "https://second.example/v1", "second-key",
    )

    session = TerminalSession(
        cfg=ModelConfig(
            model="base-model", api_key="base-key",
            base_url="https://base.example/v1", max_tokens=32768,
        ),
        cwd=str(tmp_path), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )

    asyncio.run(session._slash("/model"))
    out = capsys.readouterr().out
    assert "hub.example -> shared-model" in out
    assert "second.example -> shared-model  [shared-model@second.example]" in out

    # The alias switches to the second endpoint, not the first.
    asyncio.run(session._slash("/model shared-model@second.example"))
    assert session.cfg.model == "shared-model"
    assert session.cfg.base_url == "https://second.example/v1"
    assert session.cfg.api_key == "second-key"


def test_model_listing_shows_provider_arrows(tmp_path, monkeypatch, capsys):
    """The ``/model`` listing names each endpoint as ``provider -> model``."""
    from apodex.session import TerminalSession

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("OPENAI_API_KEY", "base-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://base.example/v1")
    monkeypatch.setenv("OPENAI_MODEL", "base-model")
    monkeypatch.delenv("OPENAI_MODELS", raising=False)
    monkeypatch.setenv("OPENAI_MODEL_2", "glm-5.3-flash")
    monkeypatch.setenv("OPENAI_BASE_URL_2", "https://hub.example/v1")
    monkeypatch.setenv("OPENAI_API_KEY_2", "hub-key")

    session = TerminalSession(
        cfg=ModelConfig(
            model="base-model", api_key="base-key",
            base_url="https://base.example/v1", max_tokens=32768,
        ),
        cwd=str(tmp_path), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )

    asyncio.run(session._slash("/model"))

    out = capsys.readouterr().out
    assert "base.example -> base-model  (current)" in out
    assert "hub.example -> glm-5.3-flash" in out


def test_model_screen_labels_stay_selectable_by_name() -> None:
    """The picker shows ``provider -> model`` but still dismisses with the name."""
    from apodex.tui.screens import ModelScreen

    screen = ModelScreen(
        ["m1", "m2"], current="m2",
        labels={"m1": "hub.example -> m1", "m2": "openai -> m2"},
    )
    options = screen._options()

    assert options[0].prompt == "hub.example -> m1"
    assert options[1].prompt == "openai -> m2  (current)"
    assert [option.id for option in options] == ["m1", "m2"]


def test_cli_model_flag_selects_a_provider_choice(registry, tmp_path, monkeypatch):
    """``--model deepseek:deepseek-chat`` must start on that endpoint."""
    import os

    from apodex import cli

    captured: dict = {}

    class _Session:
        def __init__(self, **kwargs):
            captured.update(kwargs)
            self.session_id = "test-session"
            self.history = []
            self.attachments = None

        async def run_task(self, task: str) -> None:
            captured["task"] = task

    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("OPENAI_MODELS", "mini:mini-chat,native:claude-sonnet-4-6")
    monkeypatch.setattr(cli, "TerminalSession", _Session)
    # Pin the execution-boundary decision: the real native-runtime preparation
    # rewrites HOME/XDG/PATH/SANDBOX_BACKEND in ``os.environ`` and the logger
    # routing mutates the root logger, neither of which monkeypatch can undo —
    # this test is about model resolution, not about which boundary starts.
    monkeypatch.setattr("apodex.docker.docker_available", lambda: (False, "stubbed"))
    monkeypatch.setattr(
        "apodex.native.prepare_native_runtime",
        lambda *args, **kwargs: tmp_path / ".apodex" / "runtime" / "native",
    )
    monkeypatch.setattr("apodex.sandbox.set_active_strategy", lambda strategy: None)
    monkeypatch.setattr(cli, "_route_engine_logs", lambda renderer, session_id: None)

    assert cli.main(["--no-tui", "-p", "hi", "--model", "mini:mini-chat"]) == 0

    cfg = captured["cfg"]
    assert (cfg.model, cfg.base_url, cfg.api_key) == (
        "mini-chat", "https://mini.example/v1", "mini-key",
    )
    assert os.environ["OPENAI_BASE_URL"] == "https://mini.example/v1"
    assert os.environ["OPENAI_PROVIDER"] == "mini"

    # An unswitchable choice fails closed instead of starting on the base key.
    assert cli.main(
        ["--no-tui", "-p", "hi", "--model", "native:claude-sonnet-4-6"],
    ) == 2


def test_resume_restores_the_provider_a_choice_was_switched_to(
    registry, tmp_path, monkeypatch,
):
    """A checkpoint stores the choice name, so resume restores its endpoint.

    The wire model id alone is ambiguous across providers — ``mini-chat`` and
    some other gateway's ``mini-chat`` need different URLs and keys.
    """
    from apodex import cli
    from apodex.session import TerminalSession

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("OPENAI_MODELS", "mini:mini-chat")
    monkeypatch.setattr("apodex.docker.docker_available", lambda: (False, "stubbed"))
    monkeypatch.setattr(
        "apodex.native.prepare_native_runtime",
        lambda *args, **kwargs: tmp_path / ".apodex" / "runtime" / "native",
    )
    monkeypatch.setattr("apodex.sandbox.set_active_strategy", lambda strategy: None)
    monkeypatch.setattr(cli, "_route_engine_logs", lambda renderer, session_id: None)

    workspace = tmp_path / "workspace"
    workspace.mkdir()
    monkeypatch.chdir(workspace)

    session = TerminalSession(
        cfg=ModelConfig(
            model="base-model", api_key="base-key",
            base_url="https://base.example/v1", max_tokens=32768,
        ),
        cwd=str(workspace), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )
    asyncio.run(session._slash("/model mini:mini-chat"))
    session._persist()

    captured: dict = {}

    class _Session:
        def __init__(self, **kwargs):
            captured.update(kwargs)
            self.session_id = kwargs.get("session_id") or "test-session"
            self.history = []
            self.attachments = None

        def restore(self, state: dict) -> None:
            captured["restored"] = True

        async def run_task(self, task: str) -> None:
            pass

    monkeypatch.setattr(cli, "TerminalSession", _Session)

    assert cli.main(
        ["--resume", session.session_id, "--no-tui", "-p", "hi"],
    ) == 0

    cfg = captured["cfg"]
    assert (cfg.model, cfg.base_url, cfg.api_key) == (
        "mini-chat", "https://mini.example/v1", "mini-key",
    )
    assert captured.get("restored") is True
