"""Standard-library-only desktop Ego Lite transport for macOS and Windows."""

from __future__ import annotations

import asyncio
import json
import os
import shutil
import signal
import sys
import threading
from collections.abc import Mapping
from contextlib import suppress
from pathlib import Path

ADMISSION = threading.Lock()
WINDOWS = sys.platform == "win32"
_ENV_KEYS = {
    "PATH", "PATHEXT", "USER", "USERNAME", "LOGNAME", "LANG", "LC_ALL",
    "TMPDIR", "TMP", "TEMP", "SYSTEMROOT", "WINDIR", "COMSPEC",
    "LOCALAPPDATA", "APPDATA", "USERPROFILE", "HOMEDRIVE", "HOMEPATH",
}


def ego_browser_executable(environ: Mapping[str, str] | None = None) -> str | None:
    env = os.environ if environ is None else environ
    if env.get("FRONTIER_AGENT_BROWSER_TRANSPORT") == "desktop_pipe":
        from frontier_agent.infra.desktop_browser_relay import active

        return "desktop-pipe:ego-browser" if active() is not None else None
    configured = env.get("FRONTIER_AGENT_EGO_BROWSER_BIN", "").strip()
    if configured:
        return shutil.which(os.path.expanduser(configured), path=env.get("PATH", ""))
    home = Path(env.get("FRONTIER_AGENT_EGO_BROWSER_HOME") or env.get("USERPROFILE")
                or env.get("HOME") or Path.home())
    candidates = ("ego-browser",) if WINDOWS else (
        str(home / ".local" / "bin" / "ego-browser"), "ego-browser",
    )
    for candidate in candidates:
        if found := shutil.which(candidate, path=env.get("PATH", "")):
            return found
    return None


def child_environment() -> dict[str, str]:
    # Keep desktop discovery variables, but never model keys or Python overrides.
    env = {key: value for key, value in os.environ.items() if key.upper() in _ENV_KEYS}
    env["HOME"] = os.environ.get("FRONTIER_AGENT_EGO_BROWSER_HOME") or str(Path.home())
    return env


def command(executable: str, action: str, env: dict[str, str]) -> list[str]:
    verb = "skill" if action == "skill" else "nodejs"
    if WINDOWS and Path(executable).suffix.lower() in {".cmd", ".bat"}:
        # Only the trusted installed launcher goes through cmd.exe. JavaScript
        # always travels on stdin; quotes, %, &, and Unicode never become code
        # in the command shell. Expansion of this variable is not recursive.
        if any(c in executable for c in '\r\n"'):
            raise OSError("Invalid browser launcher path")
        env["FA_EGO_CLI_PATH"] = f'"{os.path.abspath(executable)}"'
        system_root = next((v for k, v in env.items() if k.upper() == "SYSTEMROOT"), "")
        if not system_root:
            raise OSError("Windows SYSTEMROOT is missing")
        return [str(Path(system_root) / "System32" / "cmd.exe"),
                "/d", "/v:off", "/s", "/c", "%FA_EGO_CLI_PATH%", verb]
    return [executable, verb]


async def _stop(proc: asyncio.subprocess.Process) -> None:
    if WINDOWS:
        # A .cmd launcher can own a child CLI. Reap the tree, not just cmd.exe.
        root = os.environ.get("SYSTEMROOT", "")
        if root:
            with suppress(OSError):
                killer = await asyncio.create_subprocess_exec(
                    str(Path(root) / "System32" / "taskkill.exe"),
                    "/PID", str(proc.pid), "/T", "/F",
                    stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
                    env=child_environment(),
                )
                await killer.wait()
        if proc.returncode is None:
            with suppress(ProcessLookupError):
                proc.kill()
    else:
        with suppress(ProcessLookupError):
            os.killpg(proc.pid, signal.SIGKILL)
    await proc.wait()


async def invoke(executable: str, action: str, script: str, timeout_s: int) -> str:
    if executable == "desktop-pipe:ego-browser":
        from frontier_agent.infra.desktop_browser_relay import active

        relay = active()
        if relay is None:
            raise OSError("Desktop browser pipe is closed")
        return await relay.invoke(action, script, timeout_s)
    proc: asyncio.subprocess.Process | None = None
    async with asyncio.timeout(timeout_s):
        while not ADMISSION.acquire(blocking=False):
            await asyncio.sleep(0.1)
        try:
            env = child_environment()
            proc = await asyncio.create_subprocess_exec(
                *command(executable, action, env),
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE, env=env,
                start_new_session=not WINDOWS,
            )
            stdout, stderr = await proc.communicate(script.encode() if action == "run" else b"")
            output = stdout.decode("utf-8", errors="replace")
            diagnostics = stderr.decode("utf-8", errors="replace")
            if proc.returncode:
                return f"ego-browser failed (exit {proc.returncode}).\n{output}\n{diagnostics}"
            return output + (f"\n{diagnostics}" if diagnostics else "")
        finally:
            try:
                if proc is not None and proc.returncode is None:
                    await _stop(proc)
            finally:
                ADMISSION.release()


async def check_installation() -> dict[str, str | bool]:
    executable = ego_browser_executable()
    if not executable:
        return {"available": False, "message": "未找到 ego-browser。请安装 ego lite、完成首次设置并重启 FA，或指定命令路径。"}
    try:
        guide = await invoke(executable, "skill", "", 10)
    except (OSError, TimeoutError):
        return {"available": False, "message": "无法读取浏览器指南，请检查命令路径与 ego lite 安装。"}
    valid = "[ego-browser:skill] end of guide" in guide and not guide.startswith("ego-browser failed")
    return {"available": valid, "path": executable,
            "message": "ego-browser 已就绪，当前版本指南可读取。" if valid else "浏览器指南不完整，请检查 ego lite 版本。"}


if __name__ == "__main__":
    if sys.argv[1:] != ["--check"]:
        raise SystemExit("Usage: python -m frontier_agent.infra.ego_browser_runtime --check")
    # Windows GUI parents can capture stdout using a legacy code page. Keep the
    # wire JSON ASCII; JSON decoders restore the Chinese status text unchanged.
    print(json.dumps(asyncio.run(check_installation()), ensure_ascii=True))
