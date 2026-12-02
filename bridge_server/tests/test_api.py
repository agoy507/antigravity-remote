from starlette.testclient import TestClient
from unittest.mock import patch
import pytest
from antigravity_remote.bridge_server.main import app, pin_manager, token_service, config_manager
import os

client = TestClient(app)

@pytest.fixture(autouse=True)
def _isolate_bridge_config(tmp_path):
    """Prevent API tests from mutating the user's real ~/.gemini/antigravity/bridge_config.json."""
    orig_path = config_manager.config_path
    orig_cfg = dict(config_manager._config)
    orig_pin = pin_manager._current_pin
    config_manager.config_path = str(tmp_path / "isolated_bridge_config.json")
    config_manager._config = {}
    yield
    config_manager.config_path = orig_path
    config_manager._config = orig_cfg
    pin_manager._current_pin = orig_pin

def test_pair_and_status_flow():
    # 1. Generate PIN
    pin = pin_manager.generate_pin()
    
    # 2. Pair with wrong PIN -> 401
    bad_res = client.post("/api/v1/auth/pair", json={
        "pin": "000000" if pin != "000000" else "111111",
        "device_id": "phone-1",
        "device_name": "My Phone"
    })
    assert bad_res.status_code == 401
    
    # 3. Pair with correct PIN -> 200
    pair_res = client.post("/api/v1/auth/pair", json={
        "pin": pin,
        "device_id": "phone-1",
        "device_name": "My Phone"
    })
    assert pair_res.status_code == 200
    body = pair_res.json()
    assert body["success"] is True
    token = body["data"]["token"]
    assert token is not None

    # 4. Access protected /status endpoint
    headers = {"Authorization": f"Bearer {token}"}
    status_res = client.get("/api/v1/status", headers=headers)
    assert status_res.status_code == 200
    status_data = status_res.json()["data"]
    assert "system" in status_data
    assert "antigravity" in status_data
    assert status_data["antigravity"]["status"] == "ONLINE"
    assert "name" in status_data["workspace"]

def test_prompt_endpoint():
    token = token_service.issue_token("phone-1", "My Phone")
    headers = {"Authorization": f"Bearer {token}"}
    
    with patch("antigravity_remote.bridge_server.main.agent_api.send_message", return_value={"success": True, "recipient_id": "test-cid"}):
        res = client.post("/api/v1/prompt", json={"prompt": "check git status", "conversation_id": "test-cid"}, headers=headers)
        assert res.status_code == 200
        assert res.json()["success"] is True
        assert res.json()["conversation_id"] == "test-cid"

def test_projects_and_conversations_api():
    token = token_service.issue_token("phone-1", "My Phone")
    headers = {"Authorization": f"Bearer {token}"}

    # 1. GET /projects
    res = client.get("/api/v1/projects", headers=headers)
    assert res.status_code == 200
    data = res.json()["data"]
    assert isinstance(data, list)
    assert len(data) > 0
    first_proj = data[0]
    assert "name" in first_proj
    assert "path" in first_proj
    assert "conversation_count" in first_proj

    # 2. POST /projects/active (set to current dir)
    cur_dir = os.getcwd()
    set_res = client.post("/api/v1/projects/active", json={"path": cur_dir}, headers=headers)
    assert set_res.status_code == 200
    assert set_res.json()["data"]["active_workspace"] == cur_dir

    # 3. GET /conversations
    conv_res = client.get("/api/v1/conversations", headers=headers)
    assert conv_res.status_code == 200
    assert isinstance(conv_res.json()["data"], list)

    # 4. DELETE /conversations/{id}
    with patch("antigravity_remote.bridge_server.main.project_manager.delete_conversation", return_value=True):
        del_res = client.delete("/api/v1/conversations/mock-cid-123", headers=headers)
        assert del_res.status_code == 200
        assert del_res.json()["success"] is True

def test_system_power_and_files_api():
    token = token_service.issue_token("phone-1", "My Phone")
    headers = {"Authorization": f"Bearer {token}"}

    # Test power lock (mock subprocess to avoid actual locking during tests)
    with patch("subprocess.run") as mock_sub:
        res = client.post("/api/v1/system/power/lock", headers=headers)
        assert res.status_code == 200
        assert res.json()["success"] is True
        mock_sub.assert_called_once()

    # Test power cancel
    with patch("subprocess.run") as mock_sub:
        res = client.post("/api/v1/system/power/cancel", headers=headers)
        assert res.status_code == 200
        assert res.json()["success"] is True

