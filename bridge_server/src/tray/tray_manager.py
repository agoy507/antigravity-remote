import ctypes
import logging
import os
import sys
import threading
import webbrowser
from typing import Callable, Optional, Any
from PIL import Image, ImageDraw

if sys.platform == "win32":
    from ctypes import wintypes
else:
    wintypes = None

logger = logging.getLogger("antigravity.tray")

# Win32 Constants
SW_HIDE = 0
SW_SHOW = 5
SW_RESTORE = 9
GMEM_MOVEABLE = 0x0002
GMEM_ZEROINIT = 0x0040
CF_UNICODETEXT = 13

WM_NULL = 0x0000
WM_LBUTTONUP = 0x0202
WM_LBUTTONDBLCLK = 0x0203
WM_RBUTTONUP = 0x0205
ASFW_ANY = 0xFFFFFFFF

class TrayManager:
    """
    Manages the Windows System Tray icon, console visibility (Minimize/Hide to Tray),
    pairing PIN copy-to-clipboard, and graceful shutdown.
    """

    def __init__(
        self,
        pin_getter: Callable[[], Optional[str]],
        port: int = 8765,
        on_exit: Optional[Callable[[], None]] = None,
        icon_path: Optional[str] = None,
        pin_refresher: Optional[Callable[[], str]] = None
    ):
        self.pin_getter = pin_getter
        self.port = port
        self.on_exit = on_exit
        self.icon_path = icon_path
        self.pin_refresher = pin_refresher

        self._console_visible: bool = True
        self._running: bool = False
        self._lock = threading.RLock()
        self._ready = threading.Event()
        self._icon = None
        self._thread: Optional[threading.Thread] = None
        self._console_hwnd: int = 0
        self._last_left_click_time: float = 0.0

        self._setup_win32_signatures()
        self._console_hwnd = self._get_console_hwnd()

    def _setup_win32_signatures(self) -> None:
        """Sets explicit restype and argtypes on 64-bit Windows to avoid pointer truncation."""
        if sys.platform != "win32":
            return
        try:
            k32 = ctypes.windll.kernel32
            u32 = ctypes.windll.user32

            k32.GetConsoleWindow.restype = wintypes.HWND

            k32.GlobalAlloc.restype = wintypes.HGLOBAL
            k32.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]

            k32.GlobalLock.restype = ctypes.c_void_p
            k32.GlobalLock.argtypes = [wintypes.HGLOBAL]

            k32.GlobalUnlock.restype = wintypes.BOOL
            k32.GlobalUnlock.argtypes = [wintypes.HGLOBAL]

            k32.GlobalFree.restype = wintypes.HGLOBAL
            k32.GlobalFree.argtypes = [wintypes.HGLOBAL]

            u32.OpenClipboard.restype = wintypes.BOOL
            u32.OpenClipboard.argtypes = [wintypes.HWND]

            u32.CloseClipboard.restype = wintypes.BOOL

            u32.EmptyClipboard.restype = wintypes.BOOL

            u32.SetClipboardData.restype = wintypes.HANDLE
            u32.SetClipboardData.argtypes = [wintypes.UINT, wintypes.HANDLE]

            u32.ShowWindow.restype = wintypes.BOOL
            u32.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]

            u32.SetForegroundWindow.restype = wintypes.BOOL
            u32.SetForegroundWindow.argtypes = [wintypes.HWND]

            u32.AllowSetForegroundWindow.restype = wintypes.BOOL
            u32.AllowSetForegroundWindow.argtypes = [wintypes.DWORD]

            u32.PostMessageW.restype = wintypes.BOOL
            u32.PostMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]

            u32.IsIconic.restype = wintypes.BOOL
            u32.IsIconic.argtypes = [wintypes.HWND]
        except Exception as e:
            logger.debug(f"Failed to configure Win32 signatures: {e}")

    @property
    def is_console_visible(self) -> bool:
        with self._lock:
            return self._console_visible

    def get_current_pin(self) -> Optional[str]:
        try:
            return self.pin_getter()
        except Exception as e:
            logger.debug(f"Error fetching PIN: {e}")
            return None

    def _get_console_hwnd(self) -> int:
        if sys.platform != "win32":
            return 0
        try:
            return ctypes.windll.kernel32.GetConsoleWindow() or 0
        except Exception as e:
            logger.debug(f"Failed to get console window handle: {e}")
            return 0

    def _show_window(self, hwnd: int, cmd: int) -> bool:
        if sys.platform != "win32" or not hwnd:
            return False
        try:
            user32 = ctypes.windll.user32
            user32.ShowWindow(hwnd, cmd)
            if cmd in (SW_SHOW, SW_RESTORE):
                user32.SetForegroundWindow(hwnd)
            return True
        except Exception as e:
            logger.error(f"ShowWindow failed: {e}")
            return False

    def hide_console(self) -> bool:
        """Hides the console window to the System Tray."""
        with self._lock:
            if not self._console_hwnd:
                self._console_hwnd = self._get_console_hwnd()
            if self._console_hwnd:
                self._show_window(self._console_hwnd, SW_HIDE)
            self._console_visible = False

        if self._icon and hasattr(self._icon, "update_menu"):
            try:
                self._icon.update_menu()
            except Exception:
                pass

        logger.info("Console window hidden to System Tray.")
        self.notify("Console disembunyikan ke System Tray. Klik dua kali ikon tray untuk membuka kembali.", "Antigravity Bridge")
        return True

    def show_console(self) -> bool:
        """Restores and brings the console window to the foreground."""
        with self._lock:
            if not self._console_hwnd:
                self._console_hwnd = self._get_console_hwnd()
            if self._console_hwnd:
                self._show_window(self._console_hwnd, SW_RESTORE)
            self._console_visible = True

        if self._icon and hasattr(self._icon, "update_menu"):
            try:
                self._icon.update_menu()
            except Exception:
                pass

        logger.info("Console window restored from System Tray.")
        return True

    def toggle_console(self) -> bool:
        """Toggles between shown and hidden console states."""
        with self._lock:
            currently_visible = self._console_visible
        if currently_visible:
            return self.hide_console()
        else:
            return self.show_console()

    def copy_pin_to_clipboard(self) -> bool:
        """Copies the active 6-digit pairing PIN to the Windows clipboard."""
        pin = self.get_current_pin()
        if not pin:
            self.notify("Tidak ada PIN pairing aktif atau PIN sudah kadaluarsa.", "Antigravity Bridge")
            return False

        copied = False
        # Try win32clipboard first
        try:
            import win32clipboard
            import win32con
            win32clipboard.OpenClipboard()
            try:
                win32clipboard.EmptyClipboard()
                win32clipboard.SetClipboardText(str(pin), win32con.CF_UNICODETEXT)
                copied = True
            finally:
                win32clipboard.CloseClipboard()
        except Exception as e:
            logger.debug(f"win32clipboard copy failed: {e}")

        # Fallback to ctypes Win32 API with explicit 64-bit pointers and memory safety
        if not copied and sys.platform == "win32":
            try:
                user32 = ctypes.windll.user32
                kernel32 = ctypes.windll.kernel32
                if user32.OpenClipboard(None):
                    try:
                        user32.EmptyClipboard()
                        encoded = str(pin).encode('utf-16-le') + b'\x00\x00'
                        h_mem = kernel32.GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, len(encoded))
                        if h_mem:
                            p_mem = kernel32.GlobalLock(h_mem)
                            if p_mem:
                                ctypes.memmove(p_mem, encoded, len(encoded))
                                kernel32.GlobalUnlock(h_mem)
                                if user32.SetClipboardData(CF_UNICODETEXT, h_mem):
                                    copied = True
                                else:
                                    kernel32.GlobalFree(h_mem)
                            else:
                                kernel32.GlobalFree(h_mem)
                    finally:
                        user32.CloseClipboard()
            except Exception as e:
                logger.debug(f"ctypes clipboard copy fallback failed: {e}")

        if copied:
            self.notify(f"PIN [{pin}] berhasil disalin ke clipboard!", "Antigravity Bridge")
            logger.info(f"PIN {pin} copied to clipboard.")
            return True
        else:
            self.notify(f"PIN Saat Ini: {pin}", "Antigravity Bridge")
            return False

    def open_status_page(self) -> None:
        """Opens the bridge web dashboard/status page in the default web browser."""
        url = f"http://127.0.0.1:{self.port}/"
        try:
            webbrowser.open(url)
        except Exception as e:
            logger.error(f"Failed to open browser URL {url}: {e}")

    def create_icon_image(self) -> Image.Image:
        """Generates a high-quality 64x64 Antigravity branded tray icon."""
        if self.icon_path and os.path.exists(self.icon_path):
            try:
                with Image.open(self.icon_path) as img:
                    return img.convert("RGBA").resize((64, 64), Image.Resampling.LANCZOS)
            except Exception as e:
                logger.debug(f"Failed to load icon from {self.icon_path}: {e}")

        # Fallback: Generate custom high-resolution Antigravity icon
        img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)

        # Outer dark circle
        draw.ellipse((2, 2, 62, 62), fill=(15, 23, 42, 255), outline=(56, 189, 248, 255), width=2)
        # Inner cyan ring
        draw.ellipse((14, 14, 50, 50), outline=(14, 165, 233, 220), width=3)
        # Center glowing cyan core
        draw.ellipse((24, 24, 40, 40), fill=(56, 189, 248, 255))

        return img

    def notify(self, message: str, title: str = "Antigravity Bridge") -> None:
        """Shows a Windows system notification balloon if tray icon is active (non-blocking)."""
        def _do_notify():
            if self._icon and hasattr(self._icon, "notify"):
                try:
                    self._icon.notify(message, title)
                except Exception as e:
                    logger.debug(f"Tray notification failed: {e}")

        threading.Thread(target=_do_notify, name="TrayNotifyThread", daemon=True).start()

    def exit_app(self) -> None:
        """Stops tray icon and signals application shutdown gracefully."""
        logger.info("Exit requested from System Tray.")
        self.stop()
        if self.on_exit:
            try:
                self.on_exit()
            except Exception as e:
                logger.error(f"Error executing on_exit callback: {e}")
        else:
            # Fallback process exit
            os._exit(0)

    def _refresh_pin_action(self) -> None:
        """Invokes pin_refresher to generate a new PIN, displays notification and updates menu."""
        if self.pin_refresher:
            try:
                new_pin = self.pin_refresher()
                self.notify(f"PIN Baru: [{new_pin}] (Semi-Permanen)", "Antigravity Bridge")
                if self._icon and hasattr(self._icon, "update_menu"):
                    self._icon.update_menu()
            except Exception as e:
                logger.error(f"Failed to refresh PIN: {e}")

    def _build_menu(self) -> Any:
        import pystray
        from pystray import MenuItem as item

        menu_items = [
            item(lambda text: f"Antigravity Bridge (: {self.port})", None, enabled=False),
            pystray.Menu.SEPARATOR,
            item(
                lambda text: f"PIN: [{self.get_current_pin() or 'Expired/None'}] (Klik untuk Salin)",
                lambda icon, it: self.copy_pin_to_clipboard()
            ),
        ]

        if self.pin_refresher:
            menu_items.append(
                item("Acak PIN Baru", lambda icon, it: self._refresh_pin_action())
            )

        menu_items.extend([
            pystray.Menu.SEPARATOR,
            item(
                lambda text: "Tampilkan Jendela Console" if not self.is_console_visible else "Sembunyikan ke Tray (Minimize)",
                lambda icon, it: self.toggle_console(),
                default=True
            ),
            item("Buka Web Dashboard / Ganti PIN", lambda icon, it: self.open_status_page()),
            pystray.Menu.SEPARATOR,
            item("Keluar (Exit)", lambda icon, it: self.exit_app())
        ])

        return pystray.Menu(*menu_items)

    def _handle_left_click(self) -> bool:
        """Handles single and double left click with a 400ms debounce to prevent toggle bouncing."""
        import time
        now = time.time()
        with self._lock:
            if now - self._last_left_click_time < 0.4:
                return False
            self._last_left_click_time = now
        threading.Thread(target=self.toggle_console, name="TrayToggleThread", daemon=True).start()
        return True

    def _on_tray_notify(self, wparam: int, lparam: int, orig_notify: Optional[Callable[[int, int], Any]] = None) -> int:
        """Custom Win32 notification dispatcher for system tray messages."""
        if lparam in (WM_LBUTTONUP, WM_LBUTTONDBLCLK):
            self._handle_left_click()
            return 0
        elif lparam == WM_RBUTTONUP:
            if sys.platform == "win32":
                try:
                    ctypes.windll.user32.AllowSetForegroundWindow(ASFW_ANY)
                except Exception:
                    pass
            res = orig_notify(wparam, lparam) if orig_notify else 0
            if sys.platform == "win32" and self._icon and hasattr(self._icon, "_hwnd"):
                try:
                    ctypes.windll.user32.PostMessageW(self._icon._hwnd, WM_NULL, 0, 0)
                except Exception:
                    pass
            return res or 0
        else:
            return (orig_notify(wparam, lparam) if orig_notify else 0) or 0

    def _start_minimize_monitor(self) -> None:
        """Background thread that monitors the console window.
        When the user clicks the standard Windows Minimize button (_), automatically
        hides the console to the System Tray instead of leaving it in the Taskbar."""
        import time

        def _monitor():
            while self._running:
                time.sleep(0.2)
                with self._lock:
                    if not self._console_hwnd:
                        self._console_hwnd = self._get_console_hwnd()
                    hwnd = self._console_hwnd
                    is_vis = self._console_visible

                if hwnd and is_vis and sys.platform == "win32":
                    try:
                        # IsIconic returns True if the window is currently minimized by user
                        if ctypes.windll.user32.IsIconic(hwnd):
                            logger.info("Console window minimized by user -> Automatically hiding to System Tray.")
                            self.hide_console()
                    except Exception as e:
                        logger.debug(f"Minimize monitor error: {e}")

        threading.Thread(target=_monitor, name="ConsoleMinimizeMonitor", daemon=True).start()

    def start(self, timeout: float = 3.0) -> bool:
        """Starts the system tray icon in a dedicated daemon thread and waits until ready."""
        if sys.platform != "win32":
            logger.info("System Tray is only enabled on Windows platforms.")
            return False

        self._running = True
        self._start_minimize_monitor()

        def _run():
            try:
                import pystray
                icon_img = self.create_icon_image()
                menu = self._build_menu()
                self._icon = pystray.Icon(
                    "antigravity_bridge",
                    icon_img,
                    f"Antigravity Remote Bridge (: {self.port})",
                    menu
                )

                # Custom message handler to support reliable double-click,
                # single-click debounce, and foreground activation for right-click menu
                try:
                    import pystray._util.win32 as pwin32
                    orig_notify = self._icon._on_notify

                    def _custom_notify(wparam, lparam):
                        return self._on_tray_notify(wparam, lparam, orig_notify)

                    if hasattr(self._icon, "_message_handlers") and hasattr(pwin32, "WM_NOTIFY"):
                        self._icon._message_handlers[pwin32.WM_NOTIFY] = _custom_notify
                    self._icon._on_notify = _custom_notify
                except Exception as e:
                    logger.debug(f"Failed to hook custom tray notify handler: {e}")

                def _on_setup(icon):
                    # In pystray, passing custom setup requires explicitly setting visible = True
                    icon.visible = True
                    self._ready.set()

                logger.info("System Tray icon running.")
                self._icon.run(setup=_on_setup)
            except Exception as e:
                logger.error(f"Error running System Tray icon: {e}", exc_info=True)
                self._ready.set()

        self._thread = threading.Thread(target=_run, name="AntigravityTrayThread", daemon=True)
        self._thread.start()
        return self._ready.wait(timeout=timeout)

    def stop(self) -> None:
        """Stops the system tray icon."""
        self._running = False
        if self._icon:
            try:
                self._icon.stop()
                self._icon = None
            except Exception as e:
                logger.debug(f"Error stopping tray icon: {e}")
