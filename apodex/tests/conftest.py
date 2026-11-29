"""Hermetic defaults for apodex tests.

Production sessions intentionally persist under the user's home directory.
Tests must never read or write that state, regardless of who runs them.
"""

from __future__ import annotations

import os

import pytest

#: Env names the profile tests own themselves.
_OWNED_PREFIX = "OPENAI_"
_OWNED_EXTRA = ("FRONTIER_AGENT_PROVIDERS_PATH",)


def _owned_by_tests(name: str) -> bool:
    return name.startswith(_OWNED_PREFIX) or name in _OWNED_EXTRA


@pytest.fixture
def isolated_openai_env(monkeypatch):
    """Own the ``OPENAI_*`` namespace for one test.

    The profile/provider loaders pull the checkout's ``.env`` into
    ``os.environ`` (``load_dotenv`` in ``_load_raw_yaml`` and the workflow
    profile loaders), so a developer's real numbered slots
    (``OPENAI_MODEL_2`` …) and ``OPENAI_MODELS`` leak into every profile a test
    builds. Tests that assert exact model lists opt in: the dotenv load is
    disabled and the namespace starts empty, with each test setting exactly the
    environment it asserts on.
    """
    monkeypatch.setattr("dotenv.load_dotenv", lambda *args, **kwargs: None)
    saved = {name: value for name, value in os.environ.items() if _owned_by_tests(name)}
    for name in saved:
        os.environ.pop(name, None)
    yield
    for name in [name for name in os.environ if _owned_by_tests(name)]:
        os.environ.pop(name, None)
    os.environ.update(saved)


@pytest.fixture(autouse=True)
def _isolated_user_dirs(tmp_path, monkeypatch):
    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(home / ".config"))
    monkeypatch.setenv("XDG_CACHE_HOME", str(home / ".cache"))
    monkeypatch.setenv("XDG_STATE_HOME", str(home / ".local" / "state"))
