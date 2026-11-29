"""JSONL event framing for the native GUI bridge.

The GUI speaks two unidirectional streams: newline-delimited JSON events out,
newline-delimited JSON commands in. This module owns the *out* half.

The load-bearing detail is :meth:`EventWriter.capture_stdout`. ``Renderer._w``
writes ``sys.stdout`` directly (``apodex/render.py``), rich's ``Console``
defaults to stdout, and ``cli.py`` prints on several paths. Swapping the sink
does not silence any of them, so a single stray print would corrupt the stream
and desynchronise the decoder. Instead of auditing every writer forever, the
bridge duplicates the real stdout to a private fd and points fd 1 at stderr:
events go to the private fd, and every legacy writer lands harmlessly on
stderr where it stays human-readable.
"""

from __future__ import annotations

import contextlib
import json
import os
import sys
import threading
import time
from typing import Any

#: Protocol version, bumped on any breaking change to the event envelope.
PROTOCOL_VERSION = 1


class EventWriter:
    """Serialises events to a private fd as one JSON object per line.

    Thread-safe: the agent loop, the control reader, and the approval gate can
    all emit. ``seq`` is monotonic so the GUI can order and de-duplicate
    without relying on arrival time.
    """

    def __init__(self) -> None:
        self._fd: int = -1
        self._seq: int = 0
        self._lock = threading.Lock()
        self._closed = False

    # ── lifecycle ────────────────────────────────────────────────────────
    def capture_stdout(self) -> None:
        """Move the real stdout aside and redirect fd 1 to stderr.

        Idempotent. After this call the process cannot write to the event
        stream except through this object, which is the entire point.
        """
        if self._fd != -1:
            return
        sys.stdout.flush()
        self._fd = os.dup(1)
        os.dup2(2, 1)

    def close(self) -> None:
        """Flush and release the private fd. Safe to call twice."""
        with self._lock:
            if self._closed or self._fd == -1:
                self._closed = True
                return
            self._closed = True
            with contextlib.suppress(OSError):
                os.close(self._fd)
            self._fd = -1

    # ── emit ─────────────────────────────────────────────────────────────
    def emit(self, event_type: str, payload: dict[str, Any] | None = None) -> None:
        """Write one event. Never raises — a dead pipe must not kill the agent.

        A GUI that quits mid-run closes the pipe; the child then sees EPIPE on
        the next emit. Swallowing it here keeps the run landing cleanly through
        its own shutdown path rather than dying inside an observer callback.
        """
        with self._lock:
            if self._closed or self._fd == -1:
                return
            self._seq += 1
            record: dict[str, Any] = {
                "v": PROTOCOL_VERSION,
                "t": event_type,
                "seq": self._seq,
                "ts": int(time.time() * 1000),
            }
            if payload:
                record.update(payload)
            try:
                line = json.dumps(record, ensure_ascii=False, default=str) + "\n"
            except (TypeError, ValueError):
                # A payload we cannot serialise is a bug, but dropping the run
                # over it is worse than dropping the field.
                line = json.dumps(
                    {
                        "v": PROTOCOL_VERSION,
                        "t": event_type,
                        "seq": self._seq,
                        "ts": int(time.time() * 1000),
                        "_unserialisable": True,
                    }
                ) + "\n"
            try:
                os.write(self._fd, line.encode("utf-8"))
            except OSError:
                self._closed = True


__all__ = ["PROTOCOL_VERSION", "EventWriter"]
