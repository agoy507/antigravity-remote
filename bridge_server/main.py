import os
import sys
import shutil
import argparse
import subprocess
import socket
import asyncio
import logging
import secrets
import time
import re
from typing import Optional, Dict, Any, Set, List
from contextlib import asynccontextmanager

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, HTTPException, Depends, Header, Query, Request, UploadFile, File
from fastapi.responses import HTMLResponse, FileResponse
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from antigravity_remote.bridge_server.src.auth.pin_manager import PinManager
from antigravity_remote.bridge_server.src.auth.token_service import TokenService
from antigravity_remote.bridge_server.src.auth.bridge_config import BridgeConfigManager
from antigravity_remote.bridge_server.src.approvals.approval_registry import (
    ApprovalRegistry,
    ApprovalDecision
)
from antigravity_remote.bridge_server.src.execution.command_runner import CommandRunner
from antigravity_remote.bridge_server.src.streaming.websocket_hub import WebSocketHub
from antigravity_remote.bridge_server.src.streaming.transcript_watcher import TranscriptWatcher
from antigravity_remote.bridge_server.src.streaming.relay_tunnel_client import RelayTunnelClient
from antigravity_remote.bridge_server.src.projects.project_manager import ProjectManager
from antigravity_remote.bridge_server.src.agent.agentapi_client import (
    AgentApiClient,
    build_ask_question_proto_responses,
    find_agy_cli,
    launch_antigravity_workspace,
)
from antigravity_remote.bridge_server.src.tray.tray_manager import TrayManager
from antigravity_remote.bridge_server.src.tray.dashboard import get_dashboard_html

try:
    import psutil
except ImportError:
    psutil = None

# Configure structured logging
logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(name)s: %(message)s")
logger = logging.getLogger("antigravity.bridge")

def _parse_cli_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(add_help=True, description="Antigravity Mobile Remote Bridge Server")
    parser.add_argument("--host", default=os.environ.get("BRIDGE_HOST", "0.0.0.0"), help="Bind host (default: 0.0.0.0)")
    parser.add_argument("--port", "-p", type=int, default=int(os.environ.get("BRIDGE_PORT", "8765")), help="Listen port (default: 8765)")
    parser.add_argument("--workspace", "-w", default=None, help="Initial workspace directory")
    parser.add_argument("--app-data-dir", default=None, help="Override ~/.gemini/antigravity directory")
    parser.add_argument("--no-tray", action="store_true", help="Disable desktop system tray integration")
    args, _unknown = parser.parse_known_args(argv)
    return args


_CLI_ARGS = _parse_cli_args()
if _CLI_ARGS.app_data_dir:
    os.environ["ANTIGRAVITY_APP_DATA_DIR"] = os.path.abspath(os.path.expanduser(_CLI_ARGS.app_data_dir))

# Workspace config
_env_ws = _CLI_ARGS.workspace or os.environ.get("ANTIGRAVITY_WORKSPACE")
if _env_ws and os.path.isdir(os.path.expanduser(_env_ws)):
    WORKSPACE_ROOT = os.path.abspath(os.path.expanduser(_env_ws))
elif getattr(sys, "frozen", False):
    EXE_DIR = os.path.dirname(os.path.abspath(sys.executable))
    if os.path.basename(EXE_DIR).lower() == "antigravity_remote":
        WORKSPACE_ROOT = os.path.abspath(os.path.join(EXE_DIR, ".."))
    else:
        WORKSPACE_ROOT = os.path.abspath(os.getcwd() if sys.platform != "win32" else EXE_DIR)
else:
    WORKSPACE_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# Persistent bridge configuration (semi-permanent PIN and token secret)
config_manager = BridgeConfigManager()
BRIDGE_SECRET = config_manager.get_or_create_secret_key()
initial_pin = config_manager.get_or_create_pin()

# Global singletons
pin_manager = PinManager(
    ttl_seconds=300,
    max_attempts=5,
    semi_permanent=True,
    initial_pin=initial_pin,
    on_pin_changed=config_manager.set_pin
)
token_service = TokenService(secret=BRIDGE_SECRET, token_ttl_seconds=86400 * 30)
approval_registry = ApprovalRegistry()
command_runner = CommandRunner(workspace_root=WORKSPACE_ROOT)
websocket_hub = WebSocketHub(max_history=200)
project_manager = ProjectManager(initial_workspace=WORKSPACE_ROOT)
agent_api = AgentApiClient()
transcript_watcher = TranscriptWatcher(
    brain_dir=project_manager.brain_dir,
    websocket_hub=websocket_hub
)
relay_tunnel_client = RelayTunnelClient(
    # Ikut --port: default 8765 salah bila bridge jalan di port lain
    # (terowongan relay akan diteruskan ke 8765, bukan ke server ini).
    local_http_base=f"http://127.0.0.1:{_CLI_ARGS.port}",
    local_ws_base=f"ws://127.0.0.1:{_CLI_ARGS.port}",
)

import signal

def handle_tray_exit():
    logger.info("Tray exit requested, initiating graceful server shutdown...")
    try:
        os.kill(os.getpid(), signal.SIGINT)
    except Exception as e:
        logger.error(f"Error signalling graceful exit: {e}")
        os._exit(0)

icon_candidate = os.path.join(WORKSPACE_ROOT, "antigravity_remote", "mobile_client", "android", "app", "src", "main", "res", "mipmap-hdpi", "ic_launcher.png")
tray_manager = TrayManager(
    pin_getter=pin_manager.get_active_pin,
    port=8765,
    on_exit=handle_tray_exit,
    icon_path=icon_candidate if os.path.exists(icon_candidate) else None,
    pin_refresher=pin_manager.generate_pin
)

