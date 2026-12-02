import io
import os
from starlette.testclient import TestClient
from antigravity_remote.bridge_server.main import app, token_service, project_manager

client = TestClient(app)

def test_upload_unauthorized():
    # 401 if no Authorization header
    res = client.post("/api/v1/upload", files={"file": ("test.png", b"fake image bytes", "image/png")})
    assert res.status_code == 401

def test_upload_file_success():
    token = token_service.issue_token("device-test", "Test Phone")
    headers = {"Authorization": f"Bearer {token}"}

    file_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR..."
    created_path = None
    try:
        res = client.post(
            "/api/v1/upload",
            files={"file": ("screenshot.png", io.BytesIO(file_bytes), "image/png")},
            headers=headers
        )
        assert res.status_code == 200
        data = res.json()
        assert data["success"] is True
        payload = data["data"]
        assert payload["original_name"] == "screenshot.png"
        assert payload["is_image"] is True
        assert "uploads" in payload["rel_path"]
        created_path = payload["server_path"]
        assert os.path.exists(created_path)

        # Test downloading/viewing the uploaded file
        get_res = client.get(f"/api/v1/uploads/{payload['filename']}", headers=headers)
        assert get_res.status_code == 200
        assert get_res.content == file_bytes

        # Negative checks for download
        assert client.get(f"/api/v1/uploads/{payload['filename']}").status_code == 401
        assert client.get("/api/v1/uploads/non_existent_file.png", headers=headers).status_code == 404
        assert client.get("/api/v1/uploads/..", headers=headers).status_code in (400, 403, 404)
    finally:
        if created_path and os.path.exists(created_path):
            try:
                os.remove(created_path)
            except OSError:
                pass

def test_upload_path_traversal_sanitized():
    token = token_service.issue_token("device-test", "Test Phone")
    headers = {"Authorization": f"Bearer {token}"}

    created_path = None
    try:
        res = client.post(
            "/api/v1/upload",
            files={"file": ("../../malicious.txt", io.BytesIO(b"evil content"), "text/plain")},
            headers=headers
        )
        assert res.status_code == 200
        payload = res.json()["data"]
        created_path = payload["server_path"]
        # Path should not contain .. or be outside uploads
        assert ".." not in payload["filename"]
        assert ".." not in payload["server_path"]
        uploads_dir = os.path.abspath(os.path.join(project_manager.active_workspace, "uploads"))
        assert os.path.abspath(payload["server_path"]).startswith(uploads_dir)
    finally:
        if created_path and os.path.exists(created_path):
            try:
                os.remove(created_path)
            except OSError:
                pass
