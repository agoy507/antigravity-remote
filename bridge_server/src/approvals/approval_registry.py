import asyncio
import time
from enum import Enum
from typing import Dict, Any, Optional

class ApprovalDecision(str, Enum):
    APPROVED = "APPROVED"
    REJECTED = "REJECTED"
    TIMED_OUT = "TIMED_OUT"

class ApprovalStatus(str, Enum):
    PENDING = "PENDING"
    APPROVED = "APPROVED"
    REJECTED = "REJECTED"
    TIMED_OUT = "TIMED_OUT"

class ApprovalRegistry:
    """Thread-safe and async in-memory state machine for Human-in-the-Loop approvals."""

    def __init__(self):
        self._requests: Dict[str, Dict[str, Any]] = {}

    def get_status(self, approval_id: str) -> Optional[ApprovalStatus]:
        if approval_id in self._requests:
            return self._requests[approval_id]["status"]
        return None

    def get_pending_requests(self) -> list[Dict[str, Any]]:
        now = time.time()
        pending = []
        for req_id, item in list(self._requests.items()):
            if item["status"] == ApprovalStatus.PENDING:
                if now > item["expires_at"]:
                    item["status"] = ApprovalStatus.TIMED_OUT
                    if not item["future"].done():
                        item["future"].set_result({
                            "decision": ApprovalDecision.TIMED_OUT,
                            "feedback": "Approval timed out"
                        })
                else:
                    pending.append({
                        "approval_id": req_id,
                        "action_type": item["action_type"],
                        "command": item["command"],
                        "timeout_seconds": max(0, int(item["expires_at"] - now))
                    })
        return pending

    def create_request(
        self,
        approval_id: str,
        action_type: str,
        command: str,
        timeout_seconds: float = 120.0
    ) -> asyncio.Future:
        """Creates an approval request and returns a future to be awaited."""
        loop = asyncio.get_running_loop()
        future = loop.create_future()
        now = time.time()

        self._requests[approval_id] = {
            "future": future,
            "status": ApprovalStatus.PENDING,
            "action_type": action_type,
            "command": command,
            "created_at": now,
            "expires_at": now + timeout_seconds,
        }

        # Spawn background timer to auto-timeout
        async def _timeout_watcher():
            await asyncio.sleep(timeout_seconds)
            if approval_id in self._requests and self._requests[approval_id]["status"] == ApprovalStatus.PENDING:
                self._requests[approval_id]["status"] = ApprovalStatus.TIMED_OUT
                if not future.done():
                    future.set_result({
                        "decision": ApprovalDecision.TIMED_OUT,
                        "feedback": "Approval timed out"
                    })

        loop.create_task(_timeout_watcher())
        return future

    def resolve(
        self,
        approval_id: str,
        decision: ApprovalDecision,
        feedback: Optional[str] = None
    ) -> bool:
        """Resolves a pending approval with user's decision."""
        if approval_id not in self._requests:
            return False

        item = self._requests[approval_id]
        if item["status"] != ApprovalStatus.PENDING:
            return False

        if decision == ApprovalDecision.APPROVED:
            item["status"] = ApprovalStatus.APPROVED
        elif decision == ApprovalDecision.REJECTED:
            item["status"] = ApprovalStatus.REJECTED
        else:
            item["status"] = ApprovalStatus.TIMED_OUT

        if not item["future"].done():
            item["future"].set_result({
                "decision": decision,
                "feedback": feedback or ""
            })
        return True