# Retain background tasks to prevent GC
background_tasks: Set[asyncio.Task] = set()
_cli_conversations: Dict[str, List[Dict[str, Any]]] = {}


def _now_wib_iso() -> str:
    from datetime import datetime, timedelta, timezone
    return datetime.now(timezone(timedelta(hours=7))).isoformat()


async def _try_agy_cli_fallback(prompt: str, workspace: str, conv_id: Optional[str]) -> Optional[Dict[str, Any]]:
    """Falls back to standalone Antigravity CLI ('agy -p') when Language Server is unavailable."""
    if not find_agy_cli():
        return None
    cli_res = await asyncio.to_thread(agent_api.run_agy_prompt, prompt, workspace)
    if not cli_res.get("success"):
        return None

    target_cid = conv_id or "agy-cli"
    output = cli_res.get("output") or ""
    history = _cli_conversations.setdefault(target_cid, [])
    base_idx = len(history)
    now_iso = _now_wib_iso()
    history.append({
        "id": f"{target_cid}-u-{base_idx}",
        "sender": "user",
        "text": prompt,
        "timestamp": now_iso,
        "is_thinking": False,
        "tasks": [],
    })
    history.append({
        "id": f"{target_cid}-a-{base_idx + 1}",
        "sender": "agent",
        "text": output,
        "timestamp": now_iso,
        "is_thinking": False,
        "tasks": ["Antigravity CLI (agy)"],
    })
    if len(history) > 100:
        _cli_conversations[target_cid] = history[-100:]

    await websocket_hub.broadcast("agent", "AGENT_CHUNK", {
        "chunk": output,
        "conversation_id": target_cid,
    })
    snippet = output.strip().splitlines()[0][:80] if output.strip() else "CLI selesai"
    await websocket_hub.broadcast("agent", "TASK_COMPLETED", {
        "message": snippet,
        "conversation_id": target_cid,
    })
    return {
        "success": True,
        "message": "Prompt executed via Antigravity CLI (agy)",
        "conversation_id": target_cid,
    }

@asynccontextmanager
async def lifespan(app: FastAPI):
    # On startup: obtain the semi-permanent pairing PIN
    pin = pin_manager.get_active_pin() or pin_manager.generate_pin()
    hostname = socket.gethostname()
    ip_addr = "127.0.0.1"
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip_addr = s.getsockname()[0]
        s.close()
    except Exception:
        pass

    logger.info("============================================================")
    logger.info("🚀 ANTIGRAVITY MOBILE REMOTE - BRIDGE SERVICE STARTED")
    logger.info("📡 Server URL:   http://%s:%s", ip_addr, _CLI_ARGS.port)
    logger.info("🔑 PAIRING PIN:  [%s] (Semi-Permanen)", pin)
    logger.info("📂 Workspace:    %s", WORKSPACE_ROOT)
    logger.info("🖥️ Platform:     %s", sys.platform)
    if sys.platform == "win32":
        logger.info("💡 TIP: Klik tombol minimize (_) jendela ini untuk otomatis Minimize to Tray!")
        logger.info("       Atau klik kanan ikon tray di area notifikasi (dekat jam).")
    else:
        logger.info("💡 Dashboard Web / Cloud Relay: http://127.0.0.1:%s", _CLI_ARGS.port)
    logger.info("============================================================")

    # Start system tray icon (Windows desktop only)
    if not _CLI_ARGS.no_tray:
        tray_manager.start()
        tray_manager.notify(f"Pairing PIN: [{pin}] (Semi-Permanen)\nKlik kanan ikon tray untuk opsi.", "Antigravity Bridge Aktif")

    # Initialize transcript watcher for active conversation
    active_cid = project_manager.get_active_conversation_id(WORKSPACE_ROOT)
    if active_cid:
        transcript_watcher.set_conversation(active_cid, start_at_end=True)
    watcher_task = transcript_watcher.start(interval=0.4)
    background_tasks.add(watcher_task)

    # Start outbound Relay tunnel if enabled in config or env
    relay_cfg = config_manager.get_relay_config()
    relay_tunnel_client.configure(**relay_cfg)
    if relay_cfg.get("enabled"):
        logger.info("🌐 Cloud Relay aktif -> %s (bridge_id=%s)", relay_cfg.get("relay_url"), relay_cfg.get("bridge_id"))

    yield
    await relay_tunnel_client.stop()
    transcript_watcher.stop()
    command_runner.kill_all()
    tray_manager.stop()

app = FastAPI(title="Antigravity Mobile Remote Bridge", lifespan=lifespan)

# Standard mobile CORS
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Authentication dependency
async def verify_auth(authorization: Optional[str] = Header(None)) -> Dict[str, Any]:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Missing or invalid Bearer token")
    token = authorization.split(" ")[1]
    payload = token_service.verify_token(token)
    if not payload:
        raise HTTPException(status_code=401, detail="Expired or invalid session token")
    return payload

async def verify_auth_or_local(request: Request, authorization: Optional[str] = Header(None)) -> Dict[str, Any]:
    """Allows authenticated mobile clients or direct local requests from PC."""
    if request.headers.get("x-forwarded-via"):
        return await verify_auth(authorization)

    client_host = request.client.host if request.client else ""
    origin = request.headers.get("origin")
    sec_fetch_site = request.headers.get("sec-fetch-site")

    # Reject cross-origin browser requests attempting localhost bypass
    if origin and origin not in ("http://127.0.0.1:8765", "http://localhost:8765"):
        raise HTTPException(status_code=403, detail="Cross-origin access forbidden")
    if sec_fetch_site in ("cross-site", "same-site"):
        raise HTTPException(status_code=403, detail="Cross-site browser requests forbidden")

    if client_host in ("127.0.0.1", "localhost", "::1", "testclient"):
        return {"device_name": "Local PC", "device_id": "localhost", "local": True}
    return await verify_auth(authorization)

