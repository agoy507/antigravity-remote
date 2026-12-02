import asyncio
import base64
import json
import logging
import time
from typing import Any, Dict, Optional
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse

import httpx
import websockets

logger = logging.getLogger("antigravity.relay_tunnel")

_STRIPPED_LOCAL_RESPONSE_HEADERS = {
    "connection",
    "keep-alive",
    "transfer-encoding",
    "content-length",
}


def build_tunnel_ws_url(relay_url: str, bridge_id: str = "default") -> str:
    """Normalizes an HTTP/WS relay base URL into a concrete /tunnel WebSocket URL with bridge_id."""
    raw = str(relay_url or "").strip().rstrip("/")
    if not raw:
        raise ValueError("Relay URL tidak boleh kosong")

    lower = raw.lower()
    if lower.startswith("https://"):
        raw = "wss://" + raw[8:]
    elif lower.startswith("http://"):
        raw = "ws://" + raw[7:]
    elif not (lower.startswith("wss://") or lower.startswith("ws://")):
        raw = "wss://" + raw

    parsed = urlparse(raw)
    clean_path = parsed.path.rstrip("/")
    if not clean_path.endswith("/tunnel"):
        clean_path = f"{clean_path}/tunnel"

    query_params = [(k, v) for k, v in parse_qsl(parsed.query, keep_blank_values=True) if k != "bridge_id"]
    query_params.append(("bridge_id", bridge_id or "default"))

    return urlunparse((
        parsed.scheme,
        parsed.netloc,
        clean_path,
        parsed.params,
        urlencode(query_params),
        "",
    ))


