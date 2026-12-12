"""Own exactly one neutral-by-default Xbox 360 target on the installed ViGEm bus."""
import atexit
import ctypes as ct
from dataclasses import dataclass, astuple
from enum import IntFlag
import time
from gamepad_runtime import client_path


class Button(IntFlag):
    UP = 0x0001
    DOWN = 0x0002
    LEFT = 0x0004
    RIGHT = 0x0008
    MENU = 0x0010
    VIEW = 0x0020
    LS = 0x0040
    RS = 0x0080
    LB = 0x0100
    RB = 0x0200
    A = 0x1000
    B = 0x2000
    X = 0x4000
    Y = 0x8000


@dataclass(frozen=True)
class Report:
    buttons: int = 0
    lt: int = 0
    rt: int = 0
    lx: int = 0
    ly: int = 0
    rx: int = 0
    ry: int = 0

    def __post_init__(self):
        bounds = ((0, 0xFFFF), (0, 255), (0, 255)) + ((-32768, 32767),) * 4
        if not all(isinstance(v, int) and not isinstance(v, bool) and a <= v <= b
                   for v, (a, b) in zip(astuple(self), bounds)) or self.buttons & 0x0C00:
            raise ValueError("Invalid XUSB report")

    def summary(self):
        return {"buttons": [b.name for b in Button if self.buttons & b],
                "lt": self.lt, "rt": self.rt, "left": [self.lx, self.ly], "right": [self.rx, self.ry]}


NEUTRAL = Report()


class _Packet(ct.Structure):
    _fields_ = [("buttons", ct.c_uint16), ("lt", ct.c_uint8), ("rt", ct.c_uint8),
                ("lx", ct.c_int16), ("ly", ct.c_int16), ("rx", ct.c_int16), ("ry", ct.c_int16)]


class _State(ct.Structure):
    _fields_ = [("number", ct.c_uint32), ("pad", _Packet)]


class XInput:
    """Read-only observation via the Windows XInput API, independent of ViGEm."""
    def __init__(self):
        self.dll = ct.WinDLL("xinput1_4.dll", winmode=0x800)
        self.get = self.dll.XInputGetState
        self.get.restype = ct.c_uint32
        self.get.argtypes = (ct.c_uint32, ct.POINTER(_State))

    def read(self, slot):
        if not 0 <= slot < 4:
            raise ValueError("Invalid XInput index")
        state = _State()
        result = self.get(slot, ct.byref(state))
        if result == 1167:
            return None
        if result:
            raise OSError(f"XInputGetState failed ({result})")
        return Report(*(getattr(state.pad, key) for key, _ in _Packet._fields_))

    def slots(self):
        return [i for i in range(4) if self.read(i) is not None]


def _check(code, name):
    if code != 0x20000000:
        raise OSError(f"{name} failed (0x{code:08x}). Check the ViGEmBus installation and free XInput slots.")


def _bind():
    dll = ct.CDLL(str(client_path()), winmode=0x900)
    ptr, rc = ct.c_void_p, ct.c_uint32
    for key, out, args in [
        ("alloc", ptr, ()), ("free", None, (ptr,)), ("connect", rc, (ptr,)),
        ("disconnect", None, (ptr,)), ("target_x360_alloc", ptr, ()), ("target_free", None, (ptr,)),
        ("target_add", rc, (ptr, ptr)), ("target_remove", rc, (ptr, ptr)),
        ("target_x360_update", rc, (ptr, ptr, _Packet)),
        ("target_x360_get_user_index", rc, (ptr, ptr, ct.POINTER(rc)))]:
        fn = getattr(dll, "vigem_" + key)
        fn.argtypes, fn.restype = args, out
    return dll


class XboxTarget:
    def __init__(self, timeout=3.0):
        self.reader = XInput()
        self.before = self.reader.slots()
        if len(self.before) >= 4:
            raise OSError("No free XInput slot")
        self.dll = _bind()
        self.index = None
        self.target = self.client = None
        self.connected = self.attached = False
        try:
            self.client = self.dll.vigem_alloc()
            if not self.client:
                raise OSError("Cannot allocate ViGEm client")
            _check(self.dll.vigem_connect(self.client), "vigem_connect")
            self.connected = True
            self.target = self.dll.vigem_target_x360_alloc()
            if not self.target:
                raise OSError("Cannot allocate Xbox pad")
            result = self.dll.vigem_target_add(self.client, self.target)
            if result == 0xE0000007:
                # First PnP enumeration can outlive the driver's plug-in timeout.
                self.dll.vigem_target_free(self.target)
                self.target = None
                time.sleep(.55)
                self.target = self.dll.vigem_target_x360_alloc()
                if not self.target:
                    raise OSError("Cannot allocate Xbox pad after first enumeration")
                result = self.dll.vigem_target_add(self.client, self.target)
            _check(result, "vigem_target_add")
            self.attached = True
            self.send(NEUTRAL)
            index = ct.c_uint32(4)
            end = time.monotonic() + timeout
            result = 0
            state = None
            # On this bus the first all-zero update is coalesced with a
            # cached report, leaving a nonzero synthetic centre. Prove the
            # assigned slot with a sub-deadzone one-count edge before zero.
            marker = Report(lx=1, ly=-1, rx=1, ry=-1)
            marked = None
            while time.monotonic() < end:
                result = self.dll.vigem_target_x360_get_user_index(self.client, self.target, ct.byref(index))
                if result == 0x20000000 and index.value < 4 and index.value not in self.before:
                    state = self.reader.read(index.value)
                    if state == NEUTRAL and marked == index.value:
                        self.index = index.value
                        break
                    if state is not None:
                        if state == marker:
                            marked = index.value
                            self.send(NEUTRAL)
                        elif marked is None:
                            self.send(marker)
                        else:
                            self.send(NEUTRAL)
                time.sleep(.04)
            if self.index is None:
                raise OSError(f"Could not verify owned XInput slot (before={self.before}, "
                              f"after={self.reader.slots()}, result=0x{result:08x}, slot={index.value}, value={state})")
        except BaseException:
            self.close()
            raise
        atexit.register(self.close)

    def send(self, value):
        if not self.attached or not isinstance(value, Report):
            raise OSError("Xbox target not attached or invalid state")
        _check(self.dll.vigem_target_x360_update(self.client, self.target, _Packet(*astuple(value))),
               "vigem_target_x360_update")

    def close(self):
        atexit.unregister(self.close)
        if not self.client:
            return
        try:
            if self.attached:
                try:
                    self.send(NEUTRAL)
                finally:
                    self.attached = False
                    _check(self.dll.vigem_target_remove(self.client, self.target), "vigem_target_remove")
        finally:
            if self.target:
                self.dll.vigem_target_free(self.target)
                self.target = None
            if self.connected:
                self.dll.vigem_disconnect(self.client)
                self.connected = False
            self.dll.vigem_free(self.client)
            self.client = None

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
