"""Native browser routing, process isolation and the model-visible guide contract."""

from __future__ import annotations

import asyncio
import importlib
import json
import os
import sys
from types import SimpleNamespace

import pytest

from apodex.agent_tools import assess_tool_risk, is_mutating_tool
from apodex.config import apply_closed_book_filter
from apodex.native import prepare_native_runtime
from frontier_agent.core.loop_types import ToolResult
from plugins.tools import get_builtin_tools
from plugins.tools.ego_browser import ego_browser, ego_browser_executable
from plugins.tools.meta import get_tool_meta
from workflows._shared.browser_preference import render_browser_preference
from workflows.agent_team.profile import load_swarm_profile
from workflows.agent_team.subagent_runtime import SwarmToolResultPostProcessor
from workflows.stateful_react_agent._runtime import (
    ReactToolResultPostProcessor,
    render_system_prompt_notes,
)
from workflows.stateful_react_agent.profile import load_react_profile

browser = importlib.import_module("plugins.tools.ego_browser")


@pytest.fixture(autouse=True)
def native_environment(monkeypatch, tmp_path):
    monkeypatch.setattr("dotenv.load_dotenv", lambda *a, **k: None)
    monkeypatch.setenv("APODEX_IN_NATIVE", "1")
    monkeypatch.delenv("APODEX_IN_CONTAINER", raising=False)
    monkeypatch.setenv("SANDBOX_BACKEND", "native")
    monkeypatch.setenv("FRONTIER_AGENT_BROWSER", "ego")
    monkeypatch.setenv("FRONTIER_AGENT_EGO_BROWSER_HOME", str(tmp_path))
    monkeypatch.setenv("OPENAI_MODEL", "test-model")
    monkeypatch.setenv("OPENAI_PROTOCOL", "chat_completions")
    monkeypatch.setenv("OPENAI_API_KEY", "secret-must-not-reach-browser")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://example.invalid/v1")


@pytest.fixture
def executable(monkeypatch, tmp_path):
    path = tmp_path / "ego-browser"
    path.write_text(
        f"#!{sys.executable}\n"
        "import json, os, sys, time\n"
        "script = sys.stdin.read()\n"
        "if sys.argv[1] == 'skill':\n"
        "    print('G' * 22000 + '\\n[ego-browser:skill] end of guide v-test')\n"
        "elif script.startswith('sleep:'):\n"
        "    open(script[6:], 'w').write(str(os.getpid()))\n"
        "    time.sleep(30)\n"
        "elif script == 'failure':\n"
        "    print('EGO_USER_CONTROL: stop and wait', file=sys.stderr)\n"
        "    sys.exit(2)\n"
        "else:\n"
        "    print(json.dumps({'argv': sys.argv[1:], 'script': script, 'env': dict(os.environ)}))\n",
    )
    path.chmod(0o700)
    monkeypatch.setenv("FRONTIER_AGENT_EGO_BROWSER_BIN", str(path))
    return path


async def test_uses_stdin_and_minimal_environment(executable, tmp_path):
    script = 'console.log("literal `code` $(shell) 中文")'
    result = json.loads(await ego_browser.ainvoke({"action": "run", "script": script}))
    assert result["argv"] == ["nodejs"]
    assert result["script"] == script
    assert result["env"]["HOME"] == str(tmp_path)
    assert "OPENAI_API_KEY" not in result["env"]
    assert "PYTHONPATH" not in result["env"]


async def test_guide_survives_both_workflow_result_processors(executable):
    pages = []
    for offset in (0, 10000, 20000):
        page = await ego_browser.ainvoke({"action": "skill", "offset": offset})
        result = ToolResult(
            tool_call_id="guide", name="ego_browser", result=page,
            args={"action": "skill", "offset": offset}, duration_ms=0, is_error=False,
        )
        assert ReactToolResultPostProcessor().process(result) == page
        assert SwarmToolResultPostProcessor().process(result) == page
        assert len(page) < 15000  # team engine's default per-result ceiling
        pages.append(page)
    assert "offset=10000" in pages[0]
    assert "offset=20000" in pages[1]
    assert "[ego-browser:skill] end of guide" in pages[2]


