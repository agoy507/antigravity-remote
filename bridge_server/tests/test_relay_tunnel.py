import asyncio
import base64
import json
from unittest.mock import AsyncMock, MagicMock, patch
import pytest

from antigravity_remote.bridge_server.src.auth.bridge_config import BridgeConfigManager
from antigravity_remote.bridge_server.src.streaming.relay_tunnel_client import (
    RelayTunnelClient,
    build_tunnel_ws_url,
)


def test_build_tunnel_ws_url_variants():
    assert (
        build_tunnel_ws_url("https://remote.agoy507.my.id/ag", "default")
        == "wss://remote.agoy507.my.id/ag/tunnel?bridge_id=default"
    )
    assert (
        build_tunnel_ws_url("https://remote.agoy507.my.id/ag/", "pc-2")
        == "wss://remote.agoy507.my.id/ag/tunnel?bridge_id=pc-2"
    )
    assert (
        build_tunnel_ws_url("http://127.0.0.1:8080/ag", "lab")
        == "ws://127.0.0.1:8080/ag/tunnel?bridge_id=lab"
    )
    assert (
        build_tunnel_ws_url("wss://remote.agoy507.my.id/ag/tunnel", "main")
        == "wss://remote.agoy507.my.id/ag/tunnel?bridge_id=main"
    )


def test_bridge_config_relay_persistence_and_validation(tmp_path):
    cfg_path = tmp_path / "bridge_config.json"
    mgr = BridgeConfigManager(config_path=str(cfg_path))

    initial = mgr.get_relay_config()
    assert initial["enabled"] is False
    assert initial["relay_url"] == "https://remote.agoy507.my.id/ag"
    assert initial["bridge_secret"] == ""
    assert initial["bridge_id"] == "default"

    with pytest.raises(ValueError):
        mgr.set_relay_config(enabled=True, relay_url="ftp://invalid.url", bridge_secret="sec")

    with pytest.raises(ValueError):
        mgr.set_relay_config(enabled=True, relay_url="https://remote.agoy507.my.id/ag", bridge_secret="")

    with pytest.raises(ValueError):
        mgr.set_relay_config(
            enabled=True,
            relay_url="https://remote.agoy507.my.id/ag",
            bridge_secret="sec-123",
            bridge_id="../bad",
        )

    saved = mgr.set_relay_config(
        enabled=True,
        relay_url="https://remote.agoy507.my.id/ag/",
        bridge_secret="secret-xyz-123",
        bridge_id="pc_home",
    )
    assert saved["enabled"] is True
    assert saved["relay_url"] == "https://remote.agoy507.my.id/ag"
    assert saved["bridge_secret"] == "secret-xyz-123"
    assert saved["bridge_id"] == "pc_home"

    # Passing blank secret preserves existing secret
    updated = mgr.set_relay_config(
        enabled=False,
        relay_url="https://remote.agoy507.my.id/ag",
        bridge_secret="",
        bridge_id="pc_home",
    )
    assert updated["enabled"] is False
    assert updated["bridge_secret"] == "secret-xyz-123"

    # Reload from disk
    reloaded = BridgeConfigManager(config_path=str(cfg_path)).get_relay_config()
    assert reloaded["bridge_secret"] == "secret-xyz-123"
    assert reloaded["bridge_id"] == "pc_home"


@pytest.mark.asyncio
async def test_relay_tunnel_client_handles_http_json_binary_and_ping():
    client = RelayTunnelClient(local_http_base="http://127.0.0.1:8765")
    client.configure(
        enabled=False,
        relay_url="https://remote.agoy507.my.id/ag",
        bridge_secret="secret-abc",
    )
    status = client.get_status()
    assert status["has_secret"] is True
    assert "bridge_secret" not in status

    mock_ws = MagicMock()
    mock_ws.send = AsyncMock()

    # 1. Ping -> Pong
    await client._dispatch_frame(mock_ws, json.dumps({"type": "ping", "ts": 12345}))
    mock_ws.send.assert_awaited_once()
    pong_frame = json.loads(mock_ws.send.call_args[0][0])
    assert pong_frame["type"] == "pong"
    assert pong_frame["ts"] == 12345
    mock_ws.send.reset_mock()

    # 2. HTTP JSON + binary response forwarding injects x-forwarded-via
    binary_req = b"\x89PNG\r\n\x1a\n\x00\x01"
    mock_http_resp = MagicMock()
    mock_http_resp.status_code = 201
    mock_http_resp.headers = {"content-type": "application/octet-stream", "connection": "close"}
    mock_http_resp.content = b"\xaa\xbb\xcc\xdd"

    mock_http_client = MagicMock()
    mock_http_client.is_closed = False
    mock_http_client.request = AsyncMock(return_value=mock_http_resp)

    with patch.object(client, "_ensure_http_client", AsyncMock(return_value=mock_http_client)):
        await client._handle_http_request(
            mock_ws,
            {
                "type": "http_request",
                "request_id": "req-1",
                "method": "POST",
                "path": "/api/v1/upload",
                "query": "x=1",
                "headers": {"authorization": "Bearer tok", "host": "evil.com"},
                "body_b64": base64.b64encode(binary_req).decode("ascii"),
            },
        )

    mock_http_client.request.assert_awaited_once()
    req_kwargs = mock_http_client.request.call_args.kwargs
    assert req_kwargs["method"] == "POST"
    assert req_kwargs["url"] == "http://127.0.0.1:8765/api/v1/upload?x=1"
    assert req_kwargs["headers"]["x-forwarded-via"] == "antigravity-relay"
    assert "host" not in req_kwargs["headers"]
    assert req_kwargs["content"] == binary_req

    mock_ws.send.assert_awaited_once()
    resp_frame = json.loads(mock_ws.send.call_args[0][0])
    assert resp_frame["type"] == "http_response"
    assert resp_frame["request_id"] == "req-1"
    assert resp_frame["status_code"] == 201
    assert "connection" not in resp_frame["headers"]
    assert base64.b64decode(resp_frame["body_b64"]) == b"\xaa\xbb\xcc\xdd"
