"""WS /ws?token=<access token>. Staff receive every order event; a customer's visit token receives
only that visit's orders. Messages: {"type": "order.created" | "order.updated", "order": {...}}."""

import asyncio
import time

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from fastapi.concurrency import run_in_threadpool

from app.core.db import get_db
from app.core.deps import get_customer_session, load_user_from_token
from app.core.security import decode_token
from app.modules.realtime.hub import hub, session_channel, staff_channel
from app.modules.users.models import RoleName

router = APIRouter(tags=["realtime"])

POLICY_VIOLATION = 1008  # standard close code: bad / expired token


def _authorize(ws: WebSocket, token: str) -> tuple[set[str], float]:
    """Returns (channels, token expiry). Uses get_db through dependency overrides so tests share their session;
    the session is closed right after, so an open socket never holds a DB connection."""
    gen = ws.app.dependency_overrides.get(get_db, get_db)()
    db = next(gen)
    try:
        payload = decode_token(token)
        if payload.get("role") == RoleName.CUSTOMER:
            channels = {session_channel(get_customer_session(db, token).id)}
        else:
            load_user_from_token(db, token, "access")
            channels = {staff_channel()}
        return channels, float(payload["exp"])
    finally:
        gen.close()


@router.websocket("/ws")
async def live_updates(websocket: WebSocket, token: str):
    try:
        channels, expires_at = await run_in_threadpool(_authorize, websocket, token)
    except Exception:  # bad, expired or revoked token
        await websocket.close(code=POLICY_VIOLATION)
        return

    await websocket.accept()
    queue = hub.subscribe(channels)

    async def send() -> None:
        while True:
            # Close when the token expires: the client reconnects with a fresh one,
            # so a deactivated user stops receiving events within one token lifetime.
            event = await asyncio.wait_for(queue.get(), timeout=max(expires_at - time.time(), 0.1))
            await websocket.send_json(event)

    async def receive() -> None:
        while True:
            await websocket.receive_text()  # pings from the client; detects disconnects

    tasks = [asyncio.create_task(send()), asyncio.create_task(receive())]
    try:
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    finally:
        for t in tasks:
            t.cancel()
        hub.unsubscribe(queue)
        try:
            await websocket.close(code=POLICY_VIOLATION if time.time() >= expires_at else 1000)
        except (RuntimeError, WebSocketDisconnect):
            pass
