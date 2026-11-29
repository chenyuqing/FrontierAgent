"""Correlated browser calls over an already trusted desktop JSONL pipe.

The WSL engine has no Windows browser credentials or executable paths. Its
desktop parent executes a small, fixed browser command surface on its behalf.
No network listener or shell commands are exposed by this relay.
"""

from __future__ import annotations

import asyncio
import uuid
from collections.abc import Callable
from typing import Any

_active: DesktopBrowserRelay | None = None


class DesktopBrowserRelay:
    def __init__(self, emit: Callable[[str, dict[str, Any]], None]) -> None:
        self.emit = emit
        self.pending: dict[str, asyncio.Future[str]] = {}
        self.lock = asyncio.Lock()

    async def invoke(self, action: str, script: str, timeout_s: int) -> str:
        async with asyncio.timeout(timeout_s), self.lock:
            request_id = uuid.uuid4().hex
            future: asyncio.Future[str] = asyncio.get_running_loop().create_future()
            self.pending[request_id] = future
            self.emit("browser_request", {
                "id": request_id, "action": action, "script": script,
                "timeout_s": timeout_s,
            })
            try:
                return await future
            finally:
                # Also sent after success: idempotent, and guarantees that a
                # timeout/cancel cannot leave a Windows CLI child running.
                self.pending.pop(request_id, None)
                self.emit("browser_cancel", {"id": request_id})

    def resolve(self, command: dict[str, Any]) -> bool:
        future = self.pending.get(str(command.get("id", "")))
        output = command.get("output")
        if future is None or future.done() or not isinstance(output, str):
            return False
        future.set_result(output)
        return True

    def close(self) -> None:
        for future in self.pending.values():
            if not future.done():
                future.cancel()


def install(relay: DesktopBrowserRelay | None) -> None:
    global _active
    if _active is not None:
        _active.close()
    _active = relay


def active() -> DesktopBrowserRelay | None:
    return _active
