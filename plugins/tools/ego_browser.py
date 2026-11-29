"""Local Ego Lite bridge. Host browser access is restricted to native FA runs."""

from __future__ import annotations

import asyncio
import os
import shutil
import signal
import threading
from collections.abc import Mapping
from contextlib import suppress
from pathlib import Path
from typing import Literal

from frontier_agent.core.tool import tool

_ADMISSION = threading.Lock()
_GUIDE_PAGE_CHARS = 10_000
_CHILD_ENV_KEYS = ("PATH", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "SYSTEMROOT", "TEMP")


def ego_browser_enabled() -> bool:
    """Only trusted local startup may expose the user's host browser."""
    return (
        os.environ.get("APODEX_IN_NATIVE") == "1"
        and os.environ.get("SANDBOX_BACKEND", "").strip().lower() == "native"
        and os.environ.get("APODEX_IN_CONTAINER") != "1"
        and os.environ.get("FRONTIER_AGENT_BROWSER", "ego").strip().lower() == "ego"
    )


def ego_browser_executable(environ: Mapping[str, str] | None = None) -> str | None:
    env = os.environ if environ is None else environ
    configured = env.get("FRONTIER_AGENT_EGO_BROWSER_BIN", "").strip()
    if configured:
        return shutil.which(configured, path=env.get("PATH", ""))
    home = Path(env.get("FRONTIER_AGENT_EGO_BROWSER_HOME") or env.get("HOME") or Path.home())
    candidates = (str(home / ".local" / "bin" / "ego-browser"), "ego-browser")
    for candidate in candidates:
        if found := shutil.which(candidate, path=env.get("PATH", "")):
            return found
    return None


def _child_environment() -> dict[str, str]:
    # The CLI connects to the installed browser. Never forward model/API secrets.
    env = {key: os.environ[key] for key in _CHILD_ENV_KEYS if key in os.environ}
    env["HOME"] = os.environ.get("FRONTIER_AGENT_EGO_BROWSER_HOME") or str(Path.home())
    return env


async def _invoke(executable: str, action: str, script: str, timeout_s: int) -> str:
    proc: asyncio.subprocess.Process | None = None
    async with asyncio.timeout(timeout_s):
        while not _ADMISSION.acquire(blocking=False):
            await asyncio.sleep(0.1)
        try:
            proc = await asyncio.create_subprocess_exec(
                executable, "skill" if action == "skill" else "nodejs",
                stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE,
                env=_child_environment(),
                start_new_session=True,
            )
            stdout, stderr = await proc.communicate(script.encode() if action == "run" else b"")
            output = stdout.decode("utf-8", errors="replace")
            diagnostics = stderr.decode("utf-8", errors="replace")
            if proc.returncode:
                return f"ego-browser failed (exit {proc.returncode}).\n{output}\n{diagnostics}"
            return output + (f"\n{diagnostics}" if diagnostics else "")
        finally:
            if proc is not None and proc.returncode is None:
                with suppress(ProcessLookupError):
                    os.killpg(proc.pid, signal.SIGKILL)
                await proc.wait()
            _ADMISSION.release()


@tool
async def ego_browser(
    action: Literal["skill", "run"],
    script: str = "",
    offset: int = 0,
    timeout_s: int = 60,
) -> str:
    """Preferred browser for web research in local native FA sessions.

    First call action='skill' and read every page of the installed usage guide,
    continuing at the returned offset until its end marker. Then action='run'
    executes script through ego-browser nodejs (no shell). Use only the guide's
    APIs; print observations with console.log. Reuse one TaskSpace per goal.
    Scripts can change browser/host state and use normal FA execution approval.
    Stop and hand off for login, CAPTCHA, or user control; never bypass a stop.

    Args:
        action: skill to read the current guide, or run to execute JavaScript.
        script: Complete Node.js browser script, only for run. Use absolute file paths.
        offset: Character offset of the next guide page, only for skill.
        timeout_s: Total time limit including queueing, from 1 to 120 seconds.
    """
    if not ego_browser_enabled():
        return "ego-browser unavailable: requires local native FA with FRONTIER_AGENT_BROWSER=ego."
    if action not in ("skill", "run"):
        return "Error: action must be skill or run."
    if not 1 <= timeout_s <= 120 or offset < 0:
        return "Error: timeout_s must be 1..120 and offset must be nonnegative."
    if (action == "run" and (not script.strip() or offset)) or (action == "skill" and script):
        return "Error: run requires script and offset=0; skill accepts no script."
    executable = ego_browser_executable()
    if not executable:
        return "ego-browser unavailable: install Ego Lite or set FRONTIER_AGENT_EGO_BROWSER_BIN."
    try:
        output = await _invoke(executable, action, script, timeout_s)
    except TimeoutError:
        return (
            "ego-browser timed out; the local CLI was stopped. Browser-side work may still "
            "have effects. Inspect the SAME TaskSpace before continuing; do not create "
            "another space or blindly repeat an action."
        )
    except OSError:
        return "ego-browser could not start. Check the local installation and executable setting."
    if action == "skill" and "[ego-browser:skill] end of guide" in output:
        page = output[offset:offset + _GUIDE_PAGE_CHARS]
        next_offset = offset + len(page)
        if next_offset < len(output):
            page += f"\n\n[Guide continues: call ego_browser(action='skill', offset={next_offset}).]"
        return page or "Guide offset is past the end; restart with offset=0."
    return output or "ego-browser completed without printed output. Use console.log to return observations."
