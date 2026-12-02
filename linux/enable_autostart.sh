#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE_DIR="${1:-$PWD}"
SERVICE_DIR="${HOME}/.config/systemd/user"
SERVICE_FILE="${SERVICE_DIR}/antigravity-bridge.service"

if ! command -v systemctl >/dev/null 2>&1; then
    echo "[ERROR] systemctl tidak ditemukan (distro ini mungkin tidak memakai systemd)."
    exit 1
fi

mkdir -p "${SERVICE_DIR}"

cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Antigravity Mobile Remote Bridge Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${WORKSPACE_DIR}
Environment=ANTIGRAVITY_WORKSPACE=${WORKSPACE_DIR}
ExecStart=/usr/bin/env bash "${SCRIPT_DIR}/run_bridge.sh" --workspace "${WORKSPACE_DIR}" --no-tray
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now antigravity-bridge.service

echo "[OK] Service antigravity-bridge aktif!"
echo "     Cek status : systemctl --user status antigravity-bridge.service"
echo "     Lihat log  : journalctl --user -u antigravity-bridge.service -f"
echo "     Tip server headless (tetap jalan walau logout SSH):"
echo "       sudo loginctl enable-linger \"\$USER\""
