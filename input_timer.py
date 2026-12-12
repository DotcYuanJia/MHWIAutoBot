"""One short-lived, private timer per polling thread. Does not change system timer resolution."""
import ctypes as ct
import math
import os
import time


class InputTimer:
    def __init__(self, enabled=True):
        self.handle = None
        if not enabled or os.name != "nt":
            return
        dll = ct.WinDLL("kernel32.dll", use_last_error=True, winmode=0x800)
        create = dll.CreateWaitableTimerExW
        create.argtypes = (ct.c_void_p, ct.c_wchar_p, ct.c_uint32, ct.c_uint32)
        create.restype = ct.c_void_p
        self.arm = dll.SetWaitableTimer
        self.arm.argtypes = (ct.c_void_p, ct.POINTER(ct.c_int64), ct.c_long,
                             ct.c_void_p, ct.c_void_p, ct.c_int)
        self.arm.restype = ct.c_int
        self.wait = dll.WaitForSingleObject
        self.wait.argtypes = (ct.c_void_p, ct.c_uint32)
        self.wait.restype = ct.c_uint32
        self.release = dll.CloseHandle
        self.release.argtypes = (ct.c_void_p,)
        self.release.restype = ct.c_int
        # CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, SYNCHRONIZE | TIMER_MODIFY_STATE.
        # Older Windows builds can decline this flag. Leave time.sleep available.
        self.handle = create(None, None, 0x2, 0x100002)

    def sleep(self, seconds):
        if not 0 < seconds <= 1:
            raise ValueError("Expected a short positive wait")
        if self.handle is None:
            time.sleep(seconds)
            return
        due = ct.c_int64(-math.ceil(seconds * 10_000_000))
        if not self.arm(self.handle, ct.byref(due), 0, None, None, 0):
            raise ct.WinError(ct.get_last_error())
        status = self.wait(self.handle, math.ceil(seconds * 1000) + 100)
        if status == 0xFFFFFFFF:
            raise ct.WinError(ct.get_last_error())
        if status != 0:
            raise TimeoutError("Input timer failed to signal")

    def close(self):
        if self.handle is not None:
            self.release(self.handle)
            self.handle = None

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
