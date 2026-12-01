"""GUI-backed approval gate.

Approval is the one place the bridge is genuinely bidirectional: the agent loop
is suspended inside ``await approver.confirm(...)`` until a human answers, so the
control channel must carry a correlated reply back.

Two traps this class exists to avoid, both verified in ``apodex/observers.py``:

* ``Approver.confirm`` returns ``Decision(False)`` immediately when
  ``self.interactive`` is false. The CLI derives ``interactive`` from
  ``stdin.isatty() and not one_shot`` (``apodex/terminal.py``), which is false
  for a pipe — so a GUI run would auto-reject every gated tool. We force it true.
* ``Approver._ask`` falls back to ``input("")`` when there is no raw TTY, which
  would consume the control channel. Hence this class duck-types ``confirm``
  rather than subclassing ``Approver``: there is no inherited ``_ask`` to reach.
"""

from __future__ import annotations

import asyncio
import itertools
from typing import Any

from apodex.bridge.protocol import EventWriter
from apodex.observers import Decision


class JsonlApprover:
    """Emits ``approval_request`` and awaits a correlated ``approval_response``.

    Same ``confirm`` contract as ``Approver`` and ``TuiApprover``. Attribute
    parity matters too: ``TerminalObserver`` reads ``auto_for_me`` off the
    approver with ``getattr``, and the session reads/writes ``auto_approve``.
    """

    def __init__(
        self, writer: EventWriter, *, auto_approve: bool = False, auto_for_me: bool = False,
    ) -> None:
        self.w = writer
        self.auto_approve = auto_approve
        self.auto_for_me = auto_for_me
        # Always true: a GUI can always be asked. See the module docstring.
        self.interactive = True
        # ``SteerInbox | None``. The line-mode gate pauses this while it owns
        # stdin; we never do, but the session assigns it each run.
        self.inbox: Any = None
        self._ids = itertools.count(1)
        self._pending: dict[str, asyncio.Future[Decision]] = {}

    @property
    def pending_count(self) -> int:
        """Requests currently awaiting a response.

        Read when the permission mode changes: switching to ``auto`` does not
        retroactively answer a sheet the user already has open, and the GUI needs
        to know one is still up.
        """
        return len(self._pending)

    # ── inbound ──────────────────────────────────────────────────────────
    def resolve(self, request_id: str, decision: Decision) -> bool:
        """Complete a pending request. Returns False if the id is unknown.

        Called from the control loop. An unknown id means a stale or duplicated
        response — dropping it is correct, and the caller logs it.
        """
        future = self._pending.pop(request_id, None)
        if future is None or future.done():
            return False
        future.set_result(decision)
        return True

    def cancel_all(self, *, reason: str = "shutdown") -> None:
        """Fail-closed: reject everything still waiting.

        On shutdown or a dead GUI there is nobody left to ask, and a suspended
        approval would otherwise hang the loop until its own timeout.
        """
        for request_id, future in list(self._pending.items()):
            if not future.done():
                future.set_result(Decision(False, feedback=f"[{reason}]"))
            self._pending.pop(request_id, None)
            self.w.emit("approval_cancel", {"id": request_id})

    # ── the gate ─────────────────────────────────────────────────────────
    async def confirm(
        self, name: str, target: str, reason: str, *, dangerous: str = "",
        preview: str = "", preview_kind: str = "",
    ) -> Decision:
        """Ask the GUI to approve a tool call.

        ``dangerous`` non-empty means the UI must require a second, deliberate
        confirmation — the line-mode gate demands the typed word ``yes`` there,
        and a GUI where one click approves a destructive shell command would be
        strictly weaker than the terminal it replaces.
        """
        if self.auto_approve:
            return Decision(True)

        request_id = f"ap{next(self._ids)}"
        loop = asyncio.get_running_loop()
        future: asyncio.Future[Decision] = loop.create_future()
        self._pending[request_id] = future

        self.w.emit(
            "approval_request",
            {
                "id": request_id,
                "name": name,
                "target": target,
                "reason": reason,
                "dangerous": dangerous,
                "preview": preview,
                "preview_kind": preview_kind,
            },
        )
        try:
            return await future
        except asyncio.CancelledError:
            if self._pending.pop(request_id, None) is not None:
                self.w.emit("approval_cancel", {"id": request_id})
            raise


__all__ = ["JsonlApprover"]
