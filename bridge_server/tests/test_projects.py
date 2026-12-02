import os
import tempfile
import sqlite3
import json
import pytest
from antigravity_remote.bridge_server.src.projects.project_manager import ProjectManager

def test_normalize_workspace_uri():
    pm = ProjectManager()
    norm1 = pm._normalize_workspace_uri('["file:///d%3A/Project/AI/APK"]')
    assert "d:\\Project\\AI\\APK" in norm1.lower() or "d:/project/ai/apk" in norm1.lower().replace("\\", "/")

    norm2 = pm._normalize_workspace_uri("file:///d%3A/Project/Reverse%20Engineering")
    assert "d:\\Project\\Reverse Engineering" in norm2 or "d:/project/reverse engineering" in norm2.lower().replace("\\", "/")

def test_list_projects_fallback():
    pm = ProjectManager(app_data_dir="C:\\nonexistent_dir_xyz", initial_workspace=r"D:\Project\AI\APK")
    projects = pm.list_projects()
    assert len(projects) == 1
    assert projects[0]["is_active"] is True
    assert projects[0]["name"] == "APK"

def test_list_projects_with_sqlite_and_subagent_filtering():
    with tempfile.TemporaryDirectory() as temp_dir:
        db_path = os.path.join(temp_dir, "conversation_summaries.db")
        proj_a = os.path.join(temp_dir, "ProjectA")
        proj_b = os.path.join(temp_dir, "ProjectB")
        os.makedirs(proj_a, exist_ok=True)
        os.makedirs(proj_b, exist_ok=True)

        uri_a = f'["file:///{proj_a.replace(chr(92), "/")}"]'
        uri_b = f'["file:///{proj_b.replace(chr(92), "/")}"]'

        conn = sqlite3.connect(db_path)
        conn.execute("""
            CREATE TABLE conversation_summaries (
                conversation_id text PRIMARY KEY,
                title text,
                preview text,
                step_count integer,
                last_modified_time datetime,
                workspace_uris text,
                status text
            )
        """)
        conn.execute("""
            INSERT INTO conversation_summaries VALUES 
            ('c1', 'Project A Chat', 'Preview A', 5, '2026-11-08 00:00:00', ?, 'ACTIVE'),
            ('c2', 'Project B Chat', 'Preview B', 10, '2026-11-08 01:00:00', ?, 'ACTIVE'),
            ('sub1', '', 'Subagent thinking', 2, '2026-11-08 02:00:00', ?, 'ACTIVE'),
            ('sub2', '   ', 'Another subagent', 3, '2026-11-08 03:00:00', ?, 'ACTIVE')
        """, (uri_a, uri_b, uri_a, uri_b))
        conn.commit()
        conn.close()

        pm = ProjectManager(app_data_dir=temp_dir, initial_workspace=proj_a)
        projects = pm.list_projects()
        assert len(projects) >= 2
        names = [p["name"] for p in projects]
        assert "ProjectA" in names
        assert "ProjectB" in names

        # Verify subagents (sub1, sub2 with empty title) are filtered out
        convs_a = pm.list_conversations(workspace_path=proj_a)
        assert len(convs_a) == 1
        assert convs_a[0]["title"] == "Project A Chat"
        assert convs_a[0]["id"] == "c1"

        active_cid = pm.get_active_conversation_id(workspace_path=proj_a)
        assert active_cid == "c1"

def test_delete_conversation():
    with tempfile.TemporaryDirectory() as temp_dir:
        db_path = os.path.join(temp_dir, "conversation_summaries.db")
        brain_dir = os.path.join(temp_dir, "brain", "conv-to-delete")
        os.makedirs(brain_dir, exist_ok=True)
        test_file = os.path.join(brain_dir, "data.txt")
        with open(test_file, "w") as f:
            f.write("test")

        conn = sqlite3.connect(db_path)
        conn.execute("""
            CREATE TABLE conversation_summaries (
                conversation_id text PRIMARY KEY,
                title text,
                preview text,
                step_count integer,
                last_modified_time datetime,
                workspace_uris text,
                status text
            )
        """)
        conn.execute("INSERT INTO conversation_summaries VALUES ('conv-to-delete', 'To Delete', 'Prev', 1, '2026-11-08', '[]', 'ACTIVE')")
        conn.commit()
        conn.close()

        pm = ProjectManager(app_data_dir=temp_dir)
        success = pm.delete_conversation("conv-to-delete")
        assert success is True
        assert not os.path.exists(brain_dir)

        # Verify deleted from DB
        conn = sqlite3.connect(db_path)
        cursor = conn.cursor()
        cursor.execute("SELECT COUNT(*) FROM conversation_summaries WHERE conversation_id = 'conv-to-delete'")
        count = cursor.fetchone()[0]
        conn.close()
        assert count == 0