def test_question_answer_api():
    token = token_service.issue_token("phone-1", "My Phone")
    headers = {"Authorization": f"Bearer {token}"}

    resolved_target = {
        "trajectory_id": "traj-live-1",
        "step_index": 4947,
        "step_status": "CORTEX_STEP_STATUS_WAITING",
        "questions": [
            {
                "question": "Choose mode?",
                "options": [
                    {"id": "1", "text": "A"},
                    {"id": "2", "text": "B"},
                ],
            }
        ],
    }

    with patch("antigravity_remote.bridge_server.main.agent_api.resolve_ask_question_target", return_value=resolved_target):
        with patch("antigravity_remote.bridge_server.main.agent_api.handle_cascade_user_interaction", return_value={"success": True}) as mock_rpc:
            with patch("antigravity_remote.bridge_server.main.agent_api.send_message") as mock_send:
                res = client.post("/api/v1/question/answer", json={
                    "conversation_id": "test-conv",
                    "step_index": 4946,
                    "answers": [
                        {
                            "question": "Choose mode?",
                            "options": ["A", "B"],
                            "is_multi_select": False,
                            "selected_option_ids": ["A"],
                            "write_in_response": "",
                            "skipped": False
                        }
                    ],
                    "formatted_text": "A1: A"
                }, headers=headers)
                assert res.status_code == 200
                data = res.json()
                assert data["success"] is True
                assert data["rpc_success"] is True
                assert data["step_index"] == 4947
                assert data["trajectory_id"] == "traj-live-1"
                interaction_sent = mock_rpc.call_args.args[1]
                assert interaction_sent["trajectoryId"] == "traj-live-1"
                assert interaction_sent["stepIndex"] == 4947
                assert interaction_sent["askQuestion"]["responses"][0]["options"] == [
                    {"id": "1", "text": "A"},
                    {"id": "2", "text": "B"},
                ]
                assert interaction_sent["askQuestion"]["responses"][0]["selectedOptionIds"] == ["1"]
                mock_send.assert_not_called()

    # Returns 502 if Language Server RPC fails instead of pretending success
    with patch("antigravity_remote.bridge_server.main.agent_api.resolve_ask_question_target", return_value=resolved_target):
        with patch("antigravity_remote.bridge_server.main.agent_api.handle_cascade_user_interaction", return_value={"success": False, "error": "HTTP 400"}):
            fail_res = client.post("/api/v1/question/answer", json={
                "conversation_id": "test-conv",
                "step_index": 4946,
                "answers": [{"question": "Choose mode?", "options": ["A"], "selected_option_ids": ["A"]}],
            }, headers=headers)
            assert fail_res.status_code == 502

    # Test file tree
    tree_res = client.get("/api/v1/files/tree", headers=headers)
    assert tree_res.status_code == 200
    tree_data = tree_res.json()["data"]
    assert "items" in tree_data
    assert isinstance(tree_data["items"], list)

    # Test file content (works whether full repo or bridge-only package is tested)
    content_res = None
    for candidate in ("pubspec.yaml", "antigravity_remote/mobile_client/pubspec.yaml", "antigravity_remote/bridge_server/main.py"):
        content_res = client.get(f"/api/v1/files/content?path={candidate}", headers=headers)
        if content_res.status_code == 200:
            break
    assert content_res is not None and content_res.status_code == 200
    assert "content" in content_res.json()["data"]

    # Test git diff
    with patch("subprocess.run") as mock_git:
        mock_git.return_value.returncode = 0
        mock_git.return_value.stdout = "diff --git a/test b/test\n+new line"
        mock_git.return_value.stderr = ""
        diff_res = client.get("/api/v1/git/diff", headers=headers)
        assert diff_res.status_code == 200
        assert "diff" in diff_res.json()["data"]

