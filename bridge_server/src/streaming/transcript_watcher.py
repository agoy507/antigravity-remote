import os
import json
import asyncio
import logging
from typing import Optional, Any

logger = logging.getLogger("antigravity.watcher")

class TranscriptWatcher:
    """
    Monitors the transcript.jsonl file of the active Antigravity conversation
    and streams live model responses and tool executions to connected mobile clients
    via WebSocket.
    """

    def __init__(self, brain_dir: str, websocket_hub: Any):
        self.brain_dir = brain_dir
        self.websocket_hub = websocket_hub
        self.current_conversation_id: Optional[str] = None
        self.current_offset: int = 0
        self.is_running: bool = False
        self._task: Optional[asyncio.Task] = None

    def _get_transcript_path(self, conversation_id: str) -> str:
        return os.path.join(
            self.brain_dir,
            conversation_id,
            ".system_generated",
            "logs",
            "transcript.jsonl"
        )

    def set_conversation(self, conversation_id: str, start_at_end: bool = True):
        """
        Switches the monitored conversation. If start_at_end is True,
        sets offset to current file size so only future events are streamed.
        """
        if self.current_conversation_id == conversation_id:
            return

        self.current_conversation_id = conversation_id
        path = self._get_transcript_path(conversation_id)
        if start_at_end and os.path.exists(path):
            try:
                self.current_offset = os.path.getsize(path)
            except Exception:
                self.current_offset = 0
        else:
            self.current_offset = 0

        logger.info("Watching transcript for conversation %s (offset: %d)", conversation_id, self.current_offset)

    async def poll_once(self):
        """
        Checks for new complete lines in transcript.jsonl and broadcasts them.
        Ensures partial writes are not consumed prematurely.
        """
        if not self.current_conversation_id:
            return

        path = self._get_transcript_path(self.current_conversation_id)
        if not os.path.exists(path):
            return

        try:
            file_size = os.path.getsize(path)
            if file_size < self.current_offset:
                # File was truncated or rotated
                self.current_offset = 0
            elif file_size == self.current_offset:
                return

            with open(path, "rb") as f:
                f.seek(self.current_offset)
                chunk = f.read()

            if not chunk:
                return

            last_newline = chunk.rfind(b"\n")
            if last_newline == -1:
                # Incomplete line still being written by Antigravity, wait for flush
                return

            # Only advance offset by complete lines
            consumed_bytes = last_newline + 1
            self.current_offset += consumed_bytes
            complete_text = chunk[:consumed_bytes].decode("utf-8", errors="replace")

            lines = complete_text.splitlines()
            for line in lines:
                line_str = line.strip()
                if not line_str:
                    continue
                try:
                    step = json.loads(line_str)
                    await self._process_step(step)
                except Exception as ex:
                    logger.debug("Error parsing transcript line: %s", ex)
        except Exception as e:
            logger.debug("Error polling transcript: %s", e)

    async def _process_step(self, step: dict):
        stype = step.get("type")
        source = step.get("source")

        if stype == "PLANNER_RESPONSE":
            content = step.get("content")
            if content:
                # Stream the agent's text response to the mobile client
                await self.websocket_hub.broadcast("agent", "AGENT_CHUNK", {
                    "chunk": content,
                    "conversation_id": self.current_conversation_id,
                    "step_index": step.get("step_index")
                })

            tool_calls = step.get("tool_calls") or []
            if content and not tool_calls:
                snippet = content.strip().split("\n")[0]
                if len(snippet) > 80:
                    snippet = snippet[:80] + "..."
                await self.websocket_hub.broadcast("agent", "TASK_COMPLETED", {
                    "message": snippet,
                    "conversation_id": self.current_conversation_id,
                    "step_index": step.get("step_index")
                })
            for tc in tool_calls:
                name = tc.get("name", "tool")
                args = tc.get("args", {})
                if name == "ask_question":
                    raw_q = args.get("questions")
                    parsed_q = []
                    if isinstance(raw_q, str):
                        try:
                            parsed_q = json.loads(raw_q)
                        except Exception:
                            parsed_q = [{"question": raw_q, "options": [], "is_multi_select": False}]
                    elif isinstance(raw_q, list):
                        parsed_q = raw_q
                    
                    await self.websocket_hub.broadcast("agent", "ASK_QUESTION", {
                        "conversation_id": self.current_conversation_id,
                        "step_index": step.get("step_index"),
                        "questions": parsed_q
                    })
                summary = args.get("toolSummary") or args.get("Path") or args.get("CommandLine") or name
                if isinstance(summary, str) and len(summary) > 80:
                    summary = summary[:80] + "..."
                await self.websocket_hub.broadcast("agent", "AGENT_TASK", {
                    "task": str(summary),
                    "tool": name,
                    "conversation_id": self.current_conversation_id,
                    "step_index": step.get("step_index")
                })
                args_str = json.dumps(args)
                if len(args_str) > 160:
                    args_str = args_str[:160] + "..."
                await self.websocket_hub.broadcast("terminal", "TERMINAL_DATA", {
                    "stream": "stdout",
                    "text": f"\n[Agent Tool] {name}: {args_str}\n"
                })

        elif stype == "GENERIC" and source == "MODEL":
            # Tool result output
            await self.websocket_hub.broadcast("agent", "AGENT_TASK_DONE", {
                "conversation_id": self.current_conversation_id,
                "step_index": step.get("step_index")
            })
            content = step.get("content") or ""
            if content:
                snippet = content.strip()
                if len(snippet) > 200:
                    snippet = snippet[:200] + "..."
                await self.websocket_hub.broadcast("terminal", "TERMINAL_DATA", {
                    "stream": "stdout",
                    "text": f"[Tool Output] {snippet}\n"
                })

    async def run_loop(self, interval: float = 0.5):
        """
        Runs the polling loop continuously in background.
        """
        self.is_running = True
        while self.is_running:
            try:
                await self.poll_once()
            except Exception as e:
                logger.error("Error in TranscriptWatcher loop: %s", e)
            await asyncio.sleep(interval)

    def start(self, interval: float = 0.5) -> asyncio.Task:
        """
        Starts the polling loop as a background asyncio task.
        """
        if not self._task or self._task.done():
            self._task = asyncio.create_task(self.run_loop(interval))
        return self._task

    def stop(self):
        """
        Stops the polling loop.
        """
        self.is_running = False
        if self._task and not self._task.done():
            self._task.cancel()