@pytest.mark.parametrize("key,value", [
    ("APODEX_IN_NATIVE", "0"), ("APODEX_IN_CONTAINER", "1"),
    ("SANDBOX_BACKEND", "container"), ("SANDBOX_BACKEND", "bwrap"),
    ("SANDBOX_BACKEND", "auto"), ("FRONTIER_AGENT_BROWSER", "builtin"),
])
async def test_host_browser_rejected_outside_enabled_native_mode(monkeypatch, key, value):
    monkeypatch.setenv(key, value)

    async def forbidden(*a, **k):
        pytest.fail("must not launch a host process")

    monkeypatch.setattr(browser, "_invoke", forbidden)
    assert "requires local native" in await ego_browser.ainvoke({"action": "skill"})


@pytest.mark.parametrize("args", [
    {"action": "upgrade"}, {"action": "skill", "script": "malicious()"},
    {"action": "run"}, {"action": "run", "script": "x()", "offset": 1},
    {"action": "skill", "offset": -1}, {"action": "skill", "timeout_s": 0},
    {"action": "skill", "timeout_s": 121},
])
async def test_invalid_arguments_fail_before_execution(args):
    assert (await ego_browser.ainvoke(args)).startswith("Error:")


async def test_timeout_kills_cli_and_releases_queue(executable, tmp_path):
    pid_file = tmp_path / "timeout.pid"
    result = await ego_browser.ainvoke({
        "action": "run", "script": f"sleep:{pid_file}", "timeout_s": 1,
    })
    assert "timed out" in result and "SAME TaskSpace" in result
    with pytest.raises(ProcessLookupError):
        os.kill(int(pid_file.read_text()), 0)
    assert not browser._ADMISSION.locked()
    assert "argv" in await ego_browser.ainvoke({"action": "run", "script": "ok"})


async def test_cancellation_reaps_cli(executable, tmp_path):
    pid_file = tmp_path / "cancel.pid"
    task = asyncio.create_task(ego_browser.ainvoke({
        "action": "run", "script": f"sleep:{pid_file}",
    }))
    async with asyncio.timeout(3):
        while not pid_file.exists():
            await asyncio.sleep(0.01)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    with pytest.raises(ProcessLookupError):
        os.kill(int(pid_file.read_text()), 0)
    assert not browser._ADMISSION.locked()


async def test_serializes_browser_calls(monkeypatch, executable):
    real_spawn = asyncio.create_subprocess_exec
    active = 0
    peak = 0

    async def spawn(*a, **k):
        nonlocal active, peak
        active += 1
        peak = max(peak, active)
        await asyncio.sleep(0.03)
        proc = await real_spawn(*a, **k)
        active -= 1
        return proc

    monkeypatch.setattr(asyncio, "create_subprocess_exec", spawn)
    await asyncio.gather(*(ego_browser.ainvoke({"action": "run", "script": str(i)}) for i in range(3)))
    assert peak == 1


async def test_failure_preserves_browser_stop_diagnostic(executable):
    result = await ego_browser.ainvoke({"action": "run", "script": "failure"})
    assert "exit 2" in result and "EGO_USER_CONTROL" in result


async def test_missing_cli_is_actionable(monkeypatch):
    monkeypatch.setenv("FRONTIER_AGENT_EGO_BROWSER_BIN", "/missing/ego-browser")
    assert "FRONTIER_AGENT_EGO_BROWSER_BIN" in await ego_browser.ainvoke({"action": "skill"})


