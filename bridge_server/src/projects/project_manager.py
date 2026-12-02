import os
import sys
import json
import sqlite3
import string
import urllib.parse
import re
import logging
from datetime import datetime, timedelta, timezone
from typing import List, Dict, Any, Optional

logger = logging.getLogger("antigravity.projects")
WIB_TZ = timezone(timedelta(hours=7))
_INVALID_PROJECT_CHARS_RE = re.compile(r'[<>:"/\\|?*\x00-\x1f]')


def _is_windows_path(path: str) -> bool:
    if not path:
        return sys.platform == "win32"
    if re.match(r"^[A-Za-z]:[/\\]", path):
        return True
    if "\\" in path and not path.startswith("/"):
        return True
    return sys.platform == "win32" and not path.startswith("/")


def _canonical_path(path: str) -> str:
    if not path:
        return ""
    if _is_windows_path(path):
        clean = path.replace("/", "\\")
        if re.match(r"^[A-Za-z]:\\?$", clean):
            return clean[:2] + "\\"
        return clean.rstrip("\\")
    clean = path.replace("\\", "/")
    if clean == "/":
        return "/"
    return clean.rstrip("/")


def _path_key(path: str) -> str:
    canon = _canonical_path(path)
    return canon.lower() if _is_windows_path(canon) else canon


def _path_basename(path: str) -> str:
    canon = _canonical_path(path)
    if not canon:
        return "Workspace"
    sep = "\\" if _is_windows_path(canon) else "/"
    trimmed = canon.rstrip(sep)
    if not trimmed:
        return canon
    idx = trimmed.rfind(sep)
    return trimmed[idx + 1:] if idx >= 0 else trimmed

def format_timestamp_wib(raw_ts: str) -> str:
    """Converts ISO UTC/offset timestamp strings to explicit WIB (+07:00) ISO format."""
    if not raw_ts or not isinstance(raw_ts, str):
        return raw_ts
    cleaned = raw_ts.strip()
    if not cleaned:
        return raw_ts
    try:
        iso = cleaned[:-1] + "+00:00" if cleaned.endswith("Z") else cleaned
        dt = datetime.fromisoformat(iso)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(WIB_TZ).isoformat()
    except Exception:
        return raw_ts

