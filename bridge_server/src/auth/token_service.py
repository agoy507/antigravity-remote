import hmac
import hashlib
import json
import base64
import time
from typing import Optional, Dict, Any

class TokenService:
    """Issues and cryptographically verifies HMAC-SHA256 session bearer tokens."""

    def __init__(self, secret: str, token_ttl_seconds: int = 86400):
        self._secret = secret.encode("utf-8")
        self.token_ttl_seconds = token_ttl_seconds

    def issue_token(self, device_id: str, device_name: str) -> str:
        """Issues a base64-encoded signed bearer token."""
        now = int(time.time())
        payload = {
            "device_id": device_id,
            "device_name": device_name,
            "iat": now,
            "exp": now + self.token_ttl_seconds
        }
        payload_bytes = json.dumps(payload, separators=(',', ':')).encode("utf-8")
        signature = hmac.new(self._secret, payload_bytes, hashlib.sha256).digest()

        encoded_payload = base64.urlsafe_b64encode(payload_bytes).decode("ascii").rstrip("=")
        encoded_sig = base64.urlsafe_b64encode(signature).decode("ascii").rstrip("=")
        return f"{encoded_payload}.{encoded_sig}"

    def verify_token(self, token: str) -> Optional[Dict[str, Any]]:
        """Verifies token integrity and expiration. Returns payload dict or None."""
        if not token or "." not in token:
            return None

        try:
            parts = token.split(".")
            if len(parts) != 2:
                return None
            
            encoded_payload, encoded_sig = parts

            # Restore padding
            payload_padding = 4 - (len(encoded_payload) % 4)
            if payload_padding < 4:
                encoded_payload += "=" * payload_padding

            sig_padding = 4 - (len(encoded_sig) % 4)
            if sig_padding < 4:
                encoded_sig += "=" * sig_padding

            payload_bytes = base64.urlsafe_b64decode(encoded_payload.encode("ascii"))
            expected_sig = base64.urlsafe_b64decode(encoded_sig.encode("ascii"))

            computed_sig = hmac.new(self._secret, payload_bytes, hashlib.sha256).digest()
            if not hmac.compare_digest(computed_sig, expected_sig):
                return None

            payload = json.loads(payload_bytes.decode("utf-8"))
            now = int(time.time())
            if now > payload.get("exp", 0):
                return None

            return payload
        except Exception:
            return None
