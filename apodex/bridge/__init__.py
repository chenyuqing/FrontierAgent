"""JSONL bridge for native front ends.

A third implementation of the output seam ``apodex`` already exposes twice: the
line-mode ``Renderer`` and the Textual ``TuiSink``. This one serialises the same
events as newline-delimited JSON on a private fd and reads commands back on
stdin, so a process that cannot import Python — a native macOS app, say — can
drive a session without reimplementing the agent loop.

Nothing here is terminal-specific and nothing here touches the engine. The two
hooks it relies on (``bridge_observers``, ``bridge_pause_check``) are declared on
``TaskRunnerMixin`` and default to inert.

Entry point: :func:`~apodex.bridge.runner.build_bridge`.
"""

from __future__ import annotations

from apodex.bridge.approver import JsonlApprover
from apodex.bridge.control import ControlChannel
from apodex.bridge.observer import BridgeDeltaObserver
from apodex.bridge.protocol import PROTOCOL_VERSION, EventWriter
from apodex.bridge.runner import BridgeRunner, StopController, build_bridge
from apodex.bridge.sink import JsonlSink

__all__ = [
    "PROTOCOL_VERSION",
    "BridgeDeltaObserver",
    "BridgeRunner",
    "ControlChannel",
    "EventWriter",
    "JsonlApprover",
    "JsonlSink",
    "StopController",
    "build_bridge",
]
