"""Portable, real subprocess checks; no installed browser or model credentials."""

from __future__ import annotations

import asyncio
import json
import os
import sys
from pathlib import Path

import pytest

from frontier_agent.infra import ego_browser_runtime as runtime


@pytest.fixture
def launcher(tmp_path, monkeypatch):
    folder = tmp_path / "browser tools & %literal%"
    folder.mkdir()
    script = folder / "probe.py"
    script.write_text(
        "import json,os,sys,time\n"
        "data=sys.stdin.buffer.read().decode('utf-8')\n"
        "if data.startswith('sleep:'):\n"
        "    open(data[6:], 'w').write(str(os.getpid()))\n"
        "    time.sleep(30)\n"
        "elif sys.argv[1] == 'skill':\n"
        "    print('[ego-browser:skill] end of guide fixture')\n"
        "else:\n"
        "    print(json.dumps({'args':sys.argv[1:], 'script':data, 'env':dict(os.environ)}))\n",
        encoding="utf-8",
    )
    if sys.platform == "win32":
        executable = folder / "ego-browser.cmd"
        executable.write_text(f'@echo off\r\n"{sys.executable}" "%~dp0probe.py" %*\r\n')
    else:
        executable = folder / "ego-browser"
        executable.write_text(f'#!{sys.executable}\n' + script.read_text())
        executable.chmod(0o700)
    monkeypatch.setenv("FRONTIER_AGENT_EGO_BROWSER_BIN", str(executable))
    monkeypatch.setenv("OPENAI_API_KEY", "must-never-reach-browser")
    monkeypatch.setenv("PYTHONPATH", "must-not-be-forwarded")
    return executable


def alive(pid: int) -> bool:
    if sys.platform == "win32":
        import ctypes
        from ctypes import wintypes
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
        kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        handle = kernel.OpenProcess(0x1000, False, pid)
        if not handle:
            return False
        try:
            code = wintypes.DWORD()
            return bool(kernel.GetExitCodeProcess(handle, ctypes.byref(code)) and code.value == 259)
        finally:
            kernel.CloseHandle(handle)
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


async def test_literal_stdin_environment_and_discovery(launcher):
    script = 'console.log("中文 `code` $(shell) & %PATH% !value!")\n'
    result = json.loads(await runtime.invoke(str(launcher), "run", script, 10))
    assert result["args"] == ["nodejs"]
    assert result["script"] == script
    assert "OPENAI_API_KEY" not in result["env"]
    assert "PYTHONPATH" not in result["env"]
    assert runtime.ego_browser_executable() == str(launcher)
    if sys.platform == "win32":
        assert result["env"]["LOCALAPPDATA"] == os.environ["LOCALAPPDATA"]
        assert result["env"]["USERPROFILE"] == os.environ["USERPROFILE"]


async def test_manual_installation_check(launcher):
    result = await runtime.check_installation()
    assert result["available"] is True
    assert result["path"] == str(launcher)


async def test_probe_entrypoint_works_with_legacy_stdout_encoding(launcher):
    env = dict(os.environ, PYTHONIOENCODING="ascii")
    process = await asyncio.create_subprocess_exec(
        sys.executable, "-m", "frontier_agent.infra.ego_browser_runtime", "--check",
        env=env, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
    )
    stdout, stderr = await process.communicate()
    assert process.returncode == 0, stderr.decode("utf-8", errors="replace")
    result = json.loads(stdout.decode("ascii"))
    assert result["available"] is True and "已就绪" in result["message"]


@pytest.mark.parametrize("cancel", [False, True])
async def test_timeout_and_cancel_reap_child(launcher, tmp_path, cancel):
    pidfile = tmp_path / "child.pid"
    task = asyncio.create_task(runtime.invoke(str(launcher), "run", f"sleep:{pidfile}", 2))
    async with asyncio.timeout(10):
        while not pidfile.exists() or not pidfile.read_text():
            await asyncio.sleep(0.01)
    pid = int(pidfile.read_text())
    if cancel:
        task.cancel()
    with pytest.raises(asyncio.CancelledError if cancel else TimeoutError):
        await task
    assert not alive(pid)
    assert not runtime.ADMISSION.locked()
    assert "end of guide" in await runtime.invoke(str(launcher), "skill", "", 10)


async def test_missing_override_does_not_use_another_install(monkeypatch):
    monkeypatch.setenv("FRONTIER_AGENT_EGO_BROWSER_BIN", str(Path.cwd() / "not-installed"))
    assert runtime.ego_browser_executable() is None
    assert (await runtime.check_installation())["available"] is False


def test_windows_transport_keeps_desktop_environment(monkeypatch):
    monkeypatch.setenv("LOCALAPPDATA", "desktop-local")
    monkeypatch.setenv("APPDATA", "desktop-roaming")
    monkeypatch.setenv("USERPROFILE", "desktop-profile")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "private")
    monkeypatch.setenv("CODEX_HOME", "private-auth")
    env = runtime.child_environment()
    assert env["LOCALAPPDATA"] == "desktop-local"
    assert env["APPDATA"] == "desktop-roaming"
    assert env["USERPROFILE"] == "desktop-profile"
    assert "ANTHROPIC_API_KEY" not in env and "CODEX_HOME" not in env
