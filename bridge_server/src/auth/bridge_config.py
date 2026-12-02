import json
import logging
import os
import re
import secrets
import threading
from typing import Dict, Any, Optional

logger = logging.getLogger("antigravity.config")

def get_default_config_path() -> str:
    """Returns the standard path for Antigravity bridge persistent configuration."""
    env_path = os.environ.get("BRIDGE_CONFIG_PATH")
    if env_path and env_path.strip():
        return os.path.abspath(env_path.strip())
    gemini_dir = os.path.expanduser(os.path.join("~", ".gemini", "antigravity"))
    return os.path.join(gemini_dir, "bridge_config.json")

class BridgeConfigManager:
    """
    Manages persistent configuration for Antigravity Remote Bridge.
    Persists semi-permanent pairing PIN and JWT secret key so restarts do not
    disconnect paired mobile devices or rotate the PIN.
    Thread-safe across multiple concurrent worker threads.
    """

    def __init__(self, config_path: Optional[str] = None):
        self.config_path = config_path or get_default_config_path()
        self._lock = threading.RLock()
        self._config: Dict[str, Any] = self._load()

    def _load(self) -> Dict[str, Any]:
        """Loads configuration from JSON file, returning empty dict if missing or invalid."""
        if not os.path.exists(self.config_path):
            return {}
        try:
            with open(self.config_path, "r", encoding="utf-8") as f:
                data = json.load(f)
                if isinstance(data, dict):
                    return data
        except Exception as e:
            logger.warning(f"Failed to read bridge config from {self.config_path}: {e}")
        return {}

    def save(self) -> bool:
        """Atomically saves current configuration to disk."""
        with self._lock:
            try:
                parent_dir = os.path.dirname(os.path.abspath(self.config_path))
                os.makedirs(parent_dir, exist_ok=True)
                temp_path = f"{self.config_path}.tmp"
                with open(temp_path, "w", encoding="utf-8") as f:
                    json.dump(self._config, f, indent=2)
                os.replace(temp_path, self.config_path)
                return True
            except Exception as e:
                logger.error(f"Failed to save bridge config to {self.config_path}: {e}")
                return False

    def get_or_create_secret_key(self) -> str:
        """Returns the persistent secret key used for signing JWT tokens."""
        with self._lock:
            env_secret = os.environ.get("BRIDGE_SECRET_KEY")
            if env_secret and len(env_secret.strip()) >= 16:
                return env_secret.strip()

            stored_secret = self._config.get("secret_key")
            if stored_secret and isinstance(stored_secret, str) and len(stored_secret) >= 16:
                return stored_secret

            new_secret = secrets.token_hex(32)
            self._config["secret_key"] = new_secret
            self.save()
            return new_secret

    def get_or_create_pin(self) -> str:
        """Returns the semi-permanent 6-digit numeric pairing PIN."""
        with self._lock:
            env_pin = os.environ.get("BRIDGE_PIN")
            if env_pin and re.match(r"^\d{6}$", env_pin.strip()):
                return env_pin.strip()

            stored_pin = str(self._config.get("pin", "")).strip()
            if re.match(r"^\d{6}$", stored_pin):
                return stored_pin

            new_pin = f"{secrets.randbelow(1_000_000):06d}"
            self._config["pin"] = new_pin
            self._config["semi_permanent_pin"] = True
            self.save()
            return new_pin

    def set_pin(self, new_pin: str) -> bool:
        """Sets a user-defined 6-digit PIN and persists it to disk."""
        with self._lock:
            clean_pin = str(new_pin).strip()
            if not re.match(r"^\d{6}$", clean_pin):
                raise ValueError("PIN must be exactly 6 digits (000000 - 999999)")

            self._config["pin"] = clean_pin
            self._config["semi_permanent_pin"] = True
            return self.save()

    def refresh_pin(self) -> str:
        """Generates and persists a fresh random 6-digit PIN."""
        with self._lock:
            new_pin = f"{secrets.randbelow(1_000_000):06d}"
            self._config["pin"] = new_pin
            self._config["semi_permanent_pin"] = True
            self.save()
            return new_pin

    def is_semi_permanent(self) -> bool:
        """Indicates if the PIN is configured as semi-permanent."""
        with self._lock:
            return bool(self._config.get("semi_permanent_pin", True))

    def get_relay_config(self) -> Dict[str, Any]:
        """Returns persistent outbound Relay tunnel configuration (env overrides disk)."""
        with self._lock:
            env_enabled = os.environ.get("AG_RELAY_ENABLED")
            if env_enabled is not None and env_enabled.strip() != "":
                enabled = env_enabled.strip().lower() in ("1", "true", "yes", "on")
            else:
                enabled = bool(self._config.get("relay_enabled", False))

            env_url = os.environ.get("AG_RELAY_URL")
            relay_url = (
                env_url.strip().rstrip("/")
                if env_url and env_url.strip()
                else str(self._config.get("relay_url", "https://remote.agoy507.my.id/ag")).strip().rstrip("/")
            )

            env_secret = os.environ.get("AG_BRIDGE_SECRET")
            bridge_secret = (
                env_secret.strip()
                if env_secret and env_secret.strip()
                else str(self._config.get("relay_bridge_secret", "")).strip()
            )

            env_bid = os.environ.get("AG_BRIDGE_ID")
            bridge_id = (
                env_bid.strip()
                if env_bid and env_bid.strip()
                else str(self._config.get("relay_bridge_id", "default")).strip() or "default"
            )

            return {
                "enabled": enabled,
                "relay_url": relay_url,
                "bridge_secret": bridge_secret,
                "bridge_id": bridge_id,
            }

    def set_relay_config(
        self,
        enabled: bool,
        relay_url: str,
        bridge_secret: Optional[str] = None,
        bridge_id: str = "default",
    ) -> Dict[str, Any]:
        """Validates and persists outbound Relay tunnel settings atomically."""
        with self._lock:
            clean_url = str(relay_url or "").strip().rstrip("/")
            if clean_url and not re.match(r"^(https?|wss?)://", clean_url, re.IGNORECASE):
                raise ValueError("Relay URL harus diawali http://, https://, ws://, atau wss://")

            clean_id = str(bridge_id or "default").strip() or "default"
            if not re.match(r"^[a-zA-Z0-9_-]{1,64}$", clean_id):
                raise ValueError("Bridge ID hanya boleh berisi huruf, angka, '-' dan '_' (maksimal 64 karakter)")

            if bridge_secret is not None and str(bridge_secret).strip() != "":
                effective_secret = str(bridge_secret).strip()
            else:
                effective_secret = str(self._config.get("relay_bridge_secret", "")).strip()

            if bool(enabled) and (not clean_url or not effective_secret):
                raise ValueError("Relay URL dan Bridge Secret wajib diisi untuk mengaktifkan Relay")

            self._config["relay_enabled"] = bool(enabled)
            self._config["relay_url"] = clean_url
            self._config["relay_bridge_secret"] = effective_secret
            self._config["relay_bridge_id"] = clean_id
            self.save()
            return self.get_relay_config()