def test_get_conversation_transcript():
    with tempfile.TemporaryDirectory() as temp_dir:
        brain_dir = os.path.join(temp_dir, "brain", "conv-123", ".system_generated", "logs")
        os.makedirs(brain_dir, exist_ok=True)
        transcript_file = os.path.join(brain_dir, "transcript.jsonl")

        with open(transcript_file, "w", encoding="utf-8") as f:
            f.write(json.dumps({"type": "USER_INPUT", "content": "<USER_REQUEST>Halo Antigravity</USER_REQUEST>", "created_at": "2026-11-08T08:00:00Z"}) + "\n")
            f.write(json.dumps({"type": "PLANNER_RESPONSE", "tool_calls": [{"name": "run_command", "args": {"toolSummary": "Run pytest"}}], "created_at": "2026-11-08T08:00:02Z"}) + "\n")
            f.write(json.dumps({"type": "PLANNER_RESPONSE", "content": "Halo! Ada yang bisa dibantu?", "created_at": "2026-11-08T08:00:05Z"}) + "\n")

        pm = ProjectManager(app_data_dir=temp_dir)
        messages = pm.get_conversation_transcript("conv-123")
        assert len(messages) == 2
        assert messages[0]["sender"] == "user"
        assert messages[0]["text"] == "Halo Antigravity"
        assert messages[1]["sender"] == "agent"
        assert messages[1]["text"] == "Halo! Ada yang bisa dibantu?"
        assert messages[1]["tasks"] == ["Run pytest"]

def test_get_conversation_transcript_with_ask_question():
    with tempfile.TemporaryDirectory() as temp_dir:
        brain_dir = os.path.join(temp_dir, "brain", "conv-q", ".system_generated", "logs")
        os.makedirs(brain_dir, exist_ok=True)
        transcript_file = os.path.join(brain_dir, "transcript.jsonl")

        with open(transcript_file, "w", encoding="utf-8") as f:
            f.write(json.dumps({
                "type": "PLANNER_RESPONSE",
                "content": "",
                "tool_calls": [{
                    "name": "ask_question",
                    "args": {
                        "questions": json.dumps([{
                            "question": "Pilih warna tema?",
                            "options": ["Biru", "Merah"],
                            "is_multi_select": False
                        }])
                    }
                }],
                "created_at": "2026-11-20T08:00:00Z"
            }) + "\n")

        pm = ProjectManager(app_data_dir=temp_dir)
        messages = pm.get_conversation_transcript("conv-q")
        assert len(messages) == 1
        assert messages[0]["sender"] == "agent"
        assert messages[0]["text"] == "Pilih warna tema?"
        assert messages[0]["questions"] is not None
        assert len(messages[0]["questions"]) == 1
        assert messages[0]["questions"][0]["options"] == ["Biru", "Merah"]

def test_get_project_id_for_conversation():
    with tempfile.TemporaryDirectory() as temp_dir:
        db_path = os.path.join(temp_dir, "conversation_summaries.db")
        conn = sqlite3.connect(db_path)
        conn.execute("""
            CREATE TABLE conversation_summaries (
                conversation_id text PRIMARY KEY,
                project_id text
            )
        """)
        conn.execute("INSERT INTO conversation_summaries VALUES ('conv-xyz', 'proj-12345')")
        conn.commit()
        conn.close()

        pm = ProjectManager(app_data_dir=temp_dir)
        pid = pm.get_project_id_for_conversation("conv-xyz")
        assert pid == "proj-12345"

        pid_none = pm.get_project_id_for_conversation("nonexistent")
        assert pid_none is None

def test_get_project_id_for_workspace_and_no_cross_project_fallback():
    with tempfile.TemporaryDirectory() as temp_dir:
        db_path = os.path.join(temp_dir, "conversation_summaries.db")
        proj_a = os.path.join(temp_dir, "WorkspaceA")
        proj_empty = os.path.join(temp_dir, "WorkspaceEmpty")
        os.makedirs(proj_a, exist_ok=True)
        os.makedirs(proj_empty, exist_ok=True)

        uri_a = f'["file:///{proj_a.replace(chr(92), "/")}"]'

        conn = sqlite3.connect(db_path)
        conn.execute("""
            CREATE TABLE conversation_summaries (
                conversation_id text PRIMARY KEY,
                title text,
                last_modified_time datetime,
                workspace_uris text,
                project_id text
            )
        """)
        conn.execute(
            "INSERT INTO conversation_summaries VALUES ('c1', 'Chat A', '2026-11-25 10:00:00', ?, 'uuid-proj-a')",
            (uri_a,),
        )
        conn.commit()
        conn.close()

        pm = ProjectManager(app_data_dir=temp_dir, initial_workspace=proj_empty)
        # get_project_id_for_workspace resolves matching project UUID and None for unknown
        assert pm.get_project_id_for_workspace(proj_a) == "uuid-proj-a"
        assert pm.get_project_id_for_workspace(proj_empty) is None

        # get_active_conversation_id must NOT leak WorkspaceA's conversation into WorkspaceEmpty
        assert pm.get_active_conversation_id(workspace_path=proj_empty) is None
        assert pm.get_active_conversation_id(workspace_path=proj_a) == "c1"