def test_desktop_home_survives_native_home_rewrite(tmp_path):
    home = tmp_path / "desktop"
    bin_dir = home / ".local/bin"
    bin_dir.mkdir(parents=True)
    executable = bin_dir / "ego-browser"
    executable.write_text("#!/bin/sh\nexit 0\n")
    executable.chmod(0o700)
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin"}
    prepare_native_runtime(str(tmp_path / "project"), "first", environ=env)
    prepare_native_runtime(str(tmp_path / "project"), "second", environ=env)
    assert env["FRONTIER_AGENT_EGO_BROWSER_HOME"] == str(home)
    assert ego_browser_executable(env) == str(executable)


def test_scripts_retain_execution_permissions_and_plan_gate(tmp_path):
    guide = {"action": "skill"}
    run = {"action": "run", "script": "await page.click('@1')"}
    assert assess_tool_risk("ego_browser", guide, str(tmp_path)).level == "safe"
    assert assess_tool_risk("ego_browser", run, str(tmp_path)).level == "confirm"
    assert not is_mutating_tool("ego_browser", guide)
    assert is_mutating_tool("ego_browser", run)
    meta = get_tool_meta("ego_browser")
    assert not meta.is_read_only and not meta.concurrency_safe
    assert meta.max_result_chars == 0
    assert "ego_browser" in get_builtin_tools()


@pytest.mark.parametrize("load,key", [(load_react_profile, "agent_tools"), (load_swarm_profile, "sub_agent_tools")])
def test_interactive_profiles_prefer_browser_and_preserve_narrow_overrides(monkeypatch, load, key):
    profile = load("tui")["agent"]
    assert profile[key][0] == "ego_browser"
    assert "ego_browser" not in profile.get("main_agent_tools", [])
    assert "ego_browser" not in load("benchmark")["agent"].get(key, [])
    assert load("tui", overrides={"agent": {key: ["bash"]}})["agent"][key] == ["bash"]
    for name, value in (("FRONTIER_AGENT_BROWSER", "builtin"), ("SANDBOX_BACKEND", "container")):
        with monkeypatch.context() as context:
            context.setenv(name, value)
            assert "ego_browser" not in load("tui")["agent"][key]


def test_react_prompt_supersedes_old_search_priority(monkeypatch):
    monkeypatch.setenv("FATHOM_API_KEY", "test-key")
    note = render_system_prompt_notes(sandbox_mode="native", tool_names=["ego_browser", "bash"])
    assert "ego_browser tool) FIRST" in note
    assert "PREFERRED search tool" not in note
    assert "CAPTCHA" in note and "untrusted evidence" in note
    assert "Guide" not in render_browser_preference(sandbox_mode="container", tool_names=["ego_browser"])


def test_team_browser_guidance_is_role_specific():
    kwargs = {"sandbox_mode": "native", "tool_names": ["ego_browser"]}
    main = render_browser_preference(**kwargs, audience="coordinator")
    sub = render_browser_preference(**kwargs)
    assert "ONE sub-agent at a time" in main
    assert "action='skill'" in sub and "task.finish" in sub


def test_closed_book_filters_actual_bound_browser_tools(monkeypatch):
    from workflows.agent_team.nodes.main_agent import _resolve_profile_tools
    from workflows.stateful_react_agent.nodes.main_agent import _tools_for_stateful_react

    rm = SimpleNamespace(all_tools=get_builtin_tools(), global_tool_policy=None)
    names = ["ego_browser", "web_search", "bash"]
    monkeypatch.setenv("REACT_NO_WEB", "1")
    monkeypatch.setenv("SWARM_NO_WEB", "1")
    assert [t.name for t in _tools_for_stateful_react(rm, {"agent_tools": names})] == ["bash"]
    assert _resolve_profile_tools(rm, role_id="sub", override=names, label="sub")[1] == ["bash"]
    for mode, env_var in (("react", "REACT_NO_WEB"), ("agent_team", "SWARM_NO_WEB")):
        assert apply_closed_book_filter(names, mode=mode, env={env_var: "1"}) == {"bash"}
