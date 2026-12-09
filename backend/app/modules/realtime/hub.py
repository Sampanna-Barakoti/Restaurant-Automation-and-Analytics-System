"""In-process WebSocket fan-out. Correct for a single server process (see docs/PLAN.md section 9).
ponytail: one process only; add PostgreSQL LISTEN/NOTIFY if the API ever runs on several workers."""

import asyncio
from typing import Any


class Hub:
    def __init__(self) -> None:
        self._subs: dict[asyncio.Queue, set[str]] = {}
        self._loop: asyncio.AbstractEventLoop | None = None

    def subscribe(self, channels: set[str]) -> asyncio.Queue:
        self._loop = asyncio.get_running_loop()
        q: asyncio.Queue = asyncio.Queue(maxsize=200)
        self._subs[q] = channels
        return q

    def unsubscribe(self, q: asyncio.Queue) -> None:
        self._subs.pop(q, None)

    def publish(self, channels: set[str], event: dict[str, Any]) -> None:
        """Safe to call from sync endpoints (worker threads). Never blocks the request."""
        if not self._subs or self._loop is None:
            return
        try:
            self._loop.call_soon_threadsafe(self._deliver, channels, event)
        except RuntimeError:  # loop already closed (server shutting down)
            pass

    def _deliver(self, channels: set[str], event: dict[str, Any]) -> None:
        for q, subs in list(self._subs.items()):
            if subs & channels:
                try:
                    q.put_nowait(event)
                except asyncio.QueueFull:
                    pass  # stalled client; it re-syncs over REST when it reconnects


hub = Hub()


def staff_channel() -> str:
    return "staff"


def session_channel(session_id: int) -> str:
    return f"session:{session_id}"