def test_pin_management_api(tmp_path):
    # Direct config to temporary directory for test isolation
    test_config = tmp_path / "test_config.json"
    from antigravity_remote.bridge_server.main import config_manager
    config_manager.config_path = str(test_config)
    config_manager._config = {}

    # 1. GET /api/v1/auth/pin
    res = client.get("/api/v1/auth/pin")
    assert res.status_code == 200
    data = res.json()
    assert data["success"] is True
    assert data["semi_permanent"] is True
    assert len(data["pin"]) == 6

    # 2. Cross-origin browser request from attacker domain is rejected (CRITICAL fix)
    cross_res = client.get("/api/v1/auth/pin", headers={"Origin": "https://attacker.com"})
    assert cross_res.status_code == 403
    assert "Cross-origin" in cross_res.json()["detail"]

    # 3. POST /api/v1/auth/pin/set with valid 6-digit PIN
    set_res = client.post("/api/v1/auth/pin/set", json={"pin": "123456"})
    assert set_res.status_code == 200
    assert set_res.json()["success"] is True
    assert set_res.json()["pin"] == "123456"

    # Verify pin changed
    info_res = client.get("/api/v1/auth/pin")
    assert info_res.json()["pin"] == "123456"

    # 4. POST /api/v1/auth/pin/set with invalid PIN -> 400 (Pydantic Field pattern)
    bad_res = client.post("/api/v1/auth/pin/set", json={"pin": "123"})
    assert bad_res.status_code in (400, 422)

    # 5. POST /api/v1/auth/pin/refresh -> generates fresh PIN
    refresh_res = client.post("/api/v1/auth/pin/refresh")
    assert refresh_res.status_code == 200
    fresh_pin = refresh_res.json()["pin"]
    assert len(fresh_pin) == 6
    assert fresh_pin != "123456"

    # 6. GET / web dashboard contains semi-permanen
    dash_res = client.get("/")
    assert dash_res.status_code == 200
    assert "Semi-Permanen" in dash_res.text

def test_new_conversation_prompt_scoped_to_workspace(tmp_path):
    token = token_service.issue_token("phone-1", "My Phone")
    headers = {"Authorization": f"Bearer {token}"}
    ws_dir = tmp_path / "proj_alpha"
    ws_dir.mkdir()

    with patch("antigravity_remote.bridge_server.main.project_manager.get_project_id_for_workspace", return_value="uuid-alpha") as mock_get_pid:
        with patch("antigravity_remote.bridge_server.main.agent_api.new_conversation", return_value={"success": True, "conversation_id": "fresh-cid-001"}) as mock_new_conv:
            res = client.post(
                "/api/v1/prompt",
                json={"prompt": "Buat fitur baru", "new_conversation": True, "workspace": str(ws_dir)},
                headers=headers,
            )
            assert res.status_code == 200
            data = res.json()
            assert data["success"] is True
            assert data["conversation_id"] == "fresh-cid-001"
            mock_get_pid.assert_called()
            mock_new_conv.assert_called_once()
            assert mock_new_conv.call_args.kwargs["project_id"] == "uuid-alpha"

def test_relay_defense_in_depth_and_local_config_api(tmp_path):
    test_config = tmp_path / "relay_test_config.json"
    from antigravity_remote.bridge_server.main import config_manager, relay_tunnel_client
    orig_path = config_manager.config_path
    orig_cfg = dict(config_manager._config)
    try:
        config_manager.config_path = str(test_config)
        config_manager._config = {}
        relay_tunnel_client.configure(enabled=False, relay_url="", bridge_secret="")

        # 1. X-Forwarded-Via header must bypass localhost trust on verify_auth_or_local -> 401
        tunneled_pin = client.get("/api/v1/auth/pin", headers={"X-Forwarded-Via": "antigravity-relay"})
        assert tunneled_pin.status_code == 401

        # 2. Local GET /api/v1/relay/config works and never leaks bridge_secret
        local_get = client.get("/api/v1/relay/config")
        assert local_get.status_code == 200
        assert "bridge_secret" not in local_get.json()["data"]

        # 3. Tunneled GET /api/v1/relay/config is strictly forbidden (403)
        tunneled_cfg = client.get("/api/v1/relay/config", headers={"X-Forwarded-Via": "antigravity-relay"})
        assert tunneled_cfg.status_code == 403

        # 4. POST /api/v1/relay/config saves valid disabled config without starting socket loop
        post_res = client.post(
            "/api/v1/relay/config",
            json={
                "enabled": False,
                "relay_url": "https://remote.agoy507.my.id/ag",
                "bridge_secret": "my-secret-xyz",
                "bridge_id": "default",
            },
        )
        assert post_res.status_code == 200
        data = post_res.json()["data"]
        assert data["has_secret"] is True
        assert data["relay_url"] == "https://remote.agoy507.my.id/ag"
        assert "bridge_secret" not in data

        # 5. Dashboard HTML includes Cloud Relay section
        dash = client.get("/")
        assert dash.status_code == 200
        assert "Cloud Relay" in dash.text
    finally:
        relay_tunnel_client.configure(enabled=False, relay_url="", bridge_secret="")
        config_manager.config_path = orig_path
        config_manager._config = orig_cfg


