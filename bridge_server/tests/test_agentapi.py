import os
import json
import subprocess
import pytest
from unittest.mock import patch, MagicMock
from antigravity_remote.bridge_server.src.agent.agentapi_client import (
    AgentApiClient,
    build_ask_question_proto_responses,
    find_agentapi_cmd,
    get_antigravity_env,
    is_port_alive
)

def test_get_antigravity_env_preserves_existing():
    with patch("antigravity_remote.bridge_server.src.agent.agentapi_client.is_port_alive", return_value=True):
        with patch.dict(os.environ, {
            "ANTIGRAVITY_LS_ADDRESS": "localhost:9999",
            "ANTIGRAVITY_CSRF_TOKEN": "token-xyz",
            "ANTIGRAVITY_PROJECT_ID": "proj-123",
            "ANTIGRAVITY_CONVERSATION_ID": "conv-456",
            "ANTIGRAVITY_SOURCE_METADATA": "meta-789",
            "ANTIGRAVITY_TRAJECTORY_ID": "traj-000"
        }):
            env = get_antigravity_env()
            assert env["ANTIGRAVITY_LS_ADDRESS"] == "localhost:9999"
            assert env["ANTIGRAVITY_CSRF_TOKEN"] == "token-xyz"
            # Session-specific caller IDs must be stripped to prevent PermissionDenied errors
            assert "ANTIGRAVITY_PROJECT_ID" not in env
            assert "ANTIGRAVITY_CONVERSATION_ID" not in env
            assert "ANTIGRAVITY_SOURCE_METADATA" not in env
            assert "ANTIGRAVITY_TRAJECTORY_ID" not in env

def test_get_antigravity_env_auto_discovers(tmp_path):
    gemini_dir = tmp_path / ".gemini" / "antigravity"
    daemon_dir = gemini_dir / "daemon"
    daemon_dir.mkdir(parents=True)
    hub_file = daemon_dir / "hub_51257.json"
    hub_file.write_text(json.dumps({
        "httpPort": 51257,
        "csrfToken": "discovered-token-123"
    }))

    with patch("antigravity_remote.bridge_server.src.agent.agentapi_client.is_port_alive", return_value=True), \
         patch.dict(os.environ, {}, clear=True), \
         patch("os.path.expanduser", return_value=str(gemini_dir)):
        env = get_antigravity_env()
        assert env.get("ANTIGRAVITY_LS_ADDRESS") == "localhost:51257"
        assert env.get("ANTIGRAVITY_CSRF_TOKEN") == "discovered-token-123"

def test_find_agentapi_cmd_custom():
    custom = r"C:\fake\custom_agentapi.bat"
    with patch("os.path.exists", return_value=True):
        cmd = find_agentapi_cmd(custom)
        assert cmd == [custom]

def test_find_agentapi_cmd_fallback():
    with patch("os.path.exists", return_value=False):
        cmd = find_agentapi_cmd()
        assert cmd == ["agentapi"]

def test_agentapi_client_send_message_success():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock()
    mock_res.returncode = 0
    mock_res.stdout = json.dumps({"response": {"sendMessage": {"recipientId": "cid-123", "content": "hello"}}})
    mock_res.stderr = ""

    with patch("subprocess.run", return_value=mock_res) as mock_run:
        res = client.send_message("cid-123", "hello", title="Custom Title")
        assert res["success"] is True
        assert res["recipient_id"] == "cid-123"
        mock_run.assert_called_once()
        args = mock_run.call_args[0][0]
        assert "send-message" in args
        assert "cid-123" in args
        assert "hello" in args
        assert "--title=Custom Title" in args

def test_agentapi_client_send_message_failure():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock()
    mock_res.returncode = 1
    mock_res.stdout = ""
    mock_res.stderr = "Conversation not found"

    with patch("subprocess.run", return_value=mock_res):
        res = client.send_message("cid-999", "hello")
        assert res["success"] is False
        assert "Conversation not found" in res["error"]

