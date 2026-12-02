# Antigravity Mobile Remote (`AgRemote`) v2.2

A production-ready mobile remote client and PC bridge for controlling the **Antigravity AI Assistant** on your host PC directly from your smartphone (similar to OpenAI Codex Mobile / Copilot Remote).

---

## 🚀 Key Features

1. **Interactive Prompting & Dialog Resolution (`ask_question`):**
   - Send instructions and task briefs to Antigravity from your smartphone.
   - Stream reasoning and responses in real-time with Markdown and code blocks.
   - **(New in v2.2)** Direct **ConnectRPC** integration: Answering interactive questions from the phone immediately closes the desktop IDE modal dialog and unblocks the agent without manual desktop intervention.

2. **Semi-Permanent Pairing PIN:**
   - **(New in v2.2)** No more 5-minute expirations! The PIN is stored persistently in `bridge_config.json`, keeping the pairing stable across app closures and restarts.
   - Change custom PIN or generate new PIN anytime via the web dashboard at `http://127.0.0.1:8765`.

3. **Multi-Workspace & Multi-Project Switching:**
   - **(New in v2.2)** Seamlessly switch workspaces from mobile without `PermissionDenied` errors. The Bridge dynamically queries and aligns `ANTIGRAVITY_PROJECT_ID` with the target conversation.

4. **File Explorer & Mobile Media Upload:**
   - Browse files, inspect code with syntax highlighting, and view Git diffs.
   - Upload photos from camera, gallery, or local documents directly into the active workspace.

5. **Terminal & Live Console Streaming:**
   - Watch command executions, test runs, and build logs live on your phone.
   - Execute terminal commands remotely with real-time output.

6. **Human-In-The-Loop (HITL) Approvals:**
   - Instant push alert when Antigravity requests execution approval.
   - Approve or reject with custom feedback.

7. **PC Telemetry & System Control:**
   - Monitor PC CPU usage, RAM consumption, and agent health.
   - Remote PC power control (Sleep, Restart, Shutdown).

---

## 📁 Project Architecture

```
antigravity_remote/
├── AntigravityRemote.apk          # Production Android APK
├── AntigravityBridge_PC.zip       # Standalone Windows PC Distribution
├── antigravity_bridge.exe         # Compiled Standalone Windows Binary
├── run_bridge.bat                 # One-click launcher
├── enable_autostart.bat           # Windows startup enabler
├── disable_autostart.bat          # Windows startup disabler
├── PANDUAN_PENGGUNAAN.txt         # Quick start guide
├── bridge_server/                 # Python 3.12+ FastAPI Bridge Server
│   ├── main.py                    # REST API & WebSocket endpoints
│   ├── src/
│   │   ├── agent/                 # AgentApiClient & ConnectRPC adapter
│   │   ├── approvals/             # HITL approval manager
│   │   ├── auth/                  # Semi-permanent PIN & HMAC tokens
│   │   ├── execution/             # Sandboxed command runner
│   │   ├── projects/              # Project & transcript parser
│   │   ├── streaming/             # WebSocket broadcaster & watcher
│   │   └── tray/                  # System tray & web dashboard
│   └── tests/                     # Pytest suite (57 passed)
└── mobile_client/                 # Flutter 3 / Dart 3 Android App
    ├── lib/
    │   ├── core/                  # RemoteController
    │   ├── models/                # Data models
    │   └── screens/               # 5 Tabs: Prompt, Files, Console, Approvals, System
    └── test/                      # Flutter tests (17 passed)
```

---

## 🛠️ How to Run & Connect

### 1. Host PC (Windows)
- **Option A (Standalone Exe / Bat):**
  Extract `AntigravityBridge_PC.zip` or run `run_bridge.bat` (or `antigravity_bridge.exe`).
- **Option B (Python Source):**
  ```bash
  py antigravity_remote/bridge_server/main.py
  ```
- **Web Dashboard:** Visit `http://127.0.0.1:8765` on your PC to view the active 6-digit PIN.

### 2. Android Smartphone
- Install `AntigravityRemote.apk`.
- Connect your phone to the same Wi-Fi / local network as your PC.
- Open the app, enter your PC's local IP (e.g. `10.0.0.12`), enter the 6-digit PIN, and tap **Hubungkan**.

---

## 📦 SFTP Repository Details

- **SFTP Server:** `10.0.0.15` (Port 22, User: `root`)
- **Android APK:** `/DATA/Public/APK/AntigravityRemote.apk` (55,911,640 bytes)
- **Windows PC Zip:** `/DATA/Public/x86/AntigravityBridge_PC.zip` (35,826,120 bytes)

---

## 🧪 Automated Tests

- **Bridge Server (Python):** `py -m pytest antigravity_remote/bridge_server/tests/` (57 passed)
- **Mobile Client (Flutter):** `flutter test` in `antigravity_remote/mobile_client` (17 passed)
- **Code Analyzer:** `flutter analyze` (No issues found)
