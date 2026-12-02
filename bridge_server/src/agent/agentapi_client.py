import os
import sys
import glob
import json
import shutil
import socket
import logging
import subprocess
import urllib.request
from typing import List, Dict, Any, Optional

logger = logging.getLogger("antigravity.agentapi")

STRIPPED_SESSION_ENV_VARS = (
    "ANTIGRAVITY_PROJECT_ID",
    "ANTIGRAVITY_CONVERSATION_ID",
    "ANTIGRAVITY_SOURCE_METADATA",
    "ANTIGRAVITY_TRAJECTORY_ID",
)

def is_port_alive(address: str, timeout: float = 0.3) -> bool:
    """Verifies whether the host:port TCP endpoint is currently active and reachable."""
    try:
        clean = address.replace("http://", "").replace("https://", "").strip().rstrip("/").split("/")[0]
        parts = clean.split(":")
        host = parts[0] if parts[0] else "127.0.0.1"
        if host.lower() == "localhost":
            host = "127.0.0.1"
        port = int(parts[1]) if len(parts) > 1 else 80
        s = socket.create_connection((host, port), timeout=timeout)
        s.close()
        return True
    except Exception:
        return False

def get_antigravity_env(verify_alive: bool = True) -> Dict[str, str]:
    """
    Constructs an environment dictionary with required ANTIGRAVITY_* variables.
    Verifies that the configured ANTIGRAVITY_LS_ADDRESS is responsive.
    If missing or unresponsive (e.g. after Language Server / IDE restart), auto-discovers
    and updates to the latest active daemon hub file.
    """
    env = os.environ.copy()
    current_addr = env.get("ANTIGRAVITY_LS_ADDRESS")
    current_csrf = env.get("ANTIGRAVITY_CSRF_TOKEN")
    addr_alive = bool(current_addr and is_port_alive(current_addr)) if verify_alive else bool(current_addr)

    # If missing or dead LS address, or missing CSRF token, discover from active daemon hub files
    found_hub = False
    if not addr_alive or not current_csrf:
        gemini_dirs = [
            os.path.expanduser(os.path.join("~", ".gemini", "antigravity")),
            os.path.expanduser(os.path.join("~", ".gemini", "antigravity-cli")),
        ]
        for gemini_dir in gemini_dirs:
            daemon_dir = os.path.join(gemini_dir, "daemon")
            if not os.path.exists(daemon_dir):
                continue
            hub_files = sorted(
                glob.glob(os.path.join(daemon_dir, "hub_*.json")),
                key=os.path.getmtime,
                reverse=True
            )
            for hf in hub_files:
                try:
                    with open(hf, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    http_port = data.get("httpPort")
                    csrf = data.get("csrfToken")
                    if http_port and csrf:
                        candidate_addr = f"localhost:{http_port}"
                        if not verify_alive or is_port_alive(candidate_addr):
                            env["ANTIGRAVITY_LS_ADDRESS"] = candidate_addr
                            env["ANTIGRAVITY_CSRF_TOKEN"] = str(csrf)
                            os.environ["ANTIGRAVITY_LS_ADDRESS"] = candidate_addr
                            os.environ["ANTIGRAVITY_CSRF_TOKEN"] = str(csrf)
                            if not env.get("ANTIGRAVITY_APP_DATA_DIR"):
                                env["ANTIGRAVITY_APP_DATA_DIR"] = gemini_dir.replace("\\", "/")
                            logger.info("Auto-discovered active Antigravity Language Server on %s", candidate_addr)
                            found_hub = True
                            break
                except Exception as ex:
                    logger.debug("Failed reading hub file %s: %s", hf, ex)
            if found_hub:
                break

    # If no active hub was found to replace, preserve existing configuration
    if not found_hub:
        if current_addr and not env.get("ANTIGRAVITY_LS_ADDRESS"):
            env["ANTIGRAVITY_LS_ADDRESS"] = current_addr
        if current_csrf and not env.get("ANTIGRAVITY_CSRF_TOKEN"):
            env["ANTIGRAVITY_CSRF_TOKEN"] = current_csrf

    # Ensure ANTIGRAVITY_AGENTAPI_EXE is configured if a Language Server binary exists
    if not env.get("ANTIGRAVITY_AGENTAPI_EXE"):
        discovered_ls = _discover_language_server_exe()
        if discovered_ls:
            env["ANTIGRAVITY_AGENTAPI_EXE"] = discovered_ls

    # Strip caller project/session specific variables to prevent PermissionDenied errors
    # when dispatching messages across different projects/conversations.
    for key in STRIPPED_SESSION_ENV_VARS:
        env.pop(key, None)

    return env


def _discover_language_server_exe() -> Optional[str]:
    """Finds Antigravity Language Server executable across Windows and Linux installations."""
    if sys.platform == "win32":
        local_app_data = os.environ.get("LOCALAPPDATA")
        if local_app_data:
            candidate = os.path.join(local_app_data, "Programs", "antigravity", "resources", "bin", "language_server.exe")
            if os.path.exists(candidate):
                return candidate
        return None

    linux_globs = [
        "/usr/share/antigravity/resources/bin/language_server*",
        "/usr/share/antigravity/resources/app/extensions/antigravity/bin/language_server*",
        "/opt/antigravity/resources/bin/language_server*",
        "/opt/antigravity/resources/app/extensions/antigravity/bin/language_server*",
        os.path.expanduser("~/.local/share/antigravity/resources/bin/language_server*"),
        os.path.expanduser("~/.antigravity-server/bin/*/bin/language_server*"),
        os.path.expanduser("~/.antigravity-server/bin/*/extensions/antigravity/bin/language_server*"),
        os.path.expanduser("~/.antigravity/extensions/*/bin/language_server*"),
    ]
    for pattern in linux_globs:
        matches = sorted(glob.glob(pattern), key=os.path.getmtime, reverse=True)
        for match in matches:
            if os.path.isfile(match) and os.access(match, os.X_OK):
                return match

    for name in ("language_server", "language_server_linux_x64", "language_server_linux_arm64"):
        resolved = shutil.which(name)
        if resolved and os.path.exists(resolved):
            return resolved
    return None


def find_agy_cli() -> Optional[str]:
    """Finds standalone Antigravity CLI ('agy') if installed on the system."""
    env_agy = os.environ.get("ANTIGRAVITY_CLI_EXE")
    if env_agy and os.path.exists(env_agy) and os.access(env_agy, os.X_OK):
        return env_agy
    for name in ("agy", "antigravity-cli"):
        found = shutil.which(name)
        if found and os.path.exists(found):
            return found
    for candidate in (
        os.path.expanduser("~/.local/bin/agy"),
        os.path.expanduser("~/.gemini/antigravity-cli/bin/agy"),
        "/usr/local/bin/agy",
    ):
        if os.path.exists(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


def find_antigravity_ide_exe() -> Optional[str]:
    """Finds the Antigravity IDE desktop executable if available."""
    env_ide = os.environ.get("ANTIGRAVITY_IDE_EXE")
    if env_ide and os.path.exists(env_ide):
        return env_ide

    if sys.platform == "win32":
        local_app_data = os.environ.get("LOCALAPPDATA")
        if local_app_data:
            candidate = os.path.join(local_app_data, "Programs", "antigravity", "Antigravity.exe")
            if os.path.exists(candidate):
                return candidate
        return shutil.which("antigravity")

    for name in ("antigravity", "antigravity-ide"):
        found = shutil.which(name)
        if found and os.path.exists(found):
            return found
    return None


def launch_antigravity_workspace(workspace_path: str) -> bool:
    """Opens workspace_path in the Antigravity desktop IDE in a detached process."""
    if not workspace_path or not os.path.isdir(workspace_path):
        return False
    exe = find_antigravity_ide_exe()
    if not exe:
        return False

    popen_kwargs: Dict[str, Any] = {
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
    }
    if sys.platform == "win32":
        flags = getattr(subprocess, "DETACHED_PROCESS", 0) | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
        if flags:
            popen_kwargs["creationflags"] = flags
    else:
        popen_kwargs["start_new_session"] = True

    try:
        subprocess.Popen([exe, os.path.abspath(workspace_path)], **popen_kwargs)
        return True
    except Exception as ex:
        logger.warning("Failed launching Antigravity IDE for %s: %s", workspace_path, ex)
        return False


def find_agentapi_cmd(custom_path: Optional[str] = None) -> List[str]:
    """
    Finds the executable command array to invoke Antigravity Agent API.
    Prefers invoking language_server directly with 'agentapi' subcommand,
    falling back to agentapi.bat / agentapi shell script or PATH.
    """
    if custom_path and os.path.exists(custom_path):
        return [custom_path]

    # 1. Environment variable override
    env_exe = os.environ.get("ANTIGRAVITY_AGENTAPI_EXE")
    if env_exe and os.path.exists(env_exe):
        return [env_exe, "agentapi"]

    # 2. Check OS-specific Antigravity Language Server binary
    discovered_ls = _discover_language_server_exe()
    if discovered_ls:
        return [discovered_ls, "agentapi"]

    # 3. Check ~/.gemini/antigravity/bin
    gemini_bin = os.path.expanduser(os.path.join("~", ".gemini", "antigravity", "bin"))
    if sys.platform == "win32":
        bat = os.path.join(gemini_bin, "agentapi.bat")
        if os.path.exists(bat):
            return [bat]
    else:
        sh = os.path.join(gemini_bin, "agentapi")
        if os.path.exists(sh):
            return [sh]

    # 4. Fallback to command on PATH
    return ["agentapi"]

class AgentApiClient:
    """
    Communicates with the Antigravity Agent API to dispatch messages,
    create conversations, and query active agent metadata.
    """

    def __init__(self, cmd_override: Optional[List[str]] = None):
        self.cmd = cmd_override or find_agentapi_cmd()

    def get_env(self) -> Dict[str, str]:
        """Returns environment variables with auto-detected Language Server config."""
        return get_antigravity_env()

    def _run_cli(
        self,
        args: List[str],
        timeout: float,
        parse_json: bool = True,
        env_overrides: Optional[Dict[str, str]] = None,
        cwd: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Executes an agentapi CLI command with isolated env and unified error handling."""
        exec_env = get_antigravity_env()
        if env_overrides:
            exec_env.update(env_overrides)
        run_kwargs: Dict[str, Any] = {
            "capture_output": True,
            "text": True,
            "timeout": timeout,
            "env": exec_env,
        }
        if cwd and os.path.isdir(cwd):
            run_kwargs["cwd"] = cwd
        if sys.platform == "win32":
            create_no_window = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            if create_no_window:
                run_kwargs["creationflags"] = create_no_window

        try:
            res = subprocess.run(args, **run_kwargs)
            if res.returncode != 0:
                err = res.stderr.strip() or res.stdout.strip() or f"Process exited with code {res.returncode}"
                return {"success": False, "error": err}
            out = (res.stdout or "").strip()
            data: Any = {}
            if parse_json and out:
                try:
                    data = json.loads(out)
                except json.JSONDecodeError as err:
                    return {"success": False, "error": f"Invalid JSON response: {err}", "stdout": out}
            return {"success": True, "stdout": out, "data": data}
        except subprocess.TimeoutExpired:
            return {"success": False, "error": f"agentapi timed out after {timeout}s"}
        except Exception as e:
            logger.exception("Exception executing agentapi CLI")
            return {"success": False, "error": str(e)}

    def is_available(self, timeout: float = 10.0) -> bool:
        """Checks if the Agent API CLI or standalone Antigravity CLI can be invoked."""
        res = self._run_cli(self.cmd + ["--help"], timeout=timeout, parse_json=False)
        if res.get("success", False):
            return True
        return find_agy_cli() is not None

    def run_agy_prompt(self, prompt: str, workspace: Optional[str] = None, timeout: float = 120.0) -> Dict[str, Any]:
        """Executes a non-interactive prompt via standalone Antigravity CLI ('agy -p')."""
        agy_bin = find_agy_cli()
        if not agy_bin:
            return {"success": False, "error": "Antigravity CLI ('agy') tidak ditemukan"}
        run_kwargs: Dict[str, Any] = {
            "capture_output": True,
            "text": True,
            "timeout": timeout,
        }
        if workspace and os.path.isdir(workspace):
            run_kwargs["cwd"] = workspace
        try:
            res = subprocess.run([agy_bin, "-p", prompt], **run_kwargs)
            output = (res.stdout or "").strip()
            err = (res.stderr or "").strip()
            if res.returncode != 0:
                return {"success": False, "error": err or output or f"agy exited with code {res.returncode}"}
            return {"success": True, "output": output or "(Selesai tanpa output)"}
        except subprocess.TimeoutExpired:
            return {"success": False, "error": f"Antigravity CLI timed out after {timeout}s"}
        except Exception as ex:
            return {"success": False, "error": str(ex)}

    def send_message(
        self,
        recipient_id: str,
        content: str,
        title: Optional[str] = None,
        timeout: float = 60.0,
        project_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        Sends a message into an Antigravity conversation.
        Optionally accepts project_id to align source project_id with target project_id.
        """
        args = list(self.cmd) + ["send-message"]
        if title:
            args.append(f"--title={title}")
        args.extend([recipient_id, content])

        env_overrides = {"ANTIGRAVITY_PROJECT_ID": project_id} if project_id else None
        result = self._run_cli(args, timeout=timeout, env_overrides=env_overrides)
        if not result["success"]:
            logger.error("Failed to send message via agentapi: %s", result["error"])
            return {"success": False, "error": result["error"]}

        return {
            "success": True,
            "recipient_id": recipient_id,
            "data": result["data"],
        }

    def new_conversation(
        self,
        prompt: str,
        model: str = "flash",
        title: Optional[str] = None,
        timeout: float = 60.0,
        project_id: Optional[str] = None,
        cwd: Optional[str] = None,
    ) -> Dict[str, Any]:
        """
        Starts a new Antigravity agent conversation.
        Optionally accepts project_id to pin the new conversation to the target workspace project.
        """
        args = list(self.cmd) + ["new-conversation", f"--model={model}"]
        if title:
            args.append(f"--title={title}")
        args.append(prompt)

        env_overrides = {"ANTIGRAVITY_PROJECT_ID": project_id} if project_id else None
        result = self._run_cli(args, timeout=timeout, env_overrides=env_overrides, cwd=cwd)
        if not result["success"]:
            return {"success": False, "error": result["error"]}

        parsed = result["data"]
        cid = None
        if isinstance(parsed, dict):
            if parsed.get("error"):
                return {"success": False, "error": str(parsed["error"]), "data": parsed}
            resp = parsed.get("response")
            if isinstance(resp, dict):
                nc = resp.get("newConversation") or resp.get("new_conversation")
                if isinstance(nc, dict):
                    cid = nc.get("conversationId") or nc.get("conversation_id")
                if not cid:
                    cid = resp.get("conversationId") or resp.get("conversation_id")
            if not cid:
                cid = parsed.get("conversationId") or parsed.get("conversation_id")

        return {
            "success": True,
            "conversation_id": cid,
            "data": parsed,
        }

    def get_conversation_metadata(self, conversation_id: str, timeout: float = 20.0) -> Dict[str, Any]:
        """
        Retrieves metadata for an Antigravity conversation.
        """
        args = list(self.cmd) + ["get-conversation-metadata", conversation_id]
        result = self._run_cli(args, timeout=timeout)
        if not result["success"]:
            return {"success": False, "error": result["error"]}
        return {"success": True, "data": result["data"]}

    def handle_cascade_user_interaction(
        self,
        conversation_id: str,
        interaction: Dict[str, Any],
        timeout: float = 10.0
    ) -> Dict[str, Any]:
        """
        Directly fulfills a pending user interaction (like ask_question dialog or approval)
        in the Antigravity Language Server via ConnectRPC.
        This closes the modal dialog on the Desktop IDE immediately.
        """
        env = get_antigravity_env()
        addr = env.get("ANTIGRAVITY_LS_ADDRESS")
        csrf = env.get("ANTIGRAVITY_CSRF_TOKEN")
        if not addr or not csrf:
            return {"success": False, "error": "Antigravity Language Server address or CSRF token not found"}

        host = addr if "://" in addr else f"http://{addr}"
        url = f"{host}/exa.language_server_pb.LanguageServerService/HandleCascadeUserInteraction"

        payload = {
            "cascadeId": conversation_id,
            "interaction": interaction
        }

        try:
            req = urllib.request.Request(
                url,
                data=json.dumps(payload).encode("utf-8"),
                headers={
                    "Content-Type": "application/json",
                    "Connect-Protocol-Version": "1",
                    "x-codeium-csrf-token": csrf
                }
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = resp.read().decode("utf-8")
                return {"success": True, "data": json.loads(data) if data else {}}
        except urllib.error.HTTPError as e:
            err_msg = e.read().decode("utf-8", errors="ignore")
            logger.warning("HandleCascadeUserInteraction HTTP error: %s - %s", e.code, err_msg)
            return {"success": False, "error": f"HTTP {e.code}: {err_msg}", "status_code": e.code}
        except Exception as ex:
            logger.exception("Failed to dispatch HandleCascadeUserInteraction")
            return {"success": False, "error": str(ex)}

    def get_cascade_trajectory(
        self,
        conversation_id: str,
        timeout: float = 5.0
    ) -> Dict[str, Any]:
        """Fetches the live trajectory metadata and steps for a conversation from Language Server."""
        env = get_antigravity_env()
        addr = env.get("ANTIGRAVITY_LS_ADDRESS")
        csrf = env.get("ANTIGRAVITY_CSRF_TOKEN")
        if not addr or not csrf:
            return {"success": False, "error": "Antigravity Language Server address or CSRF token not found"}

        host = addr if "://" in addr else f"http://{addr}"
        url = f"{host}/exa.language_server_pb.LanguageServerService/GetCascadeTrajectory"
        payload = {"cascadeId": conversation_id}

        try:
            req = urllib.request.Request(
                url,
                data=json.dumps(payload).encode("utf-8"),
                headers={
                    "Content-Type": "application/json",
                    "Connect-Protocol-Version": "1",
                    "x-codeium-csrf-token": csrf,
                }
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = resp.read().decode("utf-8")
                return {"success": True, "data": json.loads(data) if data else {}}
        except Exception as ex:
            logger.debug("GetCascadeTrajectory failed for %s: %s", conversation_id, ex)
            return {"success": False, "error": str(ex)}

    def resolve_ask_question_target(
        self,
        conversation_id: str,
        hint_step_index: Optional[int] = None,
        question_texts: Optional[List[str]] = None,
    ) -> Dict[str, Any]:
        """
        Resolves the authoritative trajectoryId, waiting ask_question stepIndex,
        and AskQuestionOption entries from the live Antigravity Language Server trajectory.
        """
        traj_res = self.get_cascade_trajectory(conversation_id)
        if not traj_res.get("success"):
            return {"trajectory_id": None, "step_index": hint_step_index, "step_status": None, "questions": None}

        trajectory = (traj_res.get("data") or {}).get("trajectory") or {}
        trajectory_id = trajectory.get("trajectoryId")
        steps = trajectory.get("steps") or []

        def _extract_questions(step: Dict[str, Any]) -> List[Dict[str, Any]]:
            aq = step.get("askQuestion") or {}
            if isinstance(aq.get("questions"), list) and aq["questions"]:
                return aq["questions"]
            args_json = ((step.get("metadata") or {}).get("toolCall") or {}).get("argumentsJson")
            if isinstance(args_json, str) and args_json.strip():
                try:
                    parsed = json.loads(args_json)
                    if isinstance(parsed.get("questions"), list):
                        return parsed["questions"]
                except Exception:
                    pass
            return []

        want_q = next((q.strip() for q in (question_texts or []) if q and q.strip()), "")
        ask_candidates = [
            (i, step)
            for i, step in enumerate(steps)
            if isinstance(step, dict) and step.get("type") == "CORTEX_STEP_TYPE_ASK_QUESTION"
        ]

        chosen_idx = hint_step_index
        chosen_step: Optional[Dict[str, Any]] = None

        waiting = [(i, s) for i, s in ask_candidates if s.get("status") == "CORTEX_STEP_STATUS_WAITING"]
        pool = waiting or ask_candidates
        if pool:
            if want_q:
                q_matches = [
                    (i, s) for i, s in pool
                    if any((q.get("question") or "").strip() == want_q for q in _extract_questions(s))
                ]
                if q_matches:
                    pool = q_matches
            if hint_step_index is not None:
                chosen_idx, chosen_step = min(pool, key=lambda pair: abs(pair[0] - hint_step_index))
            else:
                chosen_idx, chosen_step = pool[-1]

        return {
            "trajectory_id": trajectory_id,
            "step_index": chosen_idx,
            "step_status": chosen_step.get("status") if chosen_step else None,
            "questions": _extract_questions(chosen_step) if chosen_step else None,
        }


def build_ask_question_proto_responses(
    answers: List[Dict[str, Any]],
    official_questions: Optional[List[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """
    Normalizes ask_question answers into exa.cortex_pb.AskQuestionEntry JSON dicts
    with AskQuestionOption objects ({id, text}) and numeric option IDs.
    """
    proto_responses: List[Dict[str, Any]] = []
    official_list = official_questions or []

    for idx, item in enumerate(answers):
        official_q = official_list[idx] if idx < len(official_list) and isinstance(official_list[idx], dict) else {}
        raw_opts = official_q.get("options") if official_q.get("options") else (item.get("options") or [])

        normalized_opts: List[Dict[str, str]] = []
        for opt_idx, opt in enumerate(raw_opts):
            if isinstance(opt, dict):
                opt_id = str(opt.get("id") or (opt_idx + 1))
                opt_text = str(opt.get("text") or opt.get("label") or opt_id)
            else:
                opt_id = str(opt_idx + 1)
                opt_text = str(opt)
            normalized_opts.append({"id": opt_id, "text": opt_text})

        id_set = {o["id"] for o in normalized_opts}
        text_to_id = {o["text"]: o["id"] for o in normalized_opts}

        mapped_ids: List[str] = []
        write_in = str(item.get("write_in_response") or "")
        for sel in (item.get("selected_option_ids") or []):
            sel_str = str(sel)
            if sel_str in id_set:
                mapped_ids.append(sel_str)
            elif sel_str in text_to_id:
                mapped_ids.append(text_to_id[sel_str])
            elif not write_in:
                write_in = sel_str

        entry: Dict[str, Any] = {
            "question": str(item.get("question") or official_q.get("question") or ""),
            "options": normalized_opts,
            "isMultiSelect": bool(item.get("is_multi_select", official_q.get("isMultiSelect", False))),
            "selectedOptionIds": mapped_ids,
            "writeInResponse": write_in,
            "skipped": bool(item.get("skipped", False)),
        }
        proto_responses.append(entry)

    return proto_responses