async def verify_local_only(request: Request) -> Dict[str, Any]:
    """Restricts sensitive configuration endpoints strictly to direct PC localhost access."""
    if request.headers.get("x-forwarded-via"):
        raise HTTPException(status_code=403, detail="Tunneled access forbidden on local-only endpoint")

    client_host = request.client.host if request.client else ""
    origin = request.headers.get("origin")
    sec_fetch_site = request.headers.get("sec-fetch-site")

    if origin and origin not in ("http://127.0.0.1:8765", "http://localhost:8765"):
        raise HTTPException(status_code=403, detail="Cross-origin access forbidden")
    if sec_fetch_site in ("cross-site", "same-site"):
        raise HTTPException(status_code=403, detail="Cross-site browser requests forbidden")

    if client_host not in ("127.0.0.1", "localhost", "::1", "testclient"):
        raise HTTPException(status_code=403, detail="Local PC access only")
    return {"device_name": "Local PC", "device_id": "localhost", "local": True}

# Schemas
class PairRequest(BaseModel):
    pin: str = Field(..., pattern=r"^\d{6}$", description="6-digit numeric PIN")
    device_id: str = Field(..., min_length=1, max_length=128)
    device_name: str = Field(..., min_length=1, max_length=128)

class PromptRequest(BaseModel):
    prompt: str
    conversation_id: Optional[str] = None
    new_conversation: bool = False
    workspace: Optional[str] = None

class ExecuteCommandRequest(BaseModel):
    command: str
    cwd: Optional[str] = None

class ApprovalSubmission(BaseModel):
    approval_id: str
    decision: ApprovalDecision
    feedback: Optional[str] = None

class SetActiveProjectRequest(BaseModel):
    path: str

class OpenProjectRequest(BaseModel):
    path: str
    open_in_ide: bool = False

class CreateProjectRequest(BaseModel):
    parent_path: str
    name: str
    open_in_ide: bool = False

class SetPinRequest(BaseModel):
    pin: str = Field(..., pattern=r"^\d{6}$", description="6-digit numeric PIN")

class RelayConfigRequest(BaseModel):
    enabled: bool
    relay_url: str = ""
    bridge_secret: Optional[str] = None
    bridge_id: str = "default"

class QuestionAnswerItem(BaseModel):
    question: Optional[str] = None
    options: Optional[List[Any]] = None
    is_multi_select: bool = False
    selected_option_ids: Optional[List[str]] = None
    write_in_response: Optional[str] = None
    skipped: bool = False

class AnswerQuestionRequest(BaseModel):
    conversation_id: str
    step_index: int
    answers: List[QuestionAnswerItem]
    formatted_text: Optional[str] = None
    formatted_answer: Optional[str] = None

# Routes
@app.post("/api/v1/auth/pair")
async def pair_device(req: PairRequest):
    """Pair mobile client using the 6-digit numeric PIN."""
    if not pin_manager.verify_pin(req.pin):
        raise HTTPException(status_code=401, detail="Invalid or expired pairing PIN")

    token = token_service.issue_token(req.device_id, req.device_name)
    hostname = socket.gethostname()

    await websocket_hub.broadcast("system", "CLIENT_PAIRED", {
        "device_id": req.device_id,
        "device_name": req.device_name
    })

    return {
        "success": True,
        "data": {
            "token": token,
            "token_type": "Bearer",
            "expires_in": token_service.token_ttl_seconds,
            "pc_hostname": hostname,
            "workspace_path": WORKSPACE_ROOT
        }
    }

@app.post("/api/v1/auth/pin/refresh")
async def refresh_pin(auth: Dict[str, Any] = Depends(verify_auth_or_local)):
    """Generates a fresh 6-digit PIN on the PC and persists it."""
    try:
        pin = pin_manager.generate_pin()
    except PermissionError as e:
        raise HTTPException(status_code=429, detail=str(e))
    logger.info("🔄 Fresh pairing PIN generated: [%s]", pin)
    tray_manager.notify(f"PIN Baru: [{pin}] (Semi-Permanen)", "Antigravity Bridge")
    return {"success": True, "pin": pin, "semi_permanent": pin_manager.semi_permanent}

@app.post("/api/v1/auth/pin/set")
async def set_custom_pin(req: SetPinRequest, auth: Dict[str, Any] = Depends(verify_auth_or_local)):
    """Sets a custom 6-digit numeric PIN (e.g. 123456) and persists it."""
    try:
        clean_pin = pin_manager.set_pin(req.pin)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except PermissionError as e:
        raise HTTPException(status_code=429, detail=str(e))
    logger.info("✏️ Custom pairing PIN set: [%s]", clean_pin)
    tray_manager.notify(f"PIN Disetel: [{clean_pin}] (Semi-Permanen)", "Antigravity Bridge")
    return {"success": True, "pin": clean_pin, "semi_permanent": pin_manager.semi_permanent}

@app.get("/api/v1/auth/pin")
async def get_pin_info(auth: Dict[str, Any] = Depends(verify_auth_or_local)):
    """Returns current active PIN information."""
    return {
        "success": True,
        "pin": pin_manager.get_active_pin(),
        "semi_permanent": pin_manager.semi_permanent,
        "is_locked": pin_manager.is_locked()
    }

def _build_relay_status_payload() -> Dict[str, Any]:
    cfg = config_manager.get_relay_config()
    status = relay_tunnel_client.get_status()
    if not status["relay_url"]:
        status["relay_url"] = cfg["relay_url"]
    if not status["has_secret"] and cfg["bridge_secret"]:
        status["has_secret"] = True
    return status

