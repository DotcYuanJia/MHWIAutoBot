"""Short, interruptible Windows input actions for the foreground game."""

import atexit
import ctypes
from autobot.quests import rey_mission
from ctypes import wintypes
import math
from pathlib import Path
import time


class _Mouse(ctypes.Structure):
    _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("data", wintypes.DWORD),
                ("flags", wintypes.DWORD), ("time", wintypes.DWORD), ("extra", ctypes.c_size_t)]


class _Keyboard(ctypes.Structure):
    _fields_ = [("vk", wintypes.WORD), ("scan", wintypes.WORD), ("flags", wintypes.DWORD),
                ("time", wintypes.DWORD), ("extra", ctypes.c_size_t)]


class _Payload(ctypes.Union):
    _fields_ = [("mouse", _Mouse), ("keyboard", _Keyboard)]


class _Input(ctypes.Structure):
    _fields_ = [("kind", wintypes.DWORD), ("data", _Payload)]


# Physical scan codes for the default PC bindings. Mouse buttons use string tokens.
_SCAN = {"escape": 0x01, "tab": 0x0F, "q": 0x10, "w": 0x11, "r": 0x13, "a": 0x1E, "s": 0x1F,
         "d": 0x20, "e": 0x12, "f": 0x21, "m": 0x32,
         "shift": 0x2A, "alt": 0x38, "space": 0x39}
_DIRECTION = {"left": ("a",), "right": ("d",), "back": ("s",), "forward": ("w",),
              "forward_left": ("w", "a"), "forward_right": ("w", "d"),
              "back_left": ("s", "a"), "back_right": ("s", "d")}
_KEYS = {"mount": "tab", "restock": "tab", "dismount": "space", "approach": "w", "attack": "lmb",
         "ride_weapon": "r", "ride_brace": "shift", "ride_knife": "rmb",
         "slinger_shot": "mmb", "sneak_attack": "f",
         "charge": "lmb", "sheathe": "shift", "confirm": "f", "back": "rmb",
         "guard": "r", "focus": "alt", "use_selected": "e", "map": "m", "world_map": "r",
         "secondary": "rmb", "mount_accelerate": "shift", "rescue_mount": "q"}


_RIDE_ACTIONS = {"ride_weapon":"cBattleRideMove", "ride_brace":"cBattleRideDamageLow",
                 "ride_knife":"cBattleRideStart"}


def valid_ride_input(action, obs, phase):
    if action not in _RIDE_ACTIONS:
        return True
    return (phase == "hunt" and isinstance(obs, dict) and rey_mission(obs)
            and obs.get("target_profile") == "rey_dau" and obs.get("playing") is True
            and obs.get("target_found") is True and obs.get("mounted") is False
            and obs.get("hunter_motion_bank_id") == 16
            and obs.get("hunter_action_name") == "app.PlayerCommonAction." + _RIDE_ACTIONS[action])


def _number(value, default):
    if isinstance(value, (int, float)) and math.isfinite(value):
        return float(value)
    return default


