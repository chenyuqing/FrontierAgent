"""Local Ego Lite bridge. Host browser access is restricted to native FA runs."""

from __future__ import annotations

import os
from typing import Literal

from frontier_agent.core.tool import tool
from frontier_agent.infra.ego_browser_runtime import ADMISSION as _ADMISSION  # noqa: F401
from frontier_agent.infra.ego_browser_runtime import ego_browser_executable
from frontier_agent.infra.ego_browser_runtime import invoke as _invoke

_GUIDE_PAGE_CHARS = 10_000


def ego_browser_enabled() -> bool:
    """Only trusted local startup may expose the user's host browser."""
    return (
        os.environ.get("APODEX_IN_NATIVE") == "1"
        and os.environ.get("SANDBOX_BACKEND", "").strip().lower() == "native"
        and os.environ.get("APODEX_IN_CONTAINER") != "1"
        and os.environ.get("FRONTIER_AGENT_BROWSER", "ego").strip().lower() == "ego"
    )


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