def test_linux_power_commands_and_agy_cli_fallback():
    from antigravity_remote.bridge_server.main import _get_power_command, _cli_conversations

    assert _get_power_command("sleep", "linux")[0] == ["systemctl", "suspend"]
    assert _get_power_command("restart", "linux")[0][:2] == ["shutdown", "-r"]
    assert _get_power_command("shutdown", "linux")[0][:2] == ["shutdown", "-h"]
    assert _get_power_command("cancel", "linux")[0] == ["shutdown", "-c"]
    assert _get_power_command("lock", "linux")[0][0] in ("loginctl", "xdg-screensaver")

    token = token_service.issue_token("phone-cli", "Linux Phone")
    headers = {"Authorization": f"Bearer {token}"}
    try:
        with patch("antigravity_remote.bridge_server.main.agent_api.send_message", return_value={"success": False, "error": "no daemon"}), \
             patch("antigravity_remote.bridge_server.main.find_agy_cli", return_value="/usr/local/bin/agy"), \
             patch("antigravity_remote.bridge_server.main.agent_api.run_agy_prompt", return_value={"success": True, "output": "CLI OK"}):
            res = client.post("/api/v1/prompt", json={"prompt": "cek status", "conversation_id": "agy-cli"}, headers=headers)
            assert res.status_code == 200
            assert res.json()["conversation_id"] == "agy-cli"

            msgs_res = client.get("/api/v1/conversations/agy-cli/messages", headers=headers)
            assert msgs_res.status_code == 200
            msgs = msgs_res.json()["data"]
            assert len(msgs) == 2
            assert msgs[0]["sender"] == "user"
            assert msgs[1]["text"] == "CLI OK"
    finally:
        _cli_conversations.clear()


def test_browse_open_and_create_project_api(tmp_path):
    from antigravity_remote.bridge_server.main import project_manager, command_runner

    orig_custom_path = project_manager.custom_projects_path
    orig_active_ws = project_manager.active_workspace
    orig_cmd_root = command_runner.workspace_root

    workspaces_root = tmp_path / "host_projects"
    workspaces_root.mkdir()
    existing_proj = workspaces_root / "ExistingApp"
    existing_proj.mkdir()

    try:
        project_manager.custom_projects_path = str(tmp_path / "remote_projects.json")
        token = token_service.issue_token("phone-proj", "Phone Project")
        headers = {"Authorization": f"Bearer {token}"}

        # 0. Requires auth
        unauth = client.get("/api/v1/projects/browse")
        assert unauth.status_code == 401

        # 1. Browse host directory
        browse_res = client.get(
            "/api/v1/projects/browse",
            params={"path": str(workspaces_root)},
            headers=headers,
        )
        assert browse_res.status_code == 200
        browse_data = browse_res.json()["data"]
        assert os.path.abspath(browse_data["current_path"]) == os.path.abspath(str(workspaces_root))
        assert [d["name"] for d in browse_data["directories"]] == ["ExistingApp"]

        # 2. Open existing folder without launching IDE
        with patch("antigravity_remote.bridge_server.main.launch_antigravity_workspace", return_value=True) as mock_launch:
            open_res = client.post(
                "/api/v1/projects/open",
                json={"path": str(existing_proj), "open_in_ide": True},
                headers=headers,
            )
            assert open_res.status_code == 200
            open_data = open_res.json()["data"]
            assert open_data["name"] == "ExistingApp"
            assert open_data["opened_in_ide"] is True
            assert os.path.abspath(project_manager.active_workspace) == os.path.abspath(str(existing_proj))
            mock_launch.assert_called_once()

        # 3. Create new project folder -> 200 and becomes active
        with patch("antigravity_remote.bridge_server.main.launch_antigravity_workspace", return_value=False):
            create_res = client.post(
                "/api/v1/projects/create",
                json={"parent_path": str(workspaces_root), "name": "NewMobileApp", "open_in_ide": False},
                headers=headers,
            )
            assert create_res.status_code == 200
            create_data = create_res.json()["data"]
            expected_created = os.path.abspath(str(workspaces_root / "NewMobileApp"))
            assert os.path.isdir(expected_created)
            assert os.path.abspath(create_data["active_workspace"]) == expected_created

        # 4. Duplicate folder -> 409 Conflict
        dup_res = client.post(
            "/api/v1/projects/create",
            json={"parent_path": str(workspaces_root), "name": "NewMobileApp", "open_in_ide": False},
            headers=headers,
        )
        assert dup_res.status_code == 409

        # 5. Invalid traversal name -> 400 Bad Request
        bad_res = client.post(
            "/api/v1/projects/create",
            json={"parent_path": str(workspaces_root), "name": "../evil", "open_in_ide": False},
            headers=headers,
        )
        assert bad_res.status_code == 400
    finally:
        project_manager.custom_projects_path = orig_custom_path
        project_manager.active_workspace = orig_active_ws
        command_runner.workspace_root = orig_cmd_root