class GameWindow:
    """Use the foreground process image, never a partial window title."""
    backend = "readonly"
    def __init__(self, game_exe: Path):
        self.game_exe = game_exe.resolve()
        self._user = ctypes.WinDLL("user32", use_last_error=True)
        self._kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        self._user.GetForegroundWindow.argtypes = []
        self._user.GetForegroundWindow.restype = wintypes.HWND
        self._user.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
        self._kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        self._kernel.OpenProcess.restype = wintypes.HANDLE
        self._kernel.QueryFullProcessImageNameW.argtypes = [
            wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
        self._kernel.CloseHandle.argtypes = [wintypes.HANDLE]

    def foreground(self) -> bool:
        hwnd = self._user.GetForegroundWindow()
        pid = wintypes.DWORD()
        if not hwnd or not self._user.GetWindowThreadProcessId(hwnd, ctypes.byref(pid)):
            return False
        handle = self._kernel.OpenProcess(0x1000, False, pid.value)  # QUERY_LIMITED_INFORMATION
        if not handle:
            return False
        try:
            image = ctypes.create_unicode_buffer(32768)
            size = wintypes.DWORD(len(image))
            if not self._kernel.QueryFullProcessImageNameW(handle, 0, image, ctypes.byref(size)):
                return False
            return Path(image.value) == self.game_exe
        finally:
            self._kernel.CloseHandle(handle)

    def poll(self):
        pass

    def release(self):
        pass

    def close(self):
        pass

    def apply(self, intent, **kwargs):
        raise RuntimeError("Read-only operation cannot send input")


def controller_for(exe: Path, backend="gamepad", *, read_only=False):
    if read_only:
        return GameWindow(exe)
    if backend=="gamepad":
        from gamepad_input import GamepadExecutor
        return GamepadExecutor(exe)
    if backend=="keyboard":
        controller=Executor(exe)
        controller.mouse_counts_per_degree=7.2
        return controller
    raise ValueError(f"Unknown input backend: {backend}")


class Executor(GameWindow):
    """Original keyboard/mouse backend, selected explicitly with --input keyboard."""
    backend = "keyboard"
    def __init__(self, game_exe: Path):
        super().__init__(game_exe)
        self.held = {}
        self._action = None
        self.mouse_counts_per_degree = 3.0
        self._user.SendInput.argtypes = [wintypes.UINT, ctypes.POINTER(_Input), ctypes.c_int]
        self._user.SendInput.restype = wintypes.UINT
        atexit.register(self.release)

    def _send(self, event):
        if self._user.SendInput(1, ctypes.byref(event), ctypes.sizeof(event)) != 1:
            raise ctypes.WinError(ctypes.get_last_error())

    def _key(self, key, down):
        event = _Input()
        if key == "lmb":
            event.data.mouse.flags = 0x0002 if down else 0x0004
        elif key == "rmb":
            event.data.mouse.flags = 0x0008 if down else 0x0010
        elif key == "mmb":
            event.data.mouse.flags = 0x0020 if down else 0x0040
        else:
            event.kind = 1
            event.data.keyboard.scan = _SCAN[key]
            event.data.keyboard.flags = 0x0008 if down else 0x000A  # SCANCODE plus optional KEYUP
        self._send(event)

    def _lift(self, key):
        self._key(key, False)
        del self.held[key]

    def _turn(self, degrees):
        event = _Input()
        event.data.mouse.dx = round(degrees * self.mouse_counts_per_degree)
        event.data.mouse.flags = 0x0001  # relative movement
        if event.data.mouse.dx == 0:
            return False
        self._send(event)
        return True

    def close(self):
        self.release()
        atexit.unregister(self.release)

    def release(self):
        """Release only inputs this executor sent, also after focus has changed."""
        self._action = None
        error = None
        for key in reversed(list(self.held)):
            try:
                self._lift(key)
            except OSError as exc:
                # Keep a failed release pending and try releasing other keys.
                error = exc
        if error:
            raise error

    def poll(self):
        if not self.held:
            return
        if not self.foreground():
            self.release()
            return
        now = time.monotonic()
        for key, end in list(self.held.items()):
            if end <= now:
                self._lift(key)

    def sprinting(self):
        return {"w","shift"}.issubset(self.held)

    def apply(self, intent, *, obs=None, phase="") -> bool:
        """Replace the previous action. Caller supplies each fresh intent once."""
        self.poll()
        if isinstance(intent, str):
            intent = {"action": intent}
        if not isinstance(intent, dict) or not self.foreground():
            self.release()
            return False
        action = intent.get("action", intent.get("kind"))
        if not isinstance(action, str) or not valid_ride_input(action, obs, phase):
            self.release()
            return False
        if action == "next_item":
            self.release()
            event = _Input()
            event.data.mouse.flags = 0x0800  # MOUSEEVENTF_WHEEL
            event.data.mouse.data = (-120) & 0xffffffff
            if self.foreground():
                self._send(event)
                return True
            return False
        if action == "release":
            self.release()
            return True
        if action == "turn":
            self.release()
            degrees = max(-90.0, min(90.0, _number(intent.get("degrees"), 0)))
            return self.foreground() and self._turn(degrees)
        if action == "offset":
            keys = ("lmb", "rmb")
        elif action == "focus_strike":
            keys = ("shift",) if intent.get("focus_active") is True else ("alt", "shift")
        elif action == "tackle":
            source = intent.get("tackle_source")
            if source in ("roll_tackle", "side_tackle"):
                # The same Great Sword action has separate keyboard routes
                # after a drawn roll, a side slash and an active charge.
                keys = ("lmb",) if source == "roll_tackle" else ("rmb",)
            elif source is not None:
                self.release()
                return False
            elif "lmb" in self.held:
                keys = ("lmb", "rmb")
            elif intent.get("confirmed_charge") is True:
                keys = ("rmb",)
            else:
                self.release()
                return False
        elif action in ("strafe", "dodge", "approach", "sprint"):
            direction = intent.get("direction", "forward")
            if intent.get("forward") is True and direction in ("left", "right"):
                direction = "forward_" + direction
            keys = _DIRECTION.get(direction)
            if not keys:
                self.release()
                return False
            if action == "dodge":
                keys += ("shift", "space") if intent.get("dive") is True else ("space",)
            elif intent.get("exit_focus") is True:
                keys += ("alt",)
            elif action == "sprint" or intent.get("sprint") is True:
                keys += ("shift",)
        elif action in _KEYS:
            keys = (_KEYS[action],)
        else:
            self.release()
            return False
        tap_item = action in ("approach", "strafe", "sprint") and intent.get("use_selected") is True
        if tap_item:
            keys += ("e",)
        if action in ("attack", "charge") and intent.get("focus") is True:
            keys = ("alt",) + keys
        if action == "slinger_shot" and intent.get("hold_aim") is True:
            keys = ("alt",) + keys
        draw_keys = ()
        if action in ("attack", "charge"):
            # WEAPON_MOVE_ON samples the movement direction on the LMB edge.
            # Preserve a held chase key and press any new direction before LMB.
            if "draw_direction" in intent:
                draw_keys = _DIRECTION.get(intent["draw_direction"])
                if not draw_keys:
                    self.release()
                    return False
                keys = draw_keys + keys
            elif intent.get("forward") is True:
                keys = ("w",) + keys
        default_duration = 0.15 if action in ("approach", "strafe", "dodge") else 0.085
        limit = 2.9 if action == "charge" else 1.65
        duration = max(0.035, min(limit, _number(intent.get("duration"), default_duration)))
        end = time.monotonic() + duration
        try:
            if self._action == "charge" and action == "attack" and "lmb" in self.held:
                self._lift("lmb")
            for key in reversed(list(self.held)):
                if key not in keys:
                    self._lift(key)
            for key in keys:
                new_press = key not in self.held
                if new_press and not self.foreground():
                    self.release()
                    return False
                # Register before SendInput so Ctrl+C cleanup sees this key.
                self.held[key] = end
                if new_press:
                    self._key(key, True)
            if action == "approach" and intent.get("steer_degrees") is not None:
                if not self.foreground():
                    self.release()
                    return False
                degrees = max(-18.0, min(18.0, _number(intent["steer_degrees"], 0)))
                self._turn(degrees)
            if action == "tackle" and "lmb" in self.held and "rmb" in self.held:
                self.held["lmb"] = min(end, time.monotonic() + 0.055)
            if tap_item:
                self.held["e"] = min(end, time.monotonic() + 0.085)
            if intent.get("exit_focus") and "alt" in self.held:
                self.held["alt"] = min(end, time.monotonic() + 0.08)
            if action == "charge":
                # Direction selects the draw or combo. Only LMB must stay down
                # throughout the charge, so a long hold cannot walk past the part.
                for key in draw_keys or ("w",):
                    if key in self.held:
                        self.held[key] = min(end, time.monotonic() + 0.16)
            self._action = action
        except OSError:
            self.release()
            raise
        return True
