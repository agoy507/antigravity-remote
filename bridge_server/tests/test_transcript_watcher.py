import os
import json
import pytest
import asyncio
from unittest.mock import AsyncMock, MagicMock
from antigravity_remote.bridge_server.src.streaming.transcript_watcher import TranscriptWatcher

@pytest.mark.anyio
async def test_transcript_watcher_broadcasts_new_lines(tmp_path):
    brain_dir = str(tmp_path / "brain")
    cid = "test-conv-01"
    logs_dir = os.path.join(brain_dir, cid, ".system_generated", "logs")
    os.makedirs(logs_dir, exist_ok=True)
    jsonl_file = os.path.join(logs_dir, "transcript.jsonl")

    # Initial file with user prompt
    with open(jsonl_file, "w", encoding="utf-8") as f:
        f.write(json.dumps({"type": "USER_INPUT", "content": "Halo"}) + "\n")

    mock_hub = AsyncMock()
    watcher = TranscriptWatcher(brain_dir=brain_dir, websocket_hub=mock_hub)
    watcher.set_conversation(cid, start_at_end=True)

    # Append a planner response
    with open(jsonl_file, "a", encoding="utf-8") as f:
        f.write(json.dumps({
            "type": "PLANNER_RESPONSE",
            "source": "MODEL",
            "content": "Halo! Ada yang bisa saya bantu?",
            "step_index": 10
        }) + "\n")

    await watcher.poll_once()

    mock_hub.broadcast.assert_any_call(
        "agent",
        "AGENT_CHUNK",
        {
            "chunk": "Halo! Ada yang bisa saya bantu?",
            "conversation_id": cid,
            "step_index": 10
        }
    )

@pytest.mark.anyio
async def test_transcript_watcher_broadcasts_tool_calls(tmp_path):
    brain_dir = str(tmp_path / "brain")
    cid = "test-conv-02"
    logs_dir = os.path.join(brain_dir, cid, ".system_generated", "logs")
    os.makedirs(logs_dir, exist_ok=True)
    jsonl_file = os.path.join(logs_dir, "transcript.jsonl")

    with open(jsonl_file, "w", encoding="utf-8") as f:
        pass

    mock_hub = AsyncMock()
    watcher = TranscriptWatcher(brain_dir=brain_dir, websocket_hub=mock_hub)
    watcher.set_conversation(cid, start_at_end=False)

    with open(jsonl_file, "a", encoding="utf-8") as f:
        f.write(json.dumps({
            "type": "PLANNER_RESPONSE",
            "source": "MODEL",
            "content": "",
            "tool_calls": [{"name": "run_command", "args": {"CommandLine": "dir"}}]
        }) + "\n")

    await watcher.poll_once()

    calls = [c[0] for c in mock_hub.broadcast.call_args_list]
    assert any(c[0] == "terminal" and c[1] == "TERMINAL_DATA" and "run_command" in c[2]["text"] for c in calls)

@pytest.mark.anyio
async def test_transcript_watcher_handles_partial_writes_gracefully(tmp_path):
    brain_dir = str(tmp_path / "brain")
    cid = "test-conv-partial"
    logs_dir = os.path.join(brain_dir, cid, ".system_generated", "logs")
    os.makedirs(logs_dir, exist_ok=True)
    jsonl_file = os.path.join(logs_dir, "transcript.jsonl")

    with open(jsonl_file, "w", encoding="utf-8") as f:
        pass

    mock_hub = AsyncMock()
    watcher = TranscriptWatcher(brain_dir=brain_dir, websocket_hub=mock_hub)
    watcher.set_conversation(cid, start_at_end=False)

    # 1. Write an incomplete JSON line (no trailing newline)
    full_obj = {"type": "PLANNER_RESPONSE", "source": "MODEL", "content": "Pesan parsial selesai"}
    full_json_bytes = json.dumps(full_obj).encode("utf-8")
    half_bytes = full_json_bytes[:25]

    with open(jsonl_file, "wb") as f:
        f.write(half_bytes)

    # Poll should not advance offset and not broadcast
    await watcher.poll_once()
    assert watcher.current_offset == 0
    assert mock_hub.broadcast.call_count == 0

    # 2. Complete the write with trailing newline
    with open(jsonl_file, "ab") as f:
        f.write(full_json_bytes[25:] + b"\n")

    # Poll should now read the complete line and broadcast
    await watcher.poll_once()
    assert watcher.current_offset > 0
    assert mock_hub.broadcast.call_count > 0
    calls = [c[0] for c in mock_hub.broadcast.call_args_list]
    assert any(c[0] == "agent" and c[1] == "AGENT_CHUNK" and c[2]["chunk"] == "Pesan parsial selesai" for c in calls)