class ProjectManager:
    """
    Discovers, queries, and manages Antigravity projects and conversation histories
    stored in the local Antigravity application directory.
    """

    def __init__(self, app_data_dir: Optional[str] = None, initial_workspace: Optional[str] = None):
        if app_data_dir is None:
            self.app_data_dir = os.path.expanduser(r"~/.gemini/antigravity")
        else:
            self.app_data_dir = app_data_dir

        self.db_path = os.path.join(self.app_data_dir, "conversation_summaries.db")
        self.brain_dir = os.path.join(self.app_data_dir, "brain")
        self.custom_projects_path = os.path.join(self.app_data_dir, "remote_projects.json")
        self.active_workspace = initial_workspace or os.getcwd()

    def _load_custom_projects(self) -> List[str]:
        """Loads manually opened or created workspace paths saved by Mobile Remote."""
        if not os.path.exists(self.custom_projects_path):
            return []
        try:
            with open(self.custom_projects_path, "r", encoding="utf-8") as f:
                raw = json.load(f)
            if not isinstance(raw, list):
                return []
            seen = set()
            result: List[str] = []
            for item in raw:
                if not isinstance(item, str):
                    continue
                canon = _canonical_path(os.path.abspath(os.path.expanduser(item.strip())))
                key = _path_key(canon)
                if canon and key not in seen and os.path.isdir(canon):
                    seen.add(key)
                    result.append(canon)
            return result
        except Exception:
            return []

    def _save_custom_project(self, path: str) -> None:
        """Persists a workspace directory path into remote_projects.json."""
        canon = _canonical_path(os.path.abspath(os.path.expanduser(path.strip())))
        if not canon:
            return
        existing = self._load_custom_projects()
        target_key = _path_key(canon)
        filtered = [p for p in existing if _path_key(p) != target_key]
        updated = [canon, *filtered]
        try:
            os.makedirs(os.path.dirname(self.custom_projects_path), exist_ok=True)
            with open(self.custom_projects_path, "w", encoding="utf-8") as f:
                json.dump(updated, f, indent=2)
        except Exception as e:
            logger.warning("Failed to persist custom project path %s: %s", canon, e)

    def _make_project_entry(self, path: str, norm_active: str) -> Dict[str, Any]:
        canon = _canonical_path(path)
        key = _path_key(canon)
        return {
            "id": key or "current",
            "name": _path_basename(canon),
            "path": canon or path,
            "conversation_count": 0,
            "latest_modified": "",
            "is_active": (key == norm_active),
            "conversations": [],
        }

    def _normalize_workspace_uri(self, raw_uri: str) -> str:
        """Decodes file:/// URI to normalized local file path on Windows or Linux."""
        try:
            if raw_uri.startswith("[") and raw_uri.endswith("]"):
                parsed = json.loads(raw_uri)
                raw_uri = parsed[0] if parsed else ""
        except Exception:
            pass

        unquoted = urllib.parse.unquote(raw_uri or "").strip()
        if not unquoted:
            return ""
        # Strip file:// scheme while preserving POSIX leading '/'
        if unquoted.startswith("file://"):
            path = unquoted[len("file://"):]
            path = re.sub(r"^/+", "/", path)
            # Handle file:///D:/Project -> /D:/Project -> D:/Project
            if re.match(r"^/[A-Za-z]:[/\\]", path):
                path = path[1:]
        else:
            path = unquoted
        return _canonical_path(path)

    def list_projects(self) -> List[Dict[str, Any]]:
        """
        Returns all unique projects (workspaces) discovered from Antigravity summaries
        plus custom opened/created workspaces saved in remote_projects.json.
        """
        projects_map: Dict[str, Dict[str, Any]] = {}
        norm_active = _path_key(self.active_workspace)

        # Always ensure active workspace and custom projects are registered
        projects_map[norm_active] = self._make_project_entry(
            self.active_workspace,
            norm_active,
        )
        for custom_path in self._load_custom_projects():
            ckey = _path_key(custom_path)
            if ckey not in projects_map:
                projects_map[ckey] = self._make_project_entry(custom_path, norm_active)

        if not os.path.exists(self.db_path):
            return sorted(
                projects_map.values(),
                key=lambda p: (1 if p["is_active"] else 0, p["name"].lower()),
                reverse=True,
            )

        try:
            conn = sqlite3.connect(self.db_path)
            cursor = conn.cursor()
            cursor.execute("""
                SELECT conversation_id, title, preview, step_count, last_modified_time, workspace_uris 
                FROM conversation_summaries 
                ORDER BY last_modified_time DESC
            """)
            rows = cursor.fetchall()
            conn.close()
        except Exception:
            rows = []

        for cid, title, prev, steps, mtime, uris_raw in rows:
            # Filter out subagents and empty sessions
            clean_title = (title or "").strip()
            if not clean_title:
                continue

            clean_path = self._normalize_workspace_uri(uris_raw)
            if not clean_path or not os.path.exists(clean_path):
                continue

            path_key = _path_key(clean_path)

            if path_key not in projects_map:
                projects_map[path_key] = self._make_project_entry(clean_path, norm_active)

            proj = projects_map[path_key]
            proj["conversation_count"] += 1
            if not proj["latest_modified"] or mtime > proj["latest_modified"]:
                proj["latest_modified"] = mtime

            # Keep top 10 conversations per project for quick display
            if len(proj["conversations"]) < 10:
                proj["conversations"].append({
                    "id": cid,
                    "title": clean_title,
                    "preview": (prev or "")[:120],
                    "steps": steps,
                    "last_modified": mtime
                })

        # Sort projects by most recently active
        sorted_projects = sorted(
            projects_map.values(),
            key=lambda p: (1 if p["is_active"] else 0, p["latest_modified"] or ""),
            reverse=True
        )
        return sorted_projects

    def list_conversations(self, workspace_path: Optional[str] = None) -> List[Dict[str, Any]]:
        """
        Returns all conversations for a specific workspace or all workspaces.
        Filters out internal subagent sessions with empty titles.
        """
        if not os.path.exists(self.db_path):
            return []

        try:
            conn = sqlite3.connect(self.db_path)
            cursor = conn.cursor()
            cursor.execute("""
                SELECT conversation_id, title, preview, step_count, last_modified_time, workspace_uris, status 
                FROM conversation_summaries 
                ORDER BY last_modified_time DESC
            """)
            rows = cursor.fetchall()
            conn.close()
        except Exception:
            return []

        conversations = []
        target_norm = _path_key(workspace_path) if workspace_path else None

        for cid, title, prev, steps, mtime, uris_raw, status in rows:
            # Filter out subagents and unnamed sessions
            clean_title = (title or "").strip()
            if not clean_title:
                continue

            clean_path = self._normalize_workspace_uri(uris_raw)
            if target_norm and _path_key(clean_path) != target_norm:
                continue

            conversations.append({
                "id": cid,
                "title": clean_title,
                "preview": (prev or "")[:150],
                "steps": steps,
                "last_modified": mtime,
                "workspace": clean_path,
                "status": status
            })

        return conversations

    def delete_conversation(self, conversation_id: str) -> bool:
        """
        Permanently deletes a conversation from SQLite summary and removes its brain folder.
        """
        if not conversation_id:
            return False

        # 1. Delete record from conversation_summaries
        if os.path.exists(self.db_path):
            try:
                conn = sqlite3.connect(self.db_path)
                cursor = conn.cursor()
                cursor.execute(
                    "DELETE FROM conversation_summaries WHERE conversation_id = ?",
                    (conversation_id,)
                )
                conn.commit()
                conn.close()
                logger.info(f"Deleted conversation {conversation_id} from summaries DB.")
            except Exception as e:
                logger.error(f"Failed to delete conversation from DB: {e}")
                return False

        # 2. Clean up brain directory if present
        conv_dir = os.path.join(self.brain_dir, conversation_id)
        if os.path.exists(conv_dir):
            try:
                import shutil
                shutil.rmtree(conv_dir, ignore_errors=True)
                logger.info(f"Deleted conversation brain directory: {conv_dir}")
            except Exception as e:
                logger.error(f"Failed to remove conversation brain directory: {e}")

        return True

    def get_conversation_transcript(
        self,
        conversation_id: str,
        limit: Optional[int] = None,
    ) -> List[Dict[str, Any]]:
        """
        Reads and parses the transcript.jsonl for the given conversation ID.
        Returns a list of structured messages (optionally sliced to the last `limit` messages).
        """
        transcript_path = os.path.join(
            self.brain_dir,
            conversation_id,
            ".system_generated",
            "logs",
            "transcript.jsonl"
        )

        if not os.path.exists(transcript_path):
            return []

        messages = []
        current_tasks = []
        try:
            with open(transcript_path, "r", encoding="utf-8") as f:
                for idx, line in enumerate(f):
                    line_str = line.strip()
                    if not line_str:
                        continue
                    try:
                        step = json.loads(line_str)
                        stype = step.get("type")
                        created = format_timestamp_wib(step.get("created_at", ""))
                        content = step.get("content", "")

                        if stype == "USER_INPUT":
                            current_tasks = []
                            # Strip outer <USER_REQUEST> tags if present
                            clean_text = re.sub(r"</?USER_REQUEST>", "", content).strip()
                            # Clean metadata tags if present
                            clean_text = re.split(r"<ADDITIONAL_METADATA>", clean_text)[0].strip()
                            messages.append({
                                "id": f"{conversation_id}-{idx}",
                                "sender": "user",
                                "text": clean_text,
                                "timestamp": created,
                                "is_thinking": False,
                                "tasks": []
                            })
                        elif stype == "SYSTEM_MESSAGE":
                            # Check if this is a user message sent via agentapi send-message from mobile
                            if "[Message]" in content:
                                sender_match = re.search(r"sender=([^\s]+)", content)
                                sender_id = sender_match.group(1) if sender_match else ""
                                if "/task-" not in sender_id and "task-" not in sender_id:
                                    content_match = re.search(r"content=(.*?)(?:\n</SYSTEM_MESSAGE>|\Z)", content, re.DOTALL)
                                    if content_match:
                                        prompt_text = content_match.group(1).strip()
                                        if (prompt_text and 
                                            not prompt_text.startswith("Task id ") and 
                                            not prompt_text.startswith("Task ") and 
                                            not prompt_text.startswith("[Notice] ") and
                                            not prompt_text.startswith("# Comprehensive Code Review") and
                                            not prompt_text.startswith("# Architecture Specification")):
                                            current_tasks = []
                                            messages.append({
                                                "id": f"{conversation_id}-{idx}",
                                                "sender": "user",
                                                "text": prompt_text,
                                                "timestamp": created,
                                                "is_thinking": False,
                                                "tasks": []
                                            })
                        elif stype == "PLANNER_RESPONSE":
                            thinking = step.get("thinking", "")
                            tool_calls = step.get("tool_calls") or []
                            question_payload = None
                            for tc in tool_calls:
                                name = tc.get("name", "tool")
                                args = tc.get("args", {})
                                if name == "ask_question":
                                    raw_q = args.get("questions")
                                    if isinstance(raw_q, str):
                                        try:
                                            question_payload = json.loads(raw_q)
                                        except Exception:
                                            question_payload = [{"question": raw_q, "options": [], "is_multi_select": False}]
                                    elif isinstance(raw_q, list):
                                        question_payload = raw_q
                                summary = args.get("toolSummary") or args.get("Path") or args.get("CommandLine") or name
                                if isinstance(summary, str) and len(summary) > 80:
                                    summary = summary[:80] + "..."
                                task_text = str(summary)
                                if task_text not in current_tasks:
                                    current_tasks.append(task_text)

                            if content or question_payload:
                                msg_text = content
                                if not msg_text and question_payload:
                                    first_q = question_payload[0].get("question", "") if isinstance(question_payload[0], dict) else ""
                                    msg_text = first_q or "Pertanyaan dari Antigravity Agent"
                                messages.append({
                                    "id": f"{conversation_id}-{idx}",
                                    "step_index": step.get("step_index") if step.get("step_index") is not None else idx,
                                    "sender": "agent",
                                    "text": msg_text,
                                    "timestamp": created,
                                    "is_thinking": bool(thinking),
                                    "tasks": list(current_tasks),
                                    "questions": question_payload
                                })
                                current_tasks = []
                    except Exception:
                        continue
        except Exception:
            return []

        if limit is not None and limit > 0 and len(messages) > limit:
            return messages[-limit:]
        return messages

    def get_active_conversation_id(self, workspace_path: Optional[str] = None) -> Optional[str]:
        """
        Retrieves the most recent active conversation ID for the given workspace
        (or globally across the DB if none specified).
        """
        if not os.path.exists(self.db_path):
            return None

        try:
            conn = sqlite3.connect(self.db_path)
            cursor = conn.cursor()
            if workspace_path:
                norm_target = _path_key(workspace_path)
                cursor.execute("""
                    SELECT conversation_id, workspace_uris
                    FROM conversation_summaries
                    WHERE length(title) > 0
                    ORDER BY last_modified_time DESC
                """)
                rows = cursor.fetchall()
                conn.close()
                for cid, uris_raw in rows:
                    clean = _path_key(self._normalize_workspace_uri(uris_raw))
                    if clean == norm_target:
                        return cid
                return None
            else:
                cursor.execute("""
                    SELECT conversation_id
                    FROM conversation_summaries
                    WHERE length(title) > 0
                    ORDER BY last_modified_time DESC
                    LIMIT 1
                """)
                row = cursor.fetchone()
                conn.close()
                return row[0] if row else None
        except Exception:
            return None

    def get_project_id_for_conversation(self, conversation_id: str) -> Optional[str]:
        """
        Retrieves the exact project_id associated with a conversation from the summaries database.
        """
        if not os.path.exists(self.db_path):
            return None
        try:
            conn = sqlite3.connect(self.db_path)
            cursor = conn.cursor()
            cursor.execute(
                "SELECT project_id FROM conversation_summaries WHERE conversation_id = ?",
                (conversation_id,)
            )
            row = cursor.fetchone()
            conn.close()
            return row[0] if row and row[0] else None
        except Exception as e:
            logger.error("Failed to fetch project_id for %s: %s", conversation_id, e)
            return None

    def get_project_id_for_workspace(self, workspace_path: str) -> Optional[str]:
        """
        Retrieves the project_id associated with a workspace path from conversation_summaries.
        """
        if not workspace_path or not os.path.exists(self.db_path):
            return None
        try:
            norm_target = _path_key(workspace_path)
            conn = sqlite3.connect(self.db_path)
            cursor = conn.cursor()
            cursor.execute("""
                SELECT project_id, workspace_uris
                FROM conversation_summaries
                WHERE project_id IS NOT NULL AND length(project_id) > 0
                ORDER BY last_modified_time DESC
            """)
            rows = cursor.fetchall()
            conn.close()
            for pid, uris_raw in rows:
                clean = _path_key(self._normalize_workspace_uri(uris_raw))
                if clean == norm_target:
                    return pid
            return None
        except Exception as e:
            logger.error("Failed to fetch project_id for workspace %s: %s", workspace_path, e)
            return None

    def set_active_workspace(self, workspace_path: str) -> bool:
        """
        Updates the active workspace path.
        """
        if os.path.isdir(workspace_path):
            self.active_workspace = os.path.abspath(workspace_path)
            return True
        return False

    @staticmethod
    def validate_project_name(name: str) -> str:
        """Validates a new project folder name against path traversal and invalid chars."""
        clean = (name or "").strip()
        if not clean:
            raise ValueError("Nama project tidak boleh kosong")
        if len(clean) > 100:
            raise ValueError("Nama project maksimal 100 karakter")
        if clean in (".", "..") or clean.endswith("."):
            raise ValueError("Nama project tidak valid")
        if _INVALID_PROJECT_CHARS_RE.search(clean):
            raise ValueError("Nama project tidak boleh mengandung karakter khusus / \\ : * ? \" < > |")
        return clean

    def list_directories(self, path: Optional[str] = None, max_entries: int = 200) -> Dict[str, Any]:
        """Lists subdirectories inside `path` (or active workspace parent by default) for PC browsing."""
        raw_path = (path or "").strip()
        if raw_path:
            target = os.path.abspath(os.path.expanduser(raw_path))
            if not os.path.isdir(target):
                raise ValueError("Direktori tidak ditemukan di PC")
        else:
            active_abs = os.path.abspath(self.active_workspace)
            parent_of_active = os.path.dirname(active_abs)
            if parent_of_active and os.path.isdir(parent_of_active):
                target = parent_of_active
            elif os.path.isdir(active_abs):
                target = active_abs
            else:
                target = os.path.abspath(os.path.expanduser("~"))

        if sys.platform == "win32":
            roots = [
                f"{letter}:\\"
                for letter in string.ascii_uppercase
                if os.path.isdir(f"{letter}:\\")
            ]
        else:
            home_dir = os.path.abspath(os.path.expanduser("~"))
            roots = ["/", home_dir] if home_dir != "/" else ["/"]

        parent_dir = os.path.dirname(target)
        parent_path = parent_dir if parent_dir and parent_dir != target else ""

        directories: List[Dict[str, str]] = []
        try:
            with os.scandir(target) as it:
                for entry in it:
                    try:
                        if entry.is_dir():
                            directories.append({
                                "name": entry.name,
                                "path": os.path.abspath(entry.path),
                            })
                    except OSError:
                        continue
        except (PermissionError, OSError) as e:
            logger.warning("Failed listing directory %s: %s", target, e)

        directories.sort(key=lambda d: d["name"].lower())
        if max_entries > 0:
            directories = directories[:max_entries]

        return {
            "current_path": target,
            "parent_path": parent_path,
            "roots": roots,
            "directories": directories,
        }

    def open_project(self, path: str) -> Dict[str, Any]:
        """Opens an existing PC folder as the active workspace and registers it."""
        raw_path = (path or "").strip()
        if not raw_path:
            raise ValueError("Path project tidak boleh kosong")
        abs_path = os.path.abspath(os.path.expanduser(raw_path))
        if not os.path.isdir(abs_path):
            raise ValueError("Direktori project tidak ditemukan di PC")

        self._save_custom_project(abs_path)
        self.active_workspace = abs_path
        return {
            "id": _path_key(abs_path),
            "name": _path_basename(abs_path),
            "path": abs_path,
            "is_active": True,
        }

    def create_project(self, parent_dir: str, name: str) -> Dict[str, Any]:
        """Creates a new project directory under parent_dir, registers it, and sets it active."""
        clean_name = self.validate_project_name(name)
        raw_parent = (parent_dir or "").strip()
        if not raw_parent:
            raise ValueError("Folder induk tidak boleh kosong")
        parent_abs = os.path.abspath(os.path.expanduser(raw_parent))
        if not os.path.isdir(parent_abs):
            raise ValueError("Folder induk tidak ditemukan di PC")

        target_path = os.path.abspath(os.path.join(parent_abs, clean_name))
        if _path_key(os.path.dirname(target_path)) != _path_key(parent_abs):
            raise ValueError("Nama project tidak valid untuk lokasi tersebut")
        if os.path.exists(target_path):
            raise FileExistsError("Folder project sudah ada di lokasi tersebut")

        os.makedirs(target_path, exist_ok=False)
        self._save_custom_project(target_path)
        self.active_workspace = target_path
        return {
            "id": _path_key(target_path),
            "name": _path_basename(target_path),
            "path": target_path,
            "is_active": True,
        }
