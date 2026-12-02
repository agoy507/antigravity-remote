import time
import secrets
import re
import threading
from typing import Optional, Callable

class PinManager:
    """Manages ephemeral or semi-permanent 6-digit numeric pairing PINs with lockout protection.
    Thread-safe across multiple concurrent worker threads."""

    def __init__(
        self,
        ttl_seconds: int = 300,
        max_attempts: int = 5,
        lockout_seconds: int = 900,
        semi_permanent: bool = True,
        initial_pin: Optional[str] = None,
        on_pin_changed: Optional[Callable[[str], None]] = None,
    ):
        self.ttl_seconds = ttl_seconds
        self.max_attempts = max_attempts
        self.lockout_seconds = lockout_seconds
        self.semi_permanent = semi_permanent
        self.on_pin_changed = on_pin_changed
        self._lock = threading.RLock()
        self._current_pin: Optional[str] = initial_pin
        self._created_at: float = time.time() if initial_pin else 0.0
        self._failed_attempts: int = 0
        self._locked_until: float = 0.0

    def is_locked(self) -> bool:
        with self._lock:
            if self._locked_until > 0 and time.time() < self._locked_until:
                return True
            if self._locked_until > 0 and time.time() >= self._locked_until:
                self._locked_until = 0.0
                self._failed_attempts = 0
            return False

    def get_active_pin(self) -> Optional[str]:
        """Returns the current valid PIN, or None if expired or locked."""
        with self._lock:
            if self.is_locked():
                return None
            if not self._current_pin:
                return None
            if self.semi_permanent:
                return self._current_pin
            if time.time() - self._created_at <= self.ttl_seconds:
                return self._current_pin
            self._current_pin = None
            return None

    def set_pin(self, new_pin: str, force: bool = True) -> str:
        """Sets an explicit 6-digit numeric PIN. If force=True, clears any active lockout."""
        with self._lock:
            if not force and self.is_locked():
                raise PermissionError("PIN manager is temporarily locked due to excessive failed attempts")
            clean = str(new_pin).strip()
            if not re.match(r"^\d{6}$", clean):
                raise ValueError("PIN must be exactly 6 digits (000000 - 999999)")
            self._current_pin = clean
            self._created_at = time.time()
            self._failed_attempts = 0
            self._locked_until = 0.0  # Clear lockout when PC owner explicitly sets PIN
            if self.on_pin_changed:
                self.on_pin_changed(clean)
            return clean

    def generate_pin(self, force: bool = True) -> str:
        """Generates a new secure 6-digit numeric PIN. If force=True, clears any active lockout."""
        with self._lock:
            if not force and self.is_locked():
                raise PermissionError("PIN manager is temporarily locked due to excessive failed attempts")
            
            # 6-digit zero-padded number between 000000 and 999999
            pin_num = secrets.randbelow(1_000_000)
            self._current_pin = f"{pin_num:06d}"
            self._created_at = time.time()
            self._failed_attempts = 0
            self._locked_until = 0.0  # Clear lockout when PC owner generates new PIN
            if self.on_pin_changed:
                self.on_pin_changed(self._current_pin)
            return self._current_pin

    def verify_pin(self, candidate_pin: str) -> bool:
        """Verifies candidate PIN using constant-time comparison."""
        with self._lock:
            if self.is_locked():
                return False

            if not self._current_pin:
                return False

            # Check expiration (only applies if NOT semi-permanent)
            if not self.semi_permanent and (time.time() - self._created_at > self.ttl_seconds):
                self._current_pin = None
                return False

            if secrets.compare_digest(self._current_pin, candidate_pin):
                # Valid PIN
                if not self.semi_permanent:
                    # Ephemeral mode: invalidate so it cannot be reused
                    self._current_pin = None
                self._failed_attempts = 0
                return True

            self._failed_attempts += 1
            if self._failed_attempts >= self.max_attempts:
                self._locked_until = time.time() + self.lockout_seconds
                if not self.semi_permanent:
                    self._current_pin = None

            return False