@app.get("/api/v1/relay/config")
async def get_relay_config_api(auth: Dict[str, Any] = Depends(verify_local_only)):
    """Returns current outbound Cloud Relay status and saved settings (never exposes secret)."""
    return {"success": True, "data": _build_relay_status_payload()}

@app.post("/api/v1/relay/config")
async def set_relay_config_api(req: RelayConfigRequest, auth: Dict[str, Any] = Depends(verify_local_only)):
    """Saves Cloud Relay configuration and starts/restarts or stops the outbound tunnel."""
    try:
        saved = config_manager.set_relay_config(
            enabled=req.enabled,
            relay_url=req.relay_url,
            bridge_secret=req.bridge_secret,
            bridge_id=req.bridge_id,
        )
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))

    relay_tunnel_client.configure(**saved)
    return {"success": True, "data": _build_relay_status_payload()}

@app.get("/", response_class=HTMLResponse)
async def web_dashboard():
    """Web dashboard for local status inspection and PIN management."""
    active_pin = pin_manager.get_active_pin() or "000000"
    return get_dashboard_html(
        active_pin=active_pin,
        workspace_root=WORKSPACE_ROOT,
        relay_status=_build_relay_status_payload(),
    )

@app.post("/api/v1/system/console/toggle")
async def toggle_console(auth: Dict[str, Any] = Depends(verify_auth_or_local)):
    """Toggle console window visibility between shown and hidden (minimize to tray)."""
    tray_manager.toggle_console()
    return {"success": True, "console_visible": tray_manager.is_console_visible}

def _workspace_basename(path: str) -> str:
    cleaned = path.rstrip("/\\")
    return os.path.basename(cleaned) or cleaned or "Workspace"


@app.get("/api/v1/status")
async def get_status(auth: Dict[str, Any] = Depends(verify_auth_or_local)):
    """Fetch PC telemetry, Antigravity status, and workspace details."""
    cpu_usage = psutil.cpu_percent(interval=None) if psutil else 0.0
    ram_used = int(psutil.virtual_memory().used / (1024 * 1024)) if psutil else 0
    ram_total = int(psutil.virtual_memory().total / (1024 * 1024)) if psutil else 0
    active_path = project_manager.active_workspace
    active_name = _workspace_basename(active_path)

    return {
        "success": True,
        "data": {
            "system": {
                "cpu_percent": cpu_usage,
                "ram_used_mb": ram_used,
                "ram_total_mb": ram_total,
                "os": sys.platform
            },
            "antigravity": {
                "status": "ONLINE",
                "active": True
            },
            "workspace": {
                "root": active_path,
                "name": active_name
            }
        }
    }

@app.get("/api/v1/projects")
async def get_projects(auth: Dict[str, Any] = Depends(verify_auth)):
    """Fetch all Antigravity projects and workspaces discovered on the PC."""
    projects = project_manager.list_projects()
    return {"success": True, "data": projects}

def _broadcast_workspace_changed(workspace_path: str) -> str:
    """Broadcasts WORKSPACE_CHANGED for workspace_path and returns its display name."""
    active_name = _workspace_basename(workspace_path)
    task = asyncio.create_task(websocket_hub.broadcast("system", "WORKSPACE_CHANGED", {
        "workspace": workspace_path,
        "name": active_name,
    }))
    background_tasks.add(task)
    task.add_done_callback(background_tasks.discard)
    return active_name


@app.post("/api/v1/projects/active")
async def set_active_project(body: SetActiveProjectRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """Switch active project workspace for execution and context."""
    if project_manager.set_active_workspace(body.path):
        command_runner.workspace_root = project_manager.active_workspace
        active_name = _broadcast_workspace_changed(project_manager.active_workspace)
        return {"success": True, "data": {"active_workspace": project_manager.active_workspace, "name": active_name}}
    raise HTTPException(status_code=400, detail="Direktori project tidak ditemukan di PC")


@app.get("/api/v1/projects/browse")
async def browse_host_directories(path: Optional[str] = None, auth: Dict[str, Any] = Depends(verify_auth)):
    """Browse directories on the host PC so mobile can pick an existing or parent folder."""
    try:
        listing = project_manager.list_directories(path)
        return {"success": True, "data": listing}
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))


@app.post("/api/v1/projects/open")
async def open_project_folder(body: OpenProjectRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """Open an existing host directory as an active Antigravity workspace."""
    try:
        proj = project_manager.open_project(body.path)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))

    command_runner.workspace_root = proj["path"]
    _broadcast_workspace_changed(proj["path"])
    opened_in_ide = False
    if body.open_in_ide:
        opened_in_ide = await asyncio.to_thread(launch_antigravity_workspace, proj["path"])

    return {
        "success": True,
        "data": {
            **proj,
            "active_workspace": proj["path"],
            "opened_in_ide": opened_in_ide,
        },
    }


