import time
import pytest
from antigravity_remote.bridge_server.src.auth.pin_manager import PinManager
from antigravity_remote.bridge_server.src.auth.token_service import TokenService
from antigravity_remote.bridge_server.src.auth.bridge_config import BridgeConfigManager

def test_pin_manager_generates_valid_pin():
    pm = PinManager(ttl_seconds=120)
    pin = pm.generate_pin()
    assert len(pin) == 6
    assert pin.isdigit()
    assert pm.verify_pin(pin) is True

def test_pin_manager_rejects_invalid_pin():
    pm = PinManager(ttl_seconds=120)
    pin = pm.generate_pin()
    assert pm.verify_pin("000000" if pin != "000000" else "111111") is False

def test_pin_manager_lockout_after_max_attempts():
    pm = PinManager(ttl_seconds=120, max_attempts=3)
    pin = pm.generate_pin()
    wrong_pin = "999999" if pin != "999999" else "888888"
    
    assert pm.verify_pin(wrong_pin) is False
    assert pm.verify_pin(wrong_pin) is False
    assert pm.verify_pin(wrong_pin) is False
    
    # 4th attempt should raise lockout or return False due to lock
    assert pm.is_locked() is True
    assert pm.verify_pin(pin) is False  # Even correct pin is rejected when locked

def test_token_service_issues_and_validates():
    ts = TokenService(secret="test_secret_key_1234567890_abcdef")
    token = ts.issue_token(device_id="dev-123", device_name="Test Phone")
    assert token is not None
    assert len(token) > 20
    
    payload = ts.verify_token(token)
    assert payload is not None
    assert payload["device_id"] == "dev-123"
    assert payload["device_name"] == "Test Phone"

def test_token_service_rejects_tampered_token():
    ts = TokenService(secret="test_secret_key_1234567890_abcdef")
    token = ts.issue_token(device_id="dev-123", device_name="Test Phone")
    tampered = token[:-4] + "fake"
    assert ts.verify_token(tampered) is None

def test_pin_manager_semi_permanent_retention():
    pm = PinManager(semi_permanent=True, initial_pin="123456")
    assert pm.get_active_pin() == "123456"
    assert pm.verify_pin("123456") is True
    # In semi-permanent mode, PIN remains valid and active after verification
    assert pm.get_active_pin() == "123456"
    assert pm.verify_pin("123456") is True

def test_pin_manager_set_custom_pin():
    pm = PinManager(semi_permanent=True)
    pm.set_pin("654321")
    assert pm.get_active_pin() == "654321"
    assert pm.verify_pin("654321") is True

    # Invalid lengths or non-digits must raise ValueError
    with pytest.raises(ValueError):
        pm.set_pin("12345")
    with pytest.raises(ValueError):
        pm.set_pin("1234567")
    with pytest.raises(ValueError):
        pm.set_pin("abcdef")

def test_bridge_config_manager_persistence(tmp_path):
    config_file = tmp_path / "bridge_config.json"
    bcm = BridgeConfigManager(config_path=str(config_file))
    
    pin = bcm.get_or_create_pin()
    assert len(pin) == 6
    assert pin.isdigit()
    
    secret = bcm.get_or_create_secret_key()
    assert len(secret) >= 32

    # Reload from disk into a fresh instance
    bcm2 = BridgeConfigManager(config_path=str(config_file))
    assert bcm2.get_or_create_pin() == pin
    assert bcm2.get_or_create_secret_key() == secret

    # Set custom PIN
    assert bcm2.set_pin("777888") is True
    bcm3 = BridgeConfigManager(config_path=str(config_file))
    assert bcm3.get_or_create_pin() == "777888"

    # Refresh PIN
    fresh_pin = bcm3.refresh_pin()
    assert fresh_pin != "777888"
    assert len(fresh_pin) == 6
    assert fresh_pin.isdigit()

def test_pin_manager_lockout_cleared_by_owner_override():
    pm = PinManager(ttl_seconds=120, max_attempts=3, lockout_seconds=900)
    pin = pm.generate_pin()
    # Trigger lockout with 3 wrong attempts
    assert pm.verify_pin("000000") is False
    assert pm.verify_pin("000000") is False
    assert pm.verify_pin("000000") is False
    assert pm.is_locked() is True

    # Owner generates fresh PIN -> clears lockout
    new_pin = pm.generate_pin(force=True)
    assert pm.is_locked() is False
    assert pm.verify_pin(new_pin) is True


