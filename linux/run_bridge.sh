#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCH="$(uname -m)"

echo "============================================================"
echo "  ANTIGRAVITY MOBILE REMOTE - LINUX BRIDGE LAUNCHER"
echo "============================================================"
echo "[*] Arsitektur: ${ARCH}"

BIN_PATH="${SCRIPT_DIR}/antigravity_bridge"
if [[ -x "${BIN_PATH}" ]]; then
    if [[ "${ARCH}" == "x86_64" || "${ARCH}" == "amd64" ]]; then
        echo "[*] Menjalankan Standalone Binary: ${BIN_PATH}"
        exec "${BIN_PATH}" "$@"
    fi
fi

# Fallback mode sumber Python (mis. ARM64 / distro dengan glibc lebih lama)
SRC_ROOT=""
if [[ -f "${SCRIPT_DIR}/antigravity_remote/run_bridge.py" ]]; then
    SRC_ROOT="${SCRIPT_DIR}/antigravity_remote"
elif [[ -f "${SCRIPT_DIR}/run_bridge.py" ]]; then
    SRC_ROOT="${SCRIPT_DIR}"
elif [[ -f "${SCRIPT_DIR}/../run_bridge.py" ]]; then
    SRC_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

if [[ -z "${SRC_ROOT}" ]]; then
    echo "[ERROR] Binary tidak kompatibel dan source run_bridge.py tidak ditemukan."
    exit 1
fi

VENV_DIR="${SCRIPT_DIR}/.venv"
PYTHON_BIN="$(command -v python3 || true)"
if [[ -z "${PYTHON_BIN}" ]]; then
    echo "[ERROR] python3 tidak ditemukan. Pasang Python 3.10+ terlebih dahulu."
    exit 1
fi

if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
    echo "[*] Membuat virtualenv di ${VENV_DIR}..."
    "${PYTHON_BIN}" -m venv "${VENV_DIR}"
fi

if ! "${VENV_DIR}/bin/python" -c "import fastapi, uvicorn, websockets, pydantic, httpx" >/dev/null 2>&1; then
    echo "[*] Memasang dependensi Python..."
    "${VENV_DIR}/bin/python" -m pip install --upgrade pip >/dev/null 2>&1 || true
    "${VENV_DIR}/bin/python" -m pip install -r "${SRC_ROOT}/bridge_server/requirements.txt"
fi

echo "[*] Menjalankan Bridge Server dari source Python..."
exec "${VENV_DIR}/bin/python" "${SRC_ROOT}/run_bridge.py" "$@"
