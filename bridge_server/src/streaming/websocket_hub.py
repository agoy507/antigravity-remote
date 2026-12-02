import json
import time
import uuid
import asyncio
from typing import Dict, Any, List, Optional
from collections import deque
from starlette.websockets import WebSocket

class WebSocketHub:
    """Manages active mobile client WebSockets and broadcasts multiplexed channel events safely."""

    def __init__(self, max_history: int = 200, send_timeout: float = 3.0):
        self.max_history = max_history
        self.send_timeout = send_timeout
        self._active_connections: List[WebSocket] = []
        self._history: deque[Dict[str, Any]] = deque(maxlen=max_history)

    async def connect(self, websocket: WebSocket):
        await websocket.accept()
        self._active_connections.append(websocket)

    def disconnect(self, websocket: WebSocket):
        if websocket in self._active_connections:
            self._active_connections.remove(websocket)

    async def _safe_send(self, ws: WebSocket, message: str) -> Optional[WebSocket]:
        try:
            await asyncio.wait_for(ws.send_text(message), timeout=self.send_timeout)
            return None
        except Exception:
            return ws

    async def broadcast(
        self,
        channel: str,
        event: str,
        payload: Dict[str, Any]
    ):
        """Constructs a multiplexed frame, archives it in history, and broadcasts concurrently."""
        frame = {
            "channel": channel,
            "event": event,
            "payload": payload,
            "id": f"msg_{uuid.uuid4().hex[:12]}",
            "timestamp": int(time.time() * 1000)
        }
        self._history.append(frame)

        if not self._active_connections:
            return

        message_str = json.dumps(frame)
        connections_snapshot = list(self._active_connections)
        
        # Parallel dispatch to prevent slow client head-of-line blocking
        results = await asyncio.gather(
            *[self._safe_send(ws, message_str) for ws in connections_snapshot],
            return_exceptions=True
        )

        for res in results:
            if isinstance(res, WebSocket):
                self.disconnect(res)
                try:
                    await res.close(code=1001)
                except Exception:
                    pass

    def get_history(self, channel: Optional[str] = None) -> List[Dict[str, Any]]:
        if not channel:
            return list(self._history)
        return [f for f in self._history if f["channel"] == channel]