class RelayTunnelClient:
    """
    Maintains a persistent outbound WebSocket tunnel to the VPS Relay server
    and multiplexes forwarded HTTP requests & WebSocket sessions to the local FastAPI Bridge.
    """

    def __init__(
        self,
        local_http_base: str = "http://127.0.0.1:8765",
        local_ws_base: str = "ws://127.0.0.1:8765",
    ):
        self.local_http_base = local_http_base.rstrip("/")
        self.local_ws_base = local_ws_base.rstrip("/")
        self.enabled: bool = False
        self.relay_url: str = ""
        self.bridge_secret: str = ""
        self.bridge_id: str = "default"

        self.status: str = "disabled"
        self.last_error: Optional[str] = None
        self.connected_at: Optional[float] = None

        self._task: Optional[asyncio.Task] = None
        self._ws: Any = None
        self._send_lock = asyncio.Lock()
        self._ws_sessions: Dict[str, Dict[str, Any]] = {}
        self._http_client: Optional[httpx.AsyncClient] = None
        self._stopping: bool = False

    def get_status(self) -> Dict[str, Any]:
        """Returns public-safe status metadata (never exposes bridge_secret)."""
        return {
            "enabled": self.enabled,
            "relay_url": self.relay_url,
            "bridge_id": self.bridge_id,
            "has_secret": bool(self.bridge_secret),
            "status": self.status,
            "last_error": self.last_error,
            "connected_at": self.connected_at,
            "active_ws_sessions": len(self._ws_sessions),
        }

    def configure(
        self,
        enabled: bool,
        relay_url: str,
        bridge_secret: str,
        bridge_id: str = "default",
    ) -> None:
        """Applies new Relay configuration and starts/restarts or stops the background tunnel."""
        self.enabled = bool(enabled)
        self.relay_url = str(relay_url or "").strip().rstrip("/")
        self.bridge_secret = str(bridge_secret or "").strip()
        self.bridge_id = str(bridge_id or "default").strip() or "default"

        if not self.enabled or not self.relay_url or not self.bridge_secret:
            self._schedule_stop_sync()
            if self.enabled:
                self.status = "error"
                self.last_error = "Relay URL atau Bridge Secret belum dikonfigurasi"
            else:
                self.status = "disabled"
                self.last_error = None
            return

        self._restart_sync()

    def _schedule_stop_sync(self) -> None:
        self._stopping = True
        self.connected_at = None
        if self._task and not self._task.done():
            self._task.cancel()
        self._task = None
        if self._ws is not None:
            try:
                loop = asyncio.get_running_loop()
                loop.create_task(self._close_ws_safe(self._ws))
            except RuntimeError:
                pass
            self._ws = None
        self._close_all_local_ws_sync()

    def _restart_sync(self) -> None:
        if self._task and not self._task.done():
            self._task.cancel()
        self._task = None
        if self._ws is not None:
            try:
                loop = asyncio.get_running_loop()
                loop.create_task(self._close_ws_safe(self._ws))
            except RuntimeError:
                pass
            self._ws = None
        self._stopping = False
        self.last_error = None
        self.status = "connecting"
        try:
            asyncio.get_running_loop()
            self.start()
        except RuntimeError:
            pass

    def start(self) -> Optional[asyncio.Task]:
        """Starts the background reconnect/tunnel task if enabled and event loop is running."""
        if not self.enabled or not self.relay_url or not self.bridge_secret:
            return None
        if self._task and not self._task.done():
            return self._task
        self._stopping = False
        self.status = "connecting"
        self._task = asyncio.create_task(self._run_loop())
        return self._task

    async def stop(self) -> None:
        """Stops the tunnel client and closes all active local WS sessions."""
        self._stopping = True
        if self._task and not self._task.done():
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
        self._task = None
        await self._close_all_local_ws()
        if self._ws is not None:
            await self._close_ws_safe(self._ws)
            self._ws = None
        if self._http_client is not None:
            await self._http_client.aclose()
            self._http_client = None
        self.connected_at = None
        self.status = "disabled" if not self.enabled else "connecting"

    async def _close_ws_safe(self, ws: Any) -> None:
        try:
            await ws.close()
        except Exception:
            pass

    def _close_all_local_ws_sync(self) -> None:
        try:
            loop = asyncio.get_running_loop()
            loop.create_task(self._close_all_local_ws())
        except RuntimeError:
            self._ws_sessions.clear()

    async def _close_all_local_ws(self) -> None:
        sessions = list(self._ws_sessions.items())
        self._ws_sessions.clear()
        for _, sess in sessions:
            task = sess.get("task")
            ws = sess.get("ws")
            if task and not task.done():
                task.cancel()
            if ws is not None:
                await self._close_ws_safe(ws)

    async def _send_tunnel_json(self, ws: Any, payload: Dict[str, Any]) -> None:
        async with self._send_lock:
            await ws.send(json.dumps(payload))

    async def _ensure_http_client(self) -> httpx.AsyncClient:
        if self._http_client is None or self._http_client.is_closed:
            # Local proxy hanya bicara ke 127.0.0.1 — jangan baca proxy env VM
            # (salah satu variabel proxy di VM ini tidak bisa diparse httpx:
            # "Invalid port", membuat semua request terowongan gagal 502).
            self._http_client = httpx.AsyncClient(timeout=65.0, follow_redirects=False, trust_env=False)
        return self._http_client

    async def _run_loop(self) -> None:
        backoff = 1.0
        while not self._stopping and self.enabled:
            try:
                ws_url = build_tunnel_ws_url(self.relay_url, self.bridge_id)
                self.status = "connecting"
                logger.info("Connecting to Antigravity Relay: %s", ws_url)
                async with websockets.connect(
                    ws_url,
                    additional_headers={"X-Ag-Bridge-Secret": self.bridge_secret},
                    max_size=45 * 1024 * 1024,
                    ping_interval=20,
                    ping_timeout=20,
                ) as ws:
                    self._ws = ws
                    self.status = "connected"
                    self.last_error = None
                    self.connected_at = time.time()
                    backoff = 1.0
                    logger.info("Connected cleanly to Antigravity Relay (bridge_id=%s)", self.bridge_id)

                    async for raw in ws:
                        await self._dispatch_frame(ws, raw)
            except asyncio.CancelledError:
                raise
            except Exception as ex:
                self.status = "error"
                self.last_error = str(ex)
                self.connected_at = None
                logger.warning("Relay tunnel disconnected (%s). Reconnecting in %.0fs...", ex, backoff)
            finally:
                self._ws = None
                await self._close_all_local_ws()

            if self._stopping or not self.enabled:
                break
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2.0, 15.0)

    async def _dispatch_frame(self, ws: Any, raw: Any) -> None:
        try:
            text = raw.decode("utf-8") if isinstance(raw, (bytes, bytearray)) else str(raw)
            frame = json.loads(text)
        except Exception:
            logger.debug("Ignored malformed frame from relay")
            return

        if not isinstance(frame, dict):
            return

        ftype = str(frame.get("type", ""))
        if ftype == "ping":
            await self._send_tunnel_json(ws, {"type": "pong", "ts": frame.get("ts", time.time())})
        elif ftype == "http_request":
            asyncio.create_task(self._handle_http_request(ws, frame))
        elif ftype == "ws_open":
            session_id = str(frame.get("session_id", ""))
            if session_id:
                asyncio.create_task(
                    self._open_local_ws(
                        ws,
                        session_id,
                        str(frame.get("path", "/ws/events")),
                        str(frame.get("query", "")),
                    )
                )
        elif ftype == "ws_message":
            session_id = str(frame.get("session_id", ""))
            sess = self._ws_sessions.get(session_id)
            if sess and sess.get("ws") is not None:
                try:
                    await sess["ws"].send(str(frame.get("data", "")))
                except Exception as ex:
                    logger.debug("Failed forwarding WS message to local session %s: %s", session_id, ex)
        elif ftype == "ws_close":
            session_id = str(frame.get("session_id", ""))
            sess = self._ws_sessions.pop(session_id, None)
            if sess:
                task = sess.get("task")
                local_ws = sess.get("ws")
                if task and not task.done():
                    task.cancel()
                if local_ws is not None:
                    await self._close_ws_safe(local_ws)

    async def _handle_http_request(self, ws: Any, frame: Dict[str, Any]) -> None:
        req_id = str(frame.get("request_id", ""))
        if not req_id:
            return

        method = str(frame.get("method", "GET")).upper()
        path = str(frame.get("path", "/"))
        if not path.startswith("/"):
            path = f"/{path}"
        query = str(frame.get("query", ""))
        target_url = f"{self.local_http_base}{path}" + (f"?{query}" if query else "")

        raw_headers = frame.get("headers") if isinstance(frame.get("headers"), dict) else {}
        forward_headers: Dict[str, str] = {}
        for k, v in raw_headers.items():
            lk = str(k).lower()
            if lk in ("host", "content-length", "connection", "transfer-encoding"):
                continue
            forward_headers[lk] = str(v)
        # Guarantee tunneled requests never trigger localhost bypass in main.py
        forward_headers["x-forwarded-via"] = "antigravity-relay"

        body_b64 = frame.get("body_b64") or ""
        try:
            body_bytes = base64.b64decode(body_b64) if body_b64 else b""
        except Exception:
            body_bytes = b""

        try:
            client = await self._ensure_http_client()
            resp = await client.request(
                method=method,
                url=target_url,
                headers=forward_headers,
                content=body_bytes,
            )
            resp_headers = {
                str(k): str(v)
                for k, v in resp.headers.items()
                if str(k).lower() not in _STRIPPED_LOCAL_RESPONSE_HEADERS
            }
            await self._send_tunnel_json(ws, {
                "type": "http_response",
                "request_id": req_id,
                "status_code": resp.status_code,
                "headers": resp_headers,
                "body_b64": base64.b64encode(resp.content).decode("ascii"),
            })
        except Exception as ex:
            logger.warning("Local HTTP proxy error for %s %s: %s", method, path, ex)
            err_body = json.dumps({"detail": f"Local bridge error: {ex}"}).encode("utf-8")
            try:
                await self._send_tunnel_json(ws, {
                    "type": "http_response",
                    "request_id": req_id,
                    "status_code": 502,
                    "headers": {"content-type": "application/json"},
                    "body_b64": base64.b64encode(err_body).decode("ascii"),
                })
            except Exception:
                pass

    async def _open_local_ws(
        self,
        tunnel_ws: Any,
        session_id: str,
        path: str,
        query: str,
    ) -> None:
        clean_path = path if path.startswith("/") else f"/{path}"
        local_url = f"{self.local_ws_base}{clean_path}" + (f"?{query}" if query else "")
        close_code = 1000
        close_reason = "Closed"

        try:
            async with websockets.connect(
                local_url,
                additional_headers={"X-Forwarded-Via": "antigravity-relay"},
                ping_interval=20,
                ping_timeout=20,
            ) as local_ws:
                current_task = asyncio.current_task()
                self._ws_sessions[session_id] = {"ws": local_ws, "task": current_task}
                await self._send_tunnel_json(tunnel_ws, {
                    "type": "ws_opened",
                    "session_id": session_id,
                })

                async for msg in local_ws:
                    text = msg.decode("utf-8", errors="replace") if isinstance(msg, (bytes, bytearray)) else str(msg)
                    await self._send_tunnel_json(tunnel_ws, {
                        "type": "ws_message",
                        "session_id": session_id,
                        "data": text,
                    })
        except asyncio.CancelledError:
            return
        except Exception as ex:
            close_code = 1011
            close_reason = str(ex)[:100]
            logger.debug("Local WS session %s ended with error: %s", session_id, ex)
        finally:
            self._ws_sessions.pop(session_id, None)
            try:
                await self._send_tunnel_json(tunnel_ws, {
                    "type": "ws_close",
                    "session_id": session_id,
                    "code": close_code,
                    "reason": close_reason,
                })
            except Exception:
                pass
