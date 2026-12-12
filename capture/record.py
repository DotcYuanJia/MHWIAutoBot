from pathlib import Path
import argparse
import json
import time
import subprocess
import threading
import ctypes
import os
import sys
if os.environ.get("ORANGE_CAPTURE_LIBS"):
    sys.path.insert(0,os.environ["ORANGE_CAPTURE_LIBS"])
import cv2
from windows_capture import WindowsCapture

parser = argparse.ArgumentParser()
parser.add_argument('stem',type=Path)
parser.add_argument('seconds', type=float)
parser.add_argument('fps', type=int)
parser.add_argument('window', type=int)
parser.add_argument('pid', type=int)
args=parser.parse_args()
pid=ctypes.c_ulong()
ctypes.windll.user32.GetWindowThreadProcessId(args.window,ctypes.byref(pid))
if pid.value!=args.pid or pid.value==0:
    raise RuntimeError("Game window identity changed")
path=args.stem
cv2.setNumThreads(3)
capture=WindowsCapture(cursor_capture=False,window_hwnd=args.window)
complete=threading.Event()
start=time.perf_counter()
stats=dict(first=None,frames=0,encoded=0,duplicates=0,delayed=0,encoder="h264_nvenc",
           target_pid=args.pid,source="MonsterHunterWilds.exe window")
cmd=['ffmpeg','-hide_banner','-loglevel','warning','-n','-f','rawvideo','-video_size','1920x1080',
     '-pixel_format','yuv420p','-framerate',str(args.fps),'-i','pipe:0','-an','-c:v','h264_nvenc',
     '-preset','p4','-tune','hq','-rc','vbr','-cq','20','-b:v','16M','-maxrate','32M','-bufsize','36M',
     '-g',str(args.fps*2),'-colorspace','smpte170m','-color_range','tv',str(path.with_suffix('.mkv'))]
encoder=subprocess.Popen(cmd,stdin=subprocess.PIPE,bufsize=8*1024*1024)
def save():
    path.with_suffix('.json').write_text(json.dumps(stats,indent=2))
@capture.event
def on_frame_arrived(frame, control):
    t=frame.timespan/10000000
    if complete.is_set():
        control.stop()
        return
    if frame.width<640 or frame.height<360:
        return
    if stats['first'] is None:
        stats.update(first=t, wall=time.time()-(time.perf_counter()-t), size=[frame.width,frame.height], fps=args.fps)
        save()
    stats['frames']+=1
    tick=round((t-stats['first'])*args.fps)
    copies=tick+1-stats['encoded']
    if copies<1:
        return
    # Client is 16:9. On this PC WGC delivers a 2562x1479 framed
    # window. Also handle full-screen and the other DPI scales.
    border=1 if frame.height-frame.width*9/16>8 else 0
    width=frame.width-2*border
    height=min(frame.height-border,round(width*9/16))
    img=cv2.resize(frame.frame_buffer[frame.height-height-border:frame.height-border,border:border+width],
                   (1920,1080),interpolation=cv2.INTER_LINEAR)
    pixels=cv2.cvtColor(img,cv2.COLOR_BGRA2YUV_I420)
    if time.perf_counter()-t>.2:
        stats['delayed']+=1
    try:
        for _ in range(copies):
            encoder.stdin.write(pixels)
    except BrokenPipeError:
        complete.set()
        control.stop()
        return
    stats['encoded']+=copies
    stats['duplicates']+=copies-1
    stats['last']=t
    if stats['encoded'] % args.fps < copies:
        save()
@capture.event
def on_closed():
    complete.set()
session=capture.start_free_threaded()
try:
    while not session.is_finished() and not complete.wait(.15):
        if time.perf_counter()-start>args.seconds or path.with_suffix('.stop').exists():
            break
finally:
    complete.set()
    if not session.is_finished():
        session.stop()
    encoder.stdin.close()
    stats['result']=encoder.wait()
    save()
    print(stats)