def test_agentapi_client_new_conversation():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock()
    mock_res.returncode = 0
    mock_res.stdout = json.dumps({
        "response": {
            "newConversation": {
                "conversationId": "new-conv-777"
            }
        }
    })
    mock_res.stderr = ""

    with patch("subprocess.run", return_value=mock_res) as mock_run:
        res = client.new_conversation("Start refactoring", model="flash")
        assert res["success"] is True
        assert res["conversation_id"] == "new-conv-777"
        mock_run.assert_called_once()
        args = mock_run.call_args[0][0]
        assert "new-conversation" in args
        assert "--model=flash" in args

def test_agentapi_client_send_message_timeout():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    with patch("subprocess.run", side_effect=subprocess.TimeoutExpired(cmd="dummy", timeout=60.0)) as mock_run:
        res = client.send_message("cid-123", "hello")
        assert res["success"] is False
        assert "60.0s" in res["error"]
        assert mock_run.call_args.kwargs["timeout"] == 60.0

def test_is_port_alive_maps_localhost_to_ipv4():
    mock_sock = MagicMock()
    with patch("socket.create_connection", return_value=mock_sock) as mock_conn:
        assert is_port_alive("http://localhost:49965/", timeout=0.2) is True
        mock_conn.assert_called_once_with(("127.0.0.1", 49965), timeout=0.2)
        mock_sock.close.assert_called_once()

def test_is_port_alive_failure():
    with patch("socket.create_connection", side_effect=OSError("Connection refused")):
        assert is_port_alive("127.0.0.1:9999") is False

def test_agentapi_client_is_available():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock(returncode=0, stdout="Usage: agentapi ...", stderr="")
    with patch("subprocess.run", return_value=mock_res) as mock_run:
        assert client.is_available() is True
        assert mock_run.call_args.kwargs["timeout"] == 10.0

    with patch("subprocess.run", side_effect=RuntimeError("boom")):
        assert client.is_available() is False

def test_agentapi_client_get_conversation_metadata():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock(returncode=0, stdout=json.dumps({"conversationId": "cid-123"}), stderr="")
    with patch("subprocess.run", return_value=mock_res):
        res = client.get_conversation_metadata("cid-123")
        assert res["success"] is True
        assert res["data"]["conversationId"] == "cid-123"

    mock_err = MagicMock(returncode=1, stdout="", stderr="Not found")
    with patch("subprocess.run", return_value=mock_err):
        res = client.get_conversation_metadata("cid-missing")
        assert res["success"] is False
        assert "Not found" in res["error"]

def test_agentapi_client_new_conversation_failure_and_invalid_json():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_err = MagicMock(returncode=1, stdout="", stderr="Server busy")
    with patch("subprocess.run", return_value=mock_err):
        res = client.new_conversation("Hello")
        assert res["success"] is False
        assert "Server busy" in res["error"]

    mock_null = MagicMock(returncode=0, stdout="null", stderr="")
    with patch("subprocess.run", return_value=mock_null):
        res = client.new_conversation("Hello", title="My Title")
        assert res["success"] is True
        assert res["conversation_id"] is None

    mock_bad_json = MagicMock(returncode=0, stdout="{bad-json", stderr="")
    with patch("subprocess.run", return_value=mock_bad_json):
        res = client.send_message("cid-123", "Hello")
        assert res["success"] is False
        assert "Invalid JSON" in res["error"]

def test_agentapi_client_new_conversation_passes_project_id():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock(
        returncode=0,
        stdout=json.dumps({"response": {"newConversation": {"conversationId": "new-conv-999"}}}),
        stderr="",
    )

    with patch("subprocess.run", return_value=mock_res) as mock_run:
        res = client.new_conversation("Fresh topic", model="flash", title="Fresh", project_id="proj-xyz")
        assert res["success"] is True
        assert res["conversation_id"] == "new-conv-999"
        env_used = mock_run.call_args.kwargs["env"]
        assert env_used.get("ANTIGRAVITY_PROJECT_ID") == "proj-xyz"

