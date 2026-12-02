import asyncio
from antigravity_remote.bridge_server.src.approvals.approval_registry import (
    ApprovalRegistry,
    ApprovalDecision,
    ApprovalStatus
)

def test_approval_resolution_flow():
    async def _test():
        registry = ApprovalRegistry()
        req_id = "test_req_001"
        
        # Register pending approval
        future = registry.create_request(
            approval_id=req_id,
            action_type="EXECUTE_COMMAND",
            command="flutter test",
            timeout_seconds=5
        )
        
        assert registry.get_status(req_id) == ApprovalStatus.PENDING
        
        # Mobile client resolves with APPROVED
        success = registry.resolve(req_id, ApprovalDecision.APPROVED, feedback="All good")
        assert success is True
        
        result = await future
        assert result["decision"] == ApprovalDecision.APPROVED
        assert result["feedback"] == "All good"
        assert registry.get_status(req_id) == ApprovalStatus.APPROVED

    asyncio.run(_test())

def test_approval_timeout_flow():
    async def _test():
        registry = ApprovalRegistry()
        req_id = "test_req_timeout"
        
        # Register with short timeout (0.1s)
        future = registry.create_request(
            approval_id=req_id,
            action_type="DELETE_FILE",
            command="rm -rf /",
            timeout_seconds=0.1
        )
        
        result = await future
        assert result["decision"] == ApprovalDecision.TIMED_OUT
        assert registry.get_status(req_id) == ApprovalStatus.TIMED_OUT

    asyncio.run(_test())
