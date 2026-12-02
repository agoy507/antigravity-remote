# AntigravityBridge Linux — versi ter-patch (2 Des 2026)

Tarball ini = tarball asli `AntigravityBridge_Linux_x86_64.tar.gz`
(md5 asli `a2e271b9e958b340d1cc20a31bd7e101`) + 2 patch source di bawah.
File asli masih tersimpan (backup `.orig-20261202` di folder x86 yang sama
dan salinan lokal di mesin Nyx).

## Patch 1 — `antigravity_remote/bridge_server/src/streaming/relay_tunnel_client.py`
`httpx.AsyncClient(..., trust_env=False)`
Tanpa ini, httpx membaca variabel proxy VM dan gagal parse
("Invalid port"), semua request terowongan relay gagal 502.

## Patch 2 — `antigravity_remote/bridge_server/main.py`
`RelayTunnelClient` kini memakai `--port` yang diberikan
(`local_http_base` / `local_ws_base` ikut port itu).
Sebelumnya base terowongan hardcode ke 8765, jadi bridge yang jalan
di port lain meneruskan terowongan ke port yang salah.

## Catatan binary
`antigravity_bridge` (binary) TIDAK bisa dipatch, jadi di paket ini
namanya diganti `antigravity_bridge.unpatched` (disimpan untuk referensi).
`run_bridge.sh` di x86_64 tadinya selalu memilih binary — dengan binary
dipindah, launcher otomatis jatuh ke source Python ter-patch
(venv dibuat otomatis + requirements diinstal saat pertama jalan).

## Cara jalan (dari source ter-patch)
```
./run_bridge.sh --workspace /path/ke/project --port 8765
```
atau langsung:
```
python3 -m venv .venv && .venv/bin/pip install -r antigravity_remote/bridge_server/requirements.txt
.venv/bin/python antigravity_remote/run_bridge.py --workspace /path/ke/project --port 8765
```

## Catatan `agentapi`
Error log `FileNotFoundError: 'agentapi'` itu NORMAL di Linux tanpa
Antigravity IDE — `agentapi` adalah subcommand language server IDE.
Bridge otomatis fallback ke `agy -p` (Antigravity CLI) dan prompt
dari HP tetap jalan (terverifikasi: prompt "ok" dibalas "ok").
Tidak perlu diperbaiki.
