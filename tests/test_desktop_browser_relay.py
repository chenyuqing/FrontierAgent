"""Real asynchronous request/response, cancellation and late-reply behavior."""
import asyncio

import pytest

from frontier_agent.infra.desktop_browser_relay import DesktopBrowserRelay, install
from frontier_agent.infra.ego_browser_runtime import ego_browser_executable, invoke


@pytest.mark.asyncio
async def test_correlated_script_and_host_result(monkeypatch):
    events = []
    relay = DesktopBrowserRelay(lambda kind, body: events.append((kind, body)))
    install(relay)
    monkeypatch.setenv("FRONTIER_AGENT_BROWSER_TRANSPORT", "desktop_pipe")
    try:
        executable = ego_browser_executable()
        task = asyncio.create_task(invoke(executable, "run", "console.log('中文 & %')", 10))
        await asyncio.sleep(0)
        request = events[0][1]
        assert request["script"] == "console.log('中文 & %')"
        assert not relay.resolve({"id": "stale", "output": "wrong"})
        assert not relay.resolve({"id": request["id"], "output": None})
        assert relay.resolve({"id": request["id"], "output": "实际页面"})
        assert await task == "实际页面"
        assert events[-1] == ("browser_cancel", {"id": request["id"]})
        assert not relay.resolve({"id": request["id"], "output": "late"})
    finally:
        install(None)
    assert ego_browser_executable() is None


@pytest.mark.asyncio
async def test_cancel_and_timeout_signal_host_and_release_queue():
    events = []
    relay = DesktopBrowserRelay(lambda kind, body: events.append((kind, body)))
    task = asyncio.create_task(relay.invoke("run", "first", 10))
    await asyncio.sleep(0)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    assert events[-1][0] == "browser_cancel"
    assert not relay.pending
    with pytest.raises(TimeoutError):
        await relay.invoke("skill", "", 0.01)
    assert events[-1][0] == "browser_cancel"
    assert not relay.pending


@pytest.mark.asyncio
async def test_shutdown_unblocks_inflight_browser():
    relay = DesktopBrowserRelay(lambda *_: None)
    task = asyncio.create_task(relay.invoke("skill", "", 10))
    await asyncio.sleep(0)
    relay.close()
    with pytest.raises(asyncio.CancelledError):
        await task
