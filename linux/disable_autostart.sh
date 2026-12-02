#!/usr/bin/env bash
set -euo pipefail

SERVICE_FILE="${HOME}/.config/systemd/user/antigravity-bridge.service"

if command -v systemctl >/dev/null 2>&1; then
    systemctl --user disable --now antigravity-bridge.service >/dev/null 2>&1 || true
    systemctl --user daemon-reload >/dev/null 2>&1 || true
fi

if [[ -f "${SERVICE_FILE}" ]]; then
    rm -f "${SERVICE_FILE}"
fi

echo "[OK] Autostart antigravity-bridge telah dimatikan dan dihapus."