def test_build_ask_question_proto_responses_maps_options_and_ids():
    answers = [
        {
            "question": "Perbaikan mana?",
            "options": ["(Recommended) Lengkap", "Portabel saja"],
            "is_multi_select": False,
            "selected_option_ids": ["(Recommended) Lengkap"],
            "write_in_response": "",
            "skipped": False,
        }
    ]
    official = [
        {
            "question": "Perbaikan mana?",
            "options": [
                {"id": "1", "text": "(Recommended) Lengkap"},
                {"id": "2", "text": "Portabel saja"},
            ],
        }
    ]
    out = build_ask_question_proto_responses(answers, official_questions=official)
    assert len(out) == 1
    assert out[0]["options"] == [
        {"id": "1", "text": "(Recommended) Lengkap"},
        {"id": "2", "text": "Portabel saja"},
    ]
    assert out[0]["selectedOptionIds"] == ["1"]

def test_resolve_ask_question_target_picks_waiting_step():
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    fake_trajectory = {
        "success": True,
        "data": {
            "trajectory": {
                "trajectoryId": "traj-abc",
                "steps": [
                    {"type": "CORTEX_STEP_TYPE_PLANNER_RESPONSE", "status": "CORTEX_STEP_STATUS_DONE"},
                    {
                        "type": "CORTEX_STEP_TYPE_ASK_QUESTION",
                        "status": "CORTEX_STEP_STATUS_WAITING",
                        "askQuestion": {
                            "questions": [
                                {
                                    "question": "Perbaikan mana?",
                                    "options": [{"id": "1", "text": "Opt 1"}],
                                }
                            ]
                        },
                    },
                ],
            }
        },
    }
    with patch.object(client, "get_cascade_trajectory", return_value=fake_trajectory):
        res = client.resolve_ask_question_target("conv-1", hint_step_index=0, question_texts=["Perbaikan mana?"])
    assert res["trajectory_id"] == "traj-abc"
    assert res["step_index"] == 1
    assert res["step_status"] == "CORTEX_STEP_STATUS_WAITING"
    assert res["questions"][0]["options"][0]["id"] == "1"


def test_find_agy_cli_and_run_agy_prompt(tmp_path):
    fake_agy = tmp_path / "agy"
    fake_agy.write_text("#!/bin/sh\necho ok\n")
    client = AgentApiClient(cmd_override=["dummy_agentapi"])
    mock_res = MagicMock(returncode=0, stdout="Hasil dari agy CLI", stderr="")

    with patch("antigravity_remote.bridge_server.src.agent.agentapi_client.find_agy_cli", return_value=str(fake_agy)), \
         patch("subprocess.run", return_value=mock_res) as mock_run:
        res = client.run_agy_prompt("halo", workspace=str(tmp_path))
        assert res["success"] is True
        assert res["output"] == "Hasil dari agy CLI"
        assert mock_run.call_args.args[0] == [str(fake_agy), "-p", "halo"]


def test_discover_language_server_linux_paths():
    from antigravity_remote.bridge_server.src.agent import agentapi_client
    fake_bin = "/usr/share/antigravity/resources/bin/language_server_linux_x64"
    with patch.object(agentapi_client.sys, "platform", "linux"), \
         patch.object(agentapi_client.glob, "glob", side_effect=lambda p: [fake_bin] if "/usr/share/antigravity/resources/bin/" in p else []), \
         patch.object(agentapi_client.os.path, "getmtime", return_value=1.0), \
         patch.object(agentapi_client.os.path, "isfile", return_value=True), \
         patch.object(agentapi_client.os, "access", return_value=True):
        assert agentapi_client._discover_language_server_exe() == fake_bin
