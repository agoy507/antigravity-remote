import os
import asyncio
import uuid
from typing import Callable, Awaitable, Optional, Dict

class CommandRunner:
    """Executes system and workspace commands asynchronously with live stream callbacks and sandbox checks."""

    def __init__(self, workspace_root: Optional[str] = None):
        self.workspace_root = os.path.abspath(workspace_root or os.getcwd())
        self._active_processes: Dict[str, asyncio.subprocess.Process] = {}

    def sanitize_cwd(self, requested_cwd: Optional[str]) -> str:
        """Ensures the execution cwd resides strictly within the workspace directory."""
        if not requested_cwd:
            return self.workspace_root

        # Resolve full path
        resolved = os.path.abspath(os.path.join(self.workspace_root, requested_cwd))
        
        # Check path containment
        common = os.path.commonpath([self.workspace_root, resolved])
        if common != self.workspace_root:
            raise PermissionError(f"Access denied: directory '{requested_cwd}' is outside workspace")

        if not os.path.isdir(resolved):
            raise FileNotFoundError(f"Directory not found: '{requested_cwd}'")

        return resolved

    async def run_command(
        self,
        command: str,
        on_output: Callable[[str, str], Awaitable[None]],
        cwd: Optional[str] = None
    ) -> int:
        """Runs command via shell safely, invoking on_output(stream_name, text_chunk)."""
        exec_cwd = self.sanitize_cwd(cwd)
        job_id = f"job_{uuid.uuid4().hex[:8]}"

        env = os.environ.copy()
        env["PYTHONUNBUFFERED"] = "1"

        process = await asyncio.create_subprocess_shell(
            command,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            cwd=exec_cwd,
            env=env
        )
        self._active_processes[job_id] = process

        async def _read_stream(stream, name: str):
            while True:
                line = await stream.readline()
                if not line:
                    break
                text = line.decode("utf-8", errors="replace")
                await on_output(name, text)

        try:
            await asyncio.gather(
                _read_stream(process.stdout, "stdout"),
                _read_stream(process.stderr, "stderr")
            )
            exit_code = await process.wait()
            return exit_code
        finally:
            self._active_processes.pop(job_id, None)

    def kill_all(self):
        """Terminates all running processes."""
        for job_id, process in list(self._active_processes.items()):
            if process.returncode is None:
                try:
                    process.kill()
                except ProcessLookupError:
                    pass
        self._active_processes.clear()
