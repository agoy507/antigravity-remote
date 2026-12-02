import pytest
from unittest.mock import MagicMock, patch
from PIL import Image
from antigravity_remote.bridge_server.src.tray.tray_manager import TrayManager

def test_tray_manager_initialization():
    pin_getter = MagicMock(return_value="123456")
    tm = TrayManager(pin_getter=pin_getter, port=8765)
    
    assert tm.port == 8765
    assert tm.get_current_pin() == "123456"
    assert tm.is_console_visible is True

def test_tray_manager_icon_generation():
    tm = TrayManager(pin_getter=lambda: "999999")
    img = tm.create_icon_image()
    
    assert isinstance(img, Image.Image)
    assert img.size == (64, 64)
    assert img.mode == "RGBA"

def test_tray_manager_toggle_console():
    tm = TrayManager(pin_getter=lambda: "123456")
    
    with patch.object(tm, "_get_console_hwnd", return_value=12345):
        with patch.object(tm, "_show_window", return_value=True):
            # Initially visible -> hide
            tm.hide_console()
            assert tm.is_console_visible is False
            
            # Now hidden -> show
            tm.show_console()
            assert tm.is_console_visible is True
            
            # Toggle
            tm.toggle_console()
            assert tm.is_console_visible is False

def test_tray_manager_copy_pin_win32():
    tm = TrayManager(pin_getter=lambda: "654321")
    with patch.dict("sys.modules", {"win32clipboard": MagicMock(), "win32con": MagicMock()}):
        import win32clipboard
        success = tm.copy_pin_to_clipboard()
        assert success is True
        win32clipboard.OpenClipboard.assert_called_once()
        win32clipboard.CloseClipboard.assert_called_once()

def test_tray_manager_open_dashboard():
    tm = TrayManager(pin_getter=lambda: "123456", port=8765)
    with patch("webbrowser.open") as mock_open:
        tm.open_status_page()
        mock_open.assert_called_once_with("http://127.0.0.1:8765/")

def test_tray_manager_notify():
    import time
    tm = TrayManager(pin_getter=lambda: "123456")
    mock_icon = MagicMock()
    tm._icon = mock_icon
    tm.notify("Test Message", "Test Title")
    time.sleep(0.1)
    mock_icon.notify.assert_called_once_with("Test Message", "Test Title")

def test_tray_manager_no_deadlock_on_reentrant_access():
    tm = TrayManager(pin_getter=lambda: "123456")
    mock_icon = MagicMock()
    tm._icon = mock_icon
    
    with patch.object(tm, "_get_console_hwnd", return_value=12345):
        with patch.object(tm, "_show_window", return_value=True):
            # Calling hide_console should safely invoke update_menu without deadlock
            tm.hide_console()
            assert tm.is_console_visible is False
            mock_icon.update_menu.assert_called()

            # Calling show_console should also safely invoke update_menu without deadlock
            tm.show_console()
            assert tm.is_console_visible is True

def test_tray_manager_exit_app():
    exit_called = []
    tm = TrayManager(pin_getter=lambda: "123456", on_exit=lambda: exit_called.append(True))
    tm.exit_app()
    assert len(exit_called) == 1

def test_tray_manager_menu_builder():
    tm = TrayManager(pin_getter=lambda: "123456", port=8765)
    try:
        import pystray  # noqa: F401
        menu = tm._build_menu()
    except ImportError:
        fake_pystray = MagicMock()
        fake_pystray.Menu.side_effect = lambda *items: MagicMock(items=items)
        with patch.dict("sys.modules", {"pystray": fake_pystray}):
            menu = tm._build_menu()
    assert menu is not None
    assert len(menu.items) >= 5

def test_tray_manager_left_click_debounce():
    tm = TrayManager(pin_getter=lambda: "123456")
    with patch.object(tm, "toggle_console") as mock_toggle:
        # First click: accepted
        res1 = tm._handle_left_click()
        assert res1 is True
        
        # Immediate second click (<400ms): rejected (debounced)
        res2 = tm._handle_left_click()
        assert res2 is False

def test_tray_manager_on_tray_notify_dispatch():
    from antigravity_remote.bridge_server.src.tray.tray_manager import (
        WM_LBUTTONUP, WM_LBUTTONDBLCLK, WM_RBUTTONUP
    )
    tm = TrayManager(pin_getter=lambda: "123456")
    
    with patch.object(tm, "_handle_left_click") as mock_left:
        # Test WM_LBUTTONUP
        ret = tm._on_tray_notify(0, WM_LBUTTONUP)
        assert ret == 0
        mock_left.assert_called_once()
        
        # Test WM_LBUTTONDBLCLK
        ret = tm._on_tray_notify(0, WM_LBUTTONDBLCLK)
        assert ret == 0
        assert mock_left.call_count == 2
        
    mock_orig = MagicMock(return_value=1)
    ret_right = tm._on_tray_notify(0, WM_RBUTTONUP, orig_notify=mock_orig)
    mock_orig.assert_called_once_with(0, WM_RBUTTONUP)
    assert ret_right == 1

def test_tray_manager_pin_refresher_action():
    refresher = MagicMock(return_value="987654")
    tm = TrayManager(pin_getter=lambda: "123456", pin_refresher=refresher)
    with patch.object(tm, "notify") as mock_notify:
        tm._refresh_pin_action()
        refresher.assert_called_once()
        mock_notify.assert_called_once()
        assert "987654" in mock_notify.call_args[0][0]