def test_get_conversation_transcript_respects_limit():
    with tempfile.TemporaryDirectory() as temp_dir:
        brain_dir = os.path.join(temp_dir, "brain", "conv-limit", ".system_generated", "logs")
        os.makedirs(brain_dir, exist_ok=True)
        transcript_file = os.path.join(brain_dir, "transcript.jsonl")

        with open(transcript_file, "w", encoding="utf-8") as f:
            for i in range(4):
                f.write(json.dumps({"type": "USER_INPUT", "content": f"Msg {i}", "created_at": f"2026-11-26T00:0{i}:00Z"}) + "\n")

        pm = ProjectManager(app_data_dir=temp_dir)
        all_msgs = pm.get_conversation_transcript("conv-limit")
        assert len(all_msgs) == 4
        assert all_msgs[0]["timestamp"] == "2026-11-26T07:00:00+07:00"
        tail_msgs = pm.get_conversation_transcript("conv-limit", limit=2)
        assert len(tail_msgs) == 2
        assert [m["text"] for m in tail_msgs] == ["Msg 2", "Msg 3"]


def test_normalize_workspace_uri_linux_posix_and_windows():
    pm = ProjectManager()
    assert pm._normalize_workspace_uri('["file:///home/agoy/Projects/MyApp"]') == "/home/agoy/Projects/MyApp"
    assert pm._normalize_workspace_uri("file:///opt/work/app/") == "/opt/work/app"
    assert pm._normalize_workspace_uri('["file:///d%3A/Project/AI/APK"]') == r"d:\Project\AI\APK"


def test_list_directories_open_and_create_project():
    with tempfile.TemporaryDirectory() as temp_dir:
        app_data = os.path.join(temp_dir, "appdata")
        workspaces_root = os.path.join(temp_dir, "workspaces")
        existing_dir = os.path.join(workspaces_root, "ExistingRepo")
        os.makedirs(existing_dir, exist_ok=True)
        with open(os.path.join(workspaces_root, "not_a_dir.txt"), "w", encoding="utf-8") as f:
            f.write("ignore")

        pm = ProjectManager(app_data_dir=app_data, initial_workspace=existing_dir)

        listing = pm.list_directories(workspaces_root)
        assert os.path.abspath(listing["current_path"]) == os.path.abspath(workspaces_root)
        assert [d["name"] for d in listing["directories"]] == ["ExistingRepo"]
        assert len(listing["roots"]) >= 1

        # Open a second existing folder and verify it persists in list_projects() even without SQLite DB
        second_dir = os.path.join(workspaces_root, "SecondRepo")
        os.makedirs(second_dir, exist_ok=True)
        opened = pm.open_project(second_dir)
        assert opened["name"] == "SecondRepo"
        assert os.path.abspath(pm.active_workspace) == os.path.abspath(second_dir)
        assert any(p["name"] == "SecondRepo" and p["is_active"] for p in pm.list_projects())

        # Missing folder raises ValueError
        with pytest.raises(ValueError):
            pm.open_project(os.path.join(workspaces_root, "MissingFolder"))

        # Create a brand new project folder
        created = pm.create_project(workspaces_root, "BrandNewApp")
        expected_new = os.path.abspath(os.path.join(workspaces_root, "BrandNewApp"))
        assert os.path.isdir(expected_new)
        assert created["name"] == "BrandNewApp"
        assert os.path.abspath(pm.active_workspace) == expected_new

        # Duplicate creation raises FileExistsError
        with pytest.raises(FileExistsError):
            pm.create_project(workspaces_root, "BrandNewApp")

        # Invalid or traversal project names raise ValueError
        for bad_name in ("", "   ", "..", ".", "bad/name", r"bad\name", "foo:bar"):
            with pytest.raises(ValueError):
                pm.create_project(workspaces_root, bad_name)