@app.post("/api/v1/projects/create")
async def create_project_folder(body: CreateProjectRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """Create a new project folder under parent_path, activate it, and optionally open in IDE."""
    try:
        proj = project_manager.create_project(body.parent_path, body.name)
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except FileExistsError as e:
        raise HTTPException(status_code=409, detail=str(e))
    except PermissionError:
        raise HTTPException(status_code=403, detail="Tidak memiliki izin membuat folder di lokasi tersebut")
    except OSError as e:
        raise HTTPException(status_code=500, detail=f"Gagal membuat folder project: {e}")

    command_runner.workspace_root = proj["path"]
    _broadcast_workspace_changed(proj["path"])
    opened_in_ide = False
    if body.open_in_ide:
        opened_in_ide = await asyncio.to_thread(launch_antigravity_workspace, proj["path"])

    return {
        "success": True,
        "data": {
            **proj,
            "active_workspace": proj["path"],
            "opened_in_ide": opened_in_ide,
        },
    }

@app.get("/api/v1/conversations")
async def get_conversations(workspace: Optional[str] = None, auth: Dict[str, Any] = Depends(verify_auth)):
    """Fetch conversations list, optionally filtered by workspace path."""
    convs = project_manager.list_conversations(workspace_path=workspace)
    if _cli_conversations and not any(c.get("id") == "agy-cli" for c in convs) and "agy-cli" in _cli_conversations:
        cli_msgs = _cli_conversations["agy-cli"]
        if cli_msgs:
            convs = [{
                "id": "agy-cli",
                "title": "Antigravity CLI (agy)",
                "preview": (cli_msgs[-1].get("text") or "")[:150],
                "steps": len(cli_msgs),
                "last_modified": cli_msgs[-1].get("timestamp", ""),
                "workspace": project_manager.active_workspace,
                "status": "ACTIVE",
            }, *convs]
    return {"success": True, "data": convs}

@app.get("/api/v1/conversations/{conversation_id}/messages")
async def get_conversation_messages(
    conversation_id: str,
    limit: Optional[int] = Query(None, ge=1, le=2000),
    auth: Dict[str, Any] = Depends(verify_auth),
):
    """Fetch structured messages/transcript for a specific conversation."""
    transcript_watcher.set_conversation(conversation_id, start_at_end=True)
    messages = project_manager.get_conversation_transcript(conversation_id, limit=limit)
    if not messages and conversation_id in _cli_conversations:
        cli_msgs = _cli_conversations[conversation_id]
        messages = cli_msgs[-limit:] if limit and len(cli_msgs) > limit else list(cli_msgs)
    return {"success": True, "data": messages}

@app.delete("/api/v1/conversations/{conversation_id}")
async def delete_conversation(conversation_id: str, auth: Dict[str, Any] = Depends(verify_auth)):
    """Permanently delete a conversation from the summaries and brain storage."""
    success = project_manager.delete_conversation(conversation_id)
    if not success:
        raise HTTPException(status_code=500, detail="Gagal menghapus percakapan dari database")
    return {"success": True, "message": "Percakapan berhasil dihapus"}

async def _create_and_watch_conversation(
    prompt: str,
    target_workspace: str,
    default_error: str,
    broadcast_error: bool = False,
) -> Dict[str, Any]:
    """Starts a new Antigravity conversation scoped to target_workspace and attaches watcher."""
    title = prompt[:40] if len(prompt) > 40 else prompt
    target_pid = project_manager.get_project_id_for_workspace(target_workspace)
    new_res = await asyncio.to_thread(
        agent_api.new_conversation,
        prompt,
        model="flash",
        title=title,
        project_id=target_pid,
        cwd=target_workspace,
    )
    if new_res.get("success") and new_res.get("conversation_id"):
        target_cid = new_res["conversation_id"]
        transcript_watcher.set_conversation(target_cid, start_at_end=False)
        return {
            "success": True,
            "message": "New conversation created and prompt sent",
            "conversation_id": target_cid,
        }

    err = new_res.get("error") or default_error
    cli_fallback = await _try_agy_cli_fallback(prompt, target_workspace, None)
    if cli_fallback:
        return cli_fallback
    if broadcast_error:
        await websocket_hub.broadcast("agent", "AGENT_CHUNK", {
            "chunk": f"\n[Gagal memulai sesi baru] {err}\n"
        })
    raise HTTPException(status_code=500, detail=err)

@app.post("/api/v1/prompt")
async def send_prompt(req: PromptRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """Send user prompt to Antigravity via Agent API and stream response."""
    await websocket_hub.broadcast("agent", "USER_PROMPT_RECEIVED", {
        "prompt": req.prompt,
        "sender": auth.get("device_name", "Mobile User")
    })

    target_workspace = project_manager.active_workspace
    if req.workspace:
        if project_manager.set_active_workspace(req.workspace):
            command_runner.workspace_root = project_manager.active_workspace
            target_workspace = project_manager.active_workspace
        else:
            target_workspace = req.workspace

    target_cid = req.conversation_id
    if req.new_conversation:
        return await _create_and_watch_conversation(
            req.prompt,
            target_workspace,
            default_error="Gagal membuat sesi baru di Antigravity",
            broadcast_error=True,
        )

    if not target_cid:
        target_cid = project_manager.get_active_conversation_id(target_workspace)

    if not target_cid:
        return await _create_and_watch_conversation(
            req.prompt,
            target_workspace,
            default_error="Tidak ada sesi aktif dan gagal membuat sesi baru",
        )

    # Point transcript watcher to the target conversation
    transcript_watcher.set_conversation(target_cid, start_at_end=True)

    target_pid = project_manager.get_project_id_for_conversation(target_cid)
    # Send the user prompt into Antigravity PC
    res = await asyncio.to_thread(
        agent_api.send_message,
        target_cid,
        req.prompt,
        title="Mobile Remote",
        project_id=target_pid
    )

    if not res.get("success"):
        # Auto-fallback: if target conversation is stale or not found, try the active workspace conversation
        err_str = str(res.get("error", "")).lower()
        if "not found" in err_str or "unknown" in err_str or "invalid" in err_str or "recipient" in err_str:
            active_fallback = project_manager.get_active_conversation_id(project_manager.active_workspace)
            if active_fallback and active_fallback != target_cid:
                logger.info("Target conversation %s failed, falling back to active conversation: %s", target_cid, active_fallback)
                target_cid = active_fallback
                fallback_pid = project_manager.get_project_id_for_conversation(target_cid)
                transcript_watcher.set_conversation(target_cid, start_at_end=True)
                res = await asyncio.to_thread(
                    agent_api.send_message,
                    target_cid,
                    req.prompt,
                    title="Mobile Remote",
                    project_id=fallback_pid
                )

    if not res.get("success"):
        cli_fallback = await _try_agy_cli_fallback(req.prompt, target_workspace, target_cid)
        if cli_fallback:
            return cli_fallback
        err = res.get("error", "Gagal mengirim pesan ke Antigravity di PC")
        logger.error("Failed to dispatch prompt to Antigravity: %s", err)
        await websocket_hub.broadcast("agent", "AGENT_CHUNK", {
            "chunk": f"\n[Error Antigravity PC] {err}\n"
        })
        raise HTTPException(status_code=500, detail=err)

    return {
        "success": True,
        "message": "Prompt successfully delivered to Antigravity PC",
        "conversation_id": target_cid
    }

@app.post("/api/v1/question/answer")
async def answer_question(req: AnswerQuestionRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """
    Submits user response to an interactive ask_question dialog.
    Resolves the live trajectoryId, stepIndex, and AskQuestionOption IDs,
    then submits HandleCascadeUserInteraction to resume the agent cleanly.
    """
    raw_answers = [item.model_dump() for item in req.answers]
    target_info = await asyncio.to_thread(
        agent_api.resolve_ask_question_target,
        req.conversation_id,
        req.step_index,
        [item.question or "" for item in req.answers],
    )

    proto_responses = build_ask_question_proto_responses(
        raw_answers,
        official_questions=target_info.get("questions"),
    )

    resolved_step_index = (
        target_info["step_index"]
        if target_info.get("step_index") is not None
        else req.step_index
    )
    interaction: Dict[str, Any] = {
        "stepIndex": resolved_step_index,
        "askQuestion": {
            "responses": proto_responses,
            "cancelled": False,
        },
    }
    if target_info.get("trajectory_id"):
        interaction["trajectoryId"] = target_info["trajectory_id"]

    rpc_res = await asyncio.to_thread(
        agent_api.handle_cascade_user_interaction,
        req.conversation_id,
        interaction,
    )
    logger.info(
        "HandleCascadeUserInteraction result for %s (step %s, trajectory %s): %s",
        req.conversation_id,
        resolved_step_index,
        target_info.get("trajectory_id"),
        rpc_res,
    )

    if not rpc_res.get("success"):
        err_detail = rpc_res.get("error") or "Gagal mengirim jawaban dialog ke Antigravity PC"
        raise HTTPException(status_code=502, detail=err_detail)

    text_to_send = req.formatted_text or req.formatted_answer
    if not text_to_send:
        lines = []
        for idx, item in enumerate(req.answers):
            sel = ", ".join(item.selected_option_ids or [])
            if item.write_in_response:
                sel = f"{sel} ({item.write_in_response})" if sel else item.write_in_response
            lines.append(f"A{idx + 1}: {sel}")
        text_to_send = "\n".join(lines)

    await websocket_hub.broadcast("agent", "QUESTION_ANSWERED", {
        "conversation_id": req.conversation_id,
        "step_index": resolved_step_index,
        "answer": text_to_send,
    })

    return {
        "success": True,
        "rpc_success": True,
        "step_index": resolved_step_index,
        "trajectory_id": target_info.get("trajectory_id"),
        "message": "Jawaban berhasil dikirim dan dialog desktop ditutup",
    }

@app.post("/api/v1/terminal/execute")
async def execute_command(req: ExecuteCommandRequest, auth: Dict[str, Any] = Depends(verify_auth)):
    """Execute command in workspace with live WebSocket streaming and sandbox checks."""
    try:
        # Validate directory containment
        command_runner.sanitize_cwd(req.cwd)
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))

    async def _on_chunk(stream_name: str, text: str):
        await websocket_hub.broadcast("terminal", "TERMINAL_DATA", {
            "stream": stream_name,
            "text": text
        })

    async def _run():
        try:
            exit_code = await command_runner.run_command(req.command, _on_chunk, cwd=req.cwd)
            await websocket_hub.broadcast("terminal", "TERMINAL_EXIT", {
                "command": req.command,
                "exit_code": exit_code
            })
        except Exception as err:
            await websocket_hub.broadcast("terminal", "TERMINAL_DATA", {
                "stream": "stderr",
                "text": f"\n[Execution error] {err}\n"
            })

    task = asyncio.create_task(_run())
    background_tasks.add(task)
    task.add_done_callback(background_tasks.discard)

    return {"success": True, "message": "Command execution started"}

@app.get("/api/v1/approvals")
async def list_approvals(auth: Dict[str, Any] = Depends(verify_auth)):
    """List all pending Human-in-the-loop approvals."""
    pending = approval_registry.get_pending_requests()
    return {"success": True, "data": pending}

@app.post("/api/v1/approval")
async def submit_approval(req: ApprovalSubmission, auth: Dict[str, Any] = Depends(verify_auth)):
    """Submit approval decision from mobile device."""
    success = approval_registry.resolve(req.approval_id, req.decision, req.feedback)
    if not success:
        raise HTTPException(status_code=404, detail="Approval request not found or expired")

    await websocket_hub.broadcast("approval", "APPROVAL_RESOLVED", {
        "approval_id": req.approval_id,
        "decision": req.decision,
        "resolved_by": auth.get("device_name", "Mobile User")
    })
    return {"success": True, "message": "Approval resolved"}

def _get_power_command(action: str, platform_name: Optional[str] = None) -> tuple[List[str], str]:
    """Builds OS-appropriate power command and confirmation message."""
    plat = platform_name or sys.platform
    act = action.lower()
    if plat == "win32":
        mapping = {
            "lock": (["rundll32.exe", "user32.dll,LockWorkStation"], "PC locked successfully"),
            "sleep": (["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"], "PC put to sleep"),
            "restart": (["shutdown", "/r", "/t", "30", "/c", "Antigravity Remote initiated restart"], "PC restart scheduled in 30 seconds"),
            "shutdown": (["shutdown", "/s", "/t", "30", "/c", "Antigravity Remote initiated shutdown"], "PC shutdown scheduled in 30 seconds"),
            "cancel": (["shutdown", "/a"], "Scheduled shutdown/restart cancelled"),
        }
    elif plat.startswith("linux"):
        lock_cmd = ["loginctl", "lock-session"] if shutil.which("loginctl") or not shutil.which("xdg-screensaver") else ["xdg-screensaver", "lock"]
        mapping = {
            "lock": (lock_cmd, "Linux session locked"),
            "sleep": (["systemctl", "suspend"], "Linux host put to sleep"),
            "restart": (["shutdown", "-r", "+1", "Antigravity Remote initiated restart"], "Linux restart scheduled in 1 minute"),
            "shutdown": (["shutdown", "-h", "+1", "Antigravity Remote initiated shutdown"], "Linux shutdown scheduled in 1 minute"),
            "cancel": (["shutdown", "-c"], "Scheduled shutdown/restart cancelled"),
        }
    else:
        mapping = {
            "lock": (["pmset", "displaysleepnow"], "Display locked"),
            "sleep": (["pmset", "sleepnow"], "System put to sleep"),
            "restart": (["shutdown", "-r", "+1"], "System restart scheduled"),
            "shutdown": (["shutdown", "-h", "+1"], "System shutdown scheduled"),
            "cancel": (["killall", "shutdown"], "Scheduled shutdown/restart cancelled"),
        }
    if act not in mapping:
        raise HTTPException(status_code=400, detail=f"Invalid power action: {action}")
    return mapping[act]


@app.post("/api/v1/system/power/{action}")
async def control_system_power(action: str, auth: Dict[str, Any] = Depends(verify_auth)):
    """Remote PC/Linux power management: lock, sleep, restart, shutdown, cancel."""
    act = action.lower()
    try:
        cmd, msg = _get_power_command(act)
        subprocess.run(cmd, check=False)

        await websocket_hub.broadcast("system", "POWER_ACTION", {
            "action": act,
            "message": msg,
            "initiated_by": auth.get("device_name", "Remote")
        })
        return {"success": True, "message": msg, "action": act}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Power control failed for action {action}: {e}")
        raise HTTPException(status_code=500, detail=str(e))

@app.get("/api/v1/files/tree")
async def get_file_tree(path: str = Query("", description="Relative path in workspace"), auth: Dict[str, Any] = Depends(verify_auth)):
    """List directory contents safely within the active workspace."""
    base_ws = os.path.abspath(project_manager.active_workspace)
    clean_sub = path.strip().lstrip("/\\")
    target_dir = os.path.abspath(os.path.join(base_ws, clean_sub))

    if not (target_dir == base_ws or target_dir.startswith(base_ws + os.sep)):
        raise HTTPException(status_code=403, detail="Access denied: Path outside workspace")

    if not os.path.exists(target_dir):
        raise HTTPException(status_code=404, detail="Directory not found")
    if not os.path.isdir(target_dir):
        raise HTTPException(status_code=400, detail="Path is not a directory")

    items = []
    ignored = {".git", ".idea", ".vscode", "node_modules", ".gradle", "build", ".dart_tool", "__pycache__"}
    try:
        with os.scandir(target_dir) as entries:
            for entry in entries:
                if entry.name in ignored:
                    continue
                is_dir = entry.is_dir(follow_symlinks=False)
                size = entry.stat().st_size if not is_dir else 0
                rel = os.path.relpath(entry.path, base_ws).replace("\\", "/")
                items.append({
                    "name": entry.name,
                    "path": rel,
                    "is_directory": is_dir,
                    "size": size
                })
        items.sort(key=lambda x: (not x["is_directory"], x["name"].lower()))
        rel_current = os.path.relpath(target_dir, base_ws).replace("\\", "/")
        if rel_current == ".":
            rel_current = ""
        return {
            "success": True,
            "data": {
                "current_path": rel_current,
                "workspace": base_ws,
                "items": items
            }
        }
    except Exception as e:
        logger.error(f"Error scanning directory {target_dir}: {e}")
        raise HTTPException(status_code=500, detail=str(e))

@app.get("/api/v1/files/content")
async def get_file_content(path: str = Query(..., description="Relative path in workspace"), auth: Dict[str, Any] = Depends(verify_auth)):
    """Read file content safely within active workspace."""
    base_ws = os.path.abspath(project_manager.active_workspace)
    clean_sub = path.strip().lstrip("/\\")
    target_file = os.path.abspath(os.path.join(base_ws, clean_sub))

    if not (target_file == base_ws or target_file.startswith(base_ws + os.sep)):
        raise HTTPException(status_code=403, detail="Access denied: Path outside workspace")

    if not os.path.exists(target_file):
        raise HTTPException(status_code=404, detail=f"File not found: {path}")
    if os.path.isdir(target_file):
        raise HTTPException(status_code=400, detail="Path is a directory, not a file")

    stat = os.stat(target_file)
    if stat.st_size > 2 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File too large (exceeds 2MB limit)")

    try:
        with open(target_file, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()
        rel = os.path.relpath(target_file, base_ws).replace("\\", "/")
        return {
            "success": True,
            "data": {
                "path": rel,
                "size": stat.st_size,
                "content": content
            }
        }
    except Exception as e:
        logger.error(f"Failed to read file {target_file}: {e}")
        raise HTTPException(status_code=500, detail=str(e))

@app.get("/api/v1/git/diff")
async def get_git_diff(auth: Dict[str, Any] = Depends(verify_auth)):
    """Get git status and git diff in the active workspace."""
    base_ws = os.path.abspath(project_manager.active_workspace)
    try:
        proc = subprocess.run(
            ["git", "diff", "HEAD"],
            cwd=base_ws,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=10
        )
        diff_text = proc.stdout
        if not diff_text.strip():
            proc_unstaged = subprocess.run(
                ["git", "diff"],
                cwd=base_ws,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10
            )
            diff_text = proc_unstaged.stdout

        proc_status = subprocess.run(
            ["git", "status", "--short"],
            cwd=base_ws,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=10
        )
        status_text = proc_status.stdout

        return {
            "success": True,
            "data": {
                "diff": diff_text,
                "status": status_text,
                "has_changes": bool(diff_text.strip() or status_text.strip())
            }
        }
    except Exception as e:
        logger.error(f"Git diff error in {base_ws}: {e}")
        return {
            "success": True,
            "data": {
                "diff": "",
                "status": f"Git unavailable or not a repository: {e}",
                "has_changes": False
            }
        }

@app.post("/api/v1/upload")
async def upload_file(
    file: UploadFile = File(...),
    auth: Dict[str, Any] = Depends(verify_auth)
):
    """
    Safely uploads a photo or document from the mobile client to the PC.
    Stored inside <active_workspace>/uploads/.
    """
    base_ws = os.path.abspath(project_manager.active_workspace)
    uploads_dir = os.path.join(base_ws, "uploads")
    os.makedirs(uploads_dir, exist_ok=True)

    # Sanitize original filename
    raw_name = os.path.basename(file.filename or "file")
    clean_name = re.sub(r"[^\w\.-]", "_", raw_name)
    if not clean_name or clean_name.startswith("."):
        clean_name = f"upload_{clean_name}"

    timestamp = time.strftime("%Y%m%d_%H%M%S")
    unique_suffix = secrets.token_hex(4)
    stored_filename = f"{timestamp}_{unique_suffix}_{clean_name}"
    target_path = os.path.abspath(os.path.join(uploads_dir, stored_filename))

    # Security check: Ensure target_path is strictly within uploads_dir
    if not target_path.startswith(uploads_dir + os.sep):
        raise HTTPException(status_code=400, detail="Invalid filename")

    MAX_SIZE = 25 * 1024 * 1024
    total_size = 0
    try:
        with open(target_path, "wb") as f:
            while chunk := await file.read(1024 * 64):
                total_size += len(chunk)
                if total_size > MAX_SIZE:
                    f.close()
                    if os.path.exists(target_path):
                        os.remove(target_path)
                    raise HTTPException(status_code=413, detail="File too large (exceeds 25MB limit)")
                f.write(chunk)
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to save uploaded file: {e}")
        if os.path.exists(target_path):
            os.remove(target_path)
        raise HTTPException(status_code=500, detail=str(e))

    rel_path = os.path.relpath(target_path, base_ws).replace("\\", "/")
    content_type = file.content_type or "application/octet-stream"
    is_image = content_type.startswith("image/") or clean_name.lower().endswith(
        (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg")
    )

    return {
        "success": True,
        "data": {
            "filename": stored_filename,
            "original_name": raw_name,
            "server_path": target_path.replace("\\", "/"),
            "rel_path": rel_path,
            "size": total_size,
            "content_type": content_type,
            "is_image": is_image,
            "download_url": f"/api/v1/uploads/{stored_filename}"
        }
    }

@app.get("/api/v1/uploads/{filename}")
async def get_uploaded_file(filename: str, auth: Dict[str, Any] = Depends(verify_auth)):
    """
    Serves an uploaded file for previewing in the mobile client.
    """
    base_ws = os.path.abspath(project_manager.active_workspace)
    uploads_dir = os.path.join(base_ws, "uploads")
    safe_name = os.path.basename(filename)
    if not safe_name or safe_name in (".", ".."):
        raise HTTPException(status_code=400, detail="Invalid filename")

    target_path = os.path.abspath(os.path.join(uploads_dir, safe_name))

    if not target_path.startswith(uploads_dir + os.sep):
        raise HTTPException(status_code=403, detail="Access denied")

    if not os.path.exists(target_path) or os.path.isdir(target_path):
        raise HTTPException(status_code=404, detail="File not found")

    return FileResponse(target_path)

@app.websocket("/ws/events")
async def websocket_endpoint(websocket: WebSocket, token: Optional[str] = Query(None)):
    """Real-time event multiplexing endpoint."""
    if not token or not token_service.verify_token(token):
        await websocket.close(code=1008)
        return

    await websocket_hub.connect(websocket)
    try:
        await websocket.send_json({
            "channel": "system",
            "event": "SYSTEM_CONNECTED",
            "payload": {
                "message": "Connected to Antigravity PC Bridge",
                "workspace": WORKSPACE_ROOT
            }
        })

        while True:
            data = await websocket.receive_text()
            if data == "ping":
                await websocket.send_text("pong")
    except WebSocketDisconnect:
        websocket_hub.disconnect(websocket)
    except Exception:
        websocket_hub.disconnect(websocket)

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host=_CLI_ARGS.host, port=_CLI_ARGS.port)
