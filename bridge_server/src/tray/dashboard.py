import html
from typing import Any, Dict, Optional


def _relay_badge_meta(status: str) -> tuple[str, str]:
    mapping = {
        "connected": ("🟢 Terhubung ke Relay", "background: rgba(34, 197, 94, 0.2); color: #4ade80;"),
        "connecting": ("🟡 Menghubungkan...", "background: rgba(234, 179, 8, 0.2); color: #facc15;"),
        "error": ("🔴 Gagal Terhubung", "background: rgba(239, 68, 68, 0.2); color: #f87171;"),
        "disabled": ("⚪ Nonaktif (Mode LAN Saja)", "background: rgba(148, 163, 184, 0.2); color: #94a3b8;"),
    }
    return mapping.get(status, mapping["disabled"])


def get_dashboard_html(
    active_pin: Optional[str],
    workspace_root: str,
    relay_status: Optional[Dict[str, Any]] = None,
) -> str:
    """Renders the HTML string for the local status, PIN management, and Cloud Relay web dashboard."""
    display_pin = html.escape(active_pin or "000000")
    safe_workspace = html.escape(workspace_root)

    relay = relay_status or {}
    relay_enabled = bool(relay.get("enabled", False))
    relay_url = html.escape(str(relay.get("relay_url") or "https://remote.agoy507.my.id/ag"))
    relay_bridge_id = html.escape(str(relay.get("bridge_id") or "default"))
    relay_has_secret = bool(relay.get("has_secret", False))
    relay_state = str(relay.get("status") or ("connecting" if relay_enabled else "disabled"))
    relay_error = html.escape(str(relay.get("last_error") or ""))
    badge_text, badge_style = _relay_badge_meta(relay_state)
    secret_placeholder = (
        "Sudah tersimpan (kosongkan jika tidak ganti)"
        if relay_has_secret
        else "Tempel AG_BRIDGE_SECRET dari VPS"
    )
    checked_attr = "checked" if relay_enabled else ""

    return f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <title>Antigravity Remote Bridge</title>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
        body {{ font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; background: #0f172a; color: #f8fafc; display: flex; justify-content: center; align-items: center; min-height: 100vh; margin: 0; padding: 20px; box-sizing: border-box; }}
        .card {{ background: #1e293b; border-radius: 16px; padding: 32px; max-width: 540px; width: 100%; border: 1px solid #334155; box-shadow: 0 10px 25px rgba(0,0,0,0.5); }}
        h1 {{ color: #38bdf8; font-size: 24px; margin-top: 0; margin-bottom: 8px; }}
        .badge {{ display: inline-block; padding: 4px 12px; border-radius: 9999px; background: rgba(56, 189, 248, 0.15); color: #38bdf8; font-weight: 600; font-size: 13px; margin-bottom: 16px; }}
        .badge-perm {{ display: inline-block; padding: 2px 10px; border-radius: 9999px; background: rgba(34, 197, 94, 0.2); color: #4ade80; font-weight: 600; font-size: 11px; margin-top: 6px; }}
        .badge-relay {{ display: inline-block; padding: 3px 10px; border-radius: 9999px; font-weight: 600; font-size: 11px; }}
        .pin-box {{ background: #0f172a; border: 2px dashed #0284c7; border-radius: 12px; padding: 20px; text-align: center; margin: 20px 0; }}
        .pin-num {{ font-size: 42px; font-weight: 800; letter-spacing: 6px; color: #38bdf8; font-family: monospace; }}
        .info {{ font-size: 14px; color: #94a3b8; line-height: 1.6; margin: 8px 0; }}
        code {{ background: #0f172a; padding: 2px 6px; border-radius: 4px; color: #38bdf8; font-size: 13px; word-break: break-all; }}
        .btn {{ background: #0284c7; color: white; border: none; border-radius: 8px; padding: 8px 16px; font-weight: 600; cursor: pointer; transition: background 0.2s; font-size: 13px; }}
        .btn:hover {{ background: #0369a1; }}
        .btn-secondary {{ background: #334155; color: #cbd5e1; }}
        .btn-secondary:hover {{ background: #475569; }}
        .btn-row {{ display: flex; gap: 8px; justify-content: center; margin-top: 12px; flex-wrap: wrap; }}
        .custom-pin-box {{ background: rgba(15, 23, 42, 0.6); border: 1px solid #334155; border-radius: 10px; padding: 14px; margin-top: 16px; }}
        .pin-input {{ width: 140px; padding: 8px; border-radius: 6px; border: 1px solid #475569; background: #0f172a; color: #38bdf8; font-size: 18px; font-weight: 700; text-align: center; letter-spacing: 4px; outline: none; }}
        .pin-input:focus, .text-input:focus {{ border-color: #38bdf8; }}
        .text-input {{ width: 100%; padding: 8px 10px; border-radius: 6px; border: 1px solid #475569; background: #0f172a; color: #f8fafc; font-size: 13px; outline: none; box-sizing: border-box; }}
        .field-label {{ display: block; font-size: 11px; color: #94a3b8; margin-top: 10px; margin-bottom: 4px; font-weight: 600; }}
        .msg {{ font-size: 12px; margin-top: 8px; display: none; }}
        .msg.success {{ color: #4ade80; display: block; }}
        .msg.error {{ color: #f87171; display: block; }}
    </style>
</head>
<body>
    <div class="card">
        <div class="badge">● Bridge Online</div>
        <h1>Antigravity Remote Bridge</h1>
        <p class="info">Bridge service aktif dan terhubung ke workspace Antigravity di PC Anda.</p>

        <div class="pin-box">
            <div style="font-size: 12px; color: #64748b; margin-bottom: 4px; font-weight: 600;">PAIRING PIN SAAT INI</div>
            <div class="pin-num" id="pinDisplay">{display_pin}</div>
            <div class="badge-perm">🔒 Semi-Permanen (Tersimpan)</div>
            <div class="btn-row">
                <button class="btn" onclick="copyPin()">📋 Salin PIN</button>
                <button class="btn btn-secondary" onclick="refreshPin()">🔄 Acak PIN Baru</button>
            </div>
            <div id="actionMsg" class="msg"></div>
        </div>

        <div class="custom-pin-box">
            <div style="font-size: 13px; font-weight: 600; color: #e2e8f0; margin-bottom: 6px;">✏️ Atur PIN Sendiri (6 Angka)</div>
            <div style="display: flex; gap: 8px; align-items: center; justify-content: center;">
                <input type="text" id="customPin" class="pin-input" maxlength="6" placeholder="123456" />
                <button class="btn" onclick="saveCustomPin()">Simpan PIN</button>
            </div>
            <div id="customMsg" class="msg"></div>
        </div>

        <div class="custom-pin-box">
            <div style="display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap;">
                <div style="font-size: 13px; font-weight: 600; color: #e2e8f0;">🌐 Cloud Relay (Tanpa Tailscale)</div>
                <span id="relayStatusBadge" class="badge-relay" style="{badge_style}">{badge_text}</span>
            </div>
            <div id="relayErrorText" style="font-size: 11px; color: #f87171; margin-top: 4px; display: {'block' if relay_error else 'none'};">{relay_error}</div>

            <label style="display: flex; align-items: center; gap: 8px; margin-top: 10px; font-size: 13px; color: #e2e8f0; cursor: pointer;">
                <input type="checkbox" id="relayEnabled" {checked_attr} />
                Aktifkan Relay Server (Akses 4G/Internet tanpa Tailscale)
            </label>

            <label class="field-label" for="relayUrl">URL Relay VPS</label>
            <input type="text" id="relayUrl" class="text-input" value="{relay_url}" placeholder="https://remote.agoy507.my.id/ag" />

            <label class="field-label" for="relaySecret">Bridge Secret (AG_BRIDGE_SECRET)</label>
            <input type="password" id="relaySecret" class="text-input" value="" placeholder="{secret_placeholder}" />

            <label class="field-label" for="relayBridgeId">Bridge ID</label>
            <input type="text" id="relayBridgeId" class="text-input" value="{relay_bridge_id}" placeholder="default" />

            <div style="margin-top: 12px; display: flex; justify-content: flex-end;">
                <button class="btn" onclick="saveRelayConfig()">Simpan &amp; Hubungkan Relay</button>
            </div>
            <div id="relayMsg" class="msg"></div>
        </div>

        <p class="info" style="margin-top: 20px;"><strong>Workspace:</strong> <code>{safe_workspace}</code></p>
        <p class="info">💡 <strong>PIN Semi-Permanen:</strong> PIN tidak akan berubah saat bridge ditutup/restart. Perangkat HP yang sudah terhubung akan otomatis tersambung kembali.</p>
    </div>

    <script>
        function showMsg(id, text, isSuccess) {{
            const el = document.getElementById(id);
            el.innerText = text;
            el.className = 'msg ' + (isSuccess ? 'success' : 'error');
            setTimeout(() => {{ el.className = 'msg'; }}, 4000);
        }}

        function copyPin() {{
            const pin = document.getElementById('pinDisplay').innerText.trim();
            navigator.clipboard.writeText(pin).then(() => {{
                showMsg('actionMsg', '✅ PIN ' + pin + ' berhasil disalin ke clipboard!', true);
            }}).catch(() => {{
                showMsg('actionMsg', 'Gagal menyalin PIN ke clipboard.', false);
            }});
        }}

        function refreshPin() {{
            if (!confirm('Apakah Anda yakin ingin mengacak PIN baru? Perangkat HP yang belum terhubung harus memasukkan PIN baru ini.')) return;
            fetch('/api/v1/auth/pin/refresh', {{ method: 'POST' }})
                .then(r => r.json())
                .then(data => {{
                    if (data.success) {{
                        document.getElementById('pinDisplay').innerText = data.pin;
                        showMsg('actionMsg', '✅ PIN baru berhasil dibuat: ' + data.pin, true);
                    }} else {{
                        showMsg('actionMsg', 'Gagal membuat PIN baru: ' + (data.detail || 'Error'), false);
                    }}
                }})
                .catch(err => showMsg('actionMsg', 'Error: ' + err, false));
        }}

        function saveCustomPin() {{
            const pin = document.getElementById('customPin').value.trim();
            if (!/^\\d{{6}}$/.test(pin)) {{
                showMsg('customMsg', 'PIN harus berupa tepat 6 digit angka (misal: 123456)', false);
                return;
            }}
            fetch('/api/v1/auth/pin/set', {{
                method: 'POST',
                headers: {{ 'Content-Type': 'application/json' }},
                body: JSON.stringify({{ pin: pin }})
            }})
            .then(r => r.json())
            .then(data => {{
                if (data.success) {{
                    document.getElementById('pinDisplay').innerText = data.pin;
                    document.getElementById('customPin').value = '';
                    showMsg('customMsg', '✅ PIN berhasil diubah menjadi ' + data.pin + ' dan tersimpan!', true);
                }} else {{
                    showMsg('customMsg', data.detail || 'Gagal menyimpan PIN', false);
                }}
            }})
            .catch(err => showMsg('customMsg', 'Error: ' + err, false));
        }}

        function applyRelayStatusUi(data) {{
            if (!data) return;
            const badge = document.getElementById('relayStatusBadge');
            const errEl = document.getElementById('relayErrorText');
            const status = data.status || 'disabled';
            if (status === 'connected') {{
                badge.innerText = '🟢 Terhubung ke Relay';
                badge.style.background = 'rgba(34, 197, 94, 0.2)';
                badge.style.color = '#4ade80';
            }} else if (status === 'connecting') {{
                badge.innerText = '🟡 Menghubungkan...';
                badge.style.background = 'rgba(234, 179, 8, 0.2)';
                badge.style.color = '#facc15';
            }} else if (status === 'error') {{
                badge.innerText = '🔴 Gagal Terhubung';
                badge.style.background = 'rgba(239, 68, 68, 0.2)';
                badge.style.color = '#f87171';
            }} else {{
                badge.innerText = '⚪ Nonaktif (Mode LAN Saja)';
                badge.style.background = 'rgba(148, 163, 184, 0.2)';
                badge.style.color = '#94a3b8';
            }}
            if (data.last_error) {{
                errEl.innerText = data.last_error;
                errEl.style.display = 'block';
            }} else {{
                errEl.innerText = '';
                errEl.style.display = 'none';
            }}
            if (data.has_secret) {{
                document.getElementById('relaySecret').placeholder = 'Sudah tersimpan (kosongkan jika tidak ganti)';
            }}
        }}

        function saveRelayConfig() {{
            const payload = {{
                enabled: document.getElementById('relayEnabled').checked,
                relay_url: document.getElementById('relayUrl').value.trim(),
                bridge_secret: document.getElementById('relaySecret').value.trim(),
                bridge_id: document.getElementById('relayBridgeId').value.trim() || 'default'
            }};
            fetch('/api/v1/relay/config', {{
                method: 'POST',
                headers: {{ 'Content-Type': 'application/json' }},
                body: JSON.stringify(payload)
            }})
            .then(r => r.json())
            .then(res => {{
                if (res.success) {{
                    document.getElementById('relaySecret').value = '';
                    applyRelayStatusUi(res.data);
                    showMsg('relayMsg', '✅ Konfigurasi Relay disimpan!', true);
                }} else {{
                    showMsg('relayMsg', res.detail || 'Gagal menyimpan konfigurasi Relay', false);
                }}
            }})
            .catch(err => showMsg('relayMsg', 'Error: ' + err, false));
        }}

        setInterval(() => {{
            fetch('/api/v1/relay/config')
                .then(r => r.json())
                .then(res => {{ if (res && res.success) applyRelayStatusUi(res.data); }})
                .catch(() => {{}});
        }}, 4000);
    </script>
</body>
</html>"""
