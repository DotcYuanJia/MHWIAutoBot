"""Record just the local Wilds window + its process audio, then start one hunt."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

HERE=Path(__file__).resolve().parent
ROOT=HERE.parent
if not __package__:
    sys.path.insert(0, str(ROOT))
from autobot.quests import DEFAULT_QUEST, REY_EVENTS


def read(file):
    return json.loads(file.read_bytes())


def chapters(folder,trace,offset,duration):
    marks={0:"Depart"}
    added=set()
    def mark(t,key,title):
        if key in added:return
        added.add(key)
        at=max(1,int((t+offset-.85)*1000))
        if at<duration-1000 and at-max(marks)>=4000:marks[at]=title
    if trace:
        with trace.open(encoding="utf-8-sig") as stream:
            for raw in stream:
                try:r=json.loads(raw)
                except ValueError:break
                t=r["elapsed"]
                o=r.get("obs") or {}
                if r.get("phase")=="hunt":mark(t,"hunt","Rey Dau")
                if o.get("just_guard_action") and (o.get("hunter_action_name") or "").endswith(("cGuardReaction_Tech","cGuardReaction_TechMiddle")):
                    mark(t,"guard","Perfect guard")
                if (o.get("hunter_action_name") or "").endswith("cSpiritSideSlash"):
                    mark(t,"leap","Leaping wide slash")
                if (o.get("offset_response") or {}).get("proof"):mark(t,"offset","Offset")
                if (o.get("storm_result") or {}).get("result")=="perfect":mark(t-1,"storm","Discharge guard")
                if (o.get("finisher_result") or {}).get("kind")=="pierce" and (o.get("finisher_result") or {}).get("state") in ("contact","reaction"):
                    mark(t-1,"pierce","Focus strike")
                if (o.get("sharpening") or {}).get("state")=="confirmed":mark(t-3,"edge","Whetstone")
                if (o.get("wakeup") or {}).get("stable"):mark(t,"sleep","Sleep")
                if (o.get("sleep_first_hit") or {}).get("head_part") and (o.get("sleep_first_hit") or {}).get("action","").endswith("cSpiritVerticalSlash2"):
                    mark(t-6,"head","Wake-up strike")
                if r.get("outcome")=="success" and r.get("phase")=="quest_end":
                    mark(t-4,"slay","Quest clear")
                if r.get("phase")=="loot":mark(t,"loot","Carcass")
                if r.get("phase")=="rewards":mark(t,"rewards","Rewards")
    times=sorted(marks)
    meta=[";FFMETADATA1"]
    for a,b in zip(times,times[1:]+[duration]):
        meta.extend(["[CHAPTER]","TIMEBASE=1/1000",f"START={a}",f"END={b}",f"title={marks[a]}"])
    path=folder/"chapters.ffmeta"
    path.write_text("\n".join(meta)+"\n",encoding="utf8")
    return path


def combine(folder,trace,started,output,quest=DEFAULT_QUEST):
    video=read(folder/"game.json")
    sound=read(folder/"game.wav.json")
    duration=video["encoded"]/video["fps"]
    delay=sound["start_qpc_100ns"]/1e7-video["first"]
    if abs(delay)>15:raise RuntimeError(f"Unexpected audio clock difference {delay:.2f}s")
    meta=chapters(folder,trace,started-video["first"],round(duration*1000))
    sync=["-ss",str(-delay)] if delay<0 else ["-itsoffset",str(delay)]
    subprocess.run(["ffmpeg","-v","error","-nostdin","-n","-i",folder/"game.mkv",*sync,
        "-i",folder/"game.wav","-f","ffmetadata","-i",meta,
        "-map","0:v:0","-map","1:a:0","-map_chapters","2","-c:v","copy",
        "-c:a","aac","-b:a","192k","-af","apad","-t",f"{duration:.4f}",
        "-metadata","title=Monster Hunter Wilds - "+REY_EVENTS[quest],output],check=True)
    info=json.loads(subprocess.check_output(["ffprobe","-v","error","-show_entries",
        "format=duration,size:stream=codec_type,codec_name,width,height,r_frame_rate,duration",
        "-of","json",output]))
    if not any(s["codec_name"]=="h264" for s in info["streams"]) or not any(
        s["codec_name"]=="aac" for s in info["streams"]):raise RuntimeError("Missing game video/audio")
    info.update(encoder=video.get("encoder"),audio_offset=delay,trace=trace.name if trace else None,
                start_offset=started-video["first"])
    (folder/"media.json").write_text(json.dumps(info,indent=2),encoding="utf8")
    print("Video",output,info["format"],flush=True)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid",type=int)
    parser.add_argument("hwnd",type=int)
    parser.add_argument("--fps",type=int,choices=(30,60),default=60)
    parser.add_argument("--input",choices=("gamepad","keyboard"),default="gamepad")
    parser.add_argument("--keep-raw",action="store_true",help="Keep raw MKV and WAV beside the verified MP4")
    parser.add_argument("--probe",action="store_true",help="Short game-only recording, no controller")
    parser.add_argument("--quest",choices=tuple(REY_EVENTS),default=DEFAULT_QUEST)
    parser.add_argument("--game",type=Path,help="Wilds installation directory")
    parser.add_argument("--resume",action="store_true",help="Only continue the selected active quest")
    parser.add_argument("--trial-seconds",type=int,help="Stop the pilot on a major mistake or this contact time")
    args=parser.parse_args()
    if args.trial_seconds is not None and (args.probe or not 1<=args.trial_seconds<=600):
        parser.error("--trial-seconds requires a hunt and 1..600 seconds")
    pid=ctypes.c_ulong()
    ctypes.windll.user32.GetWindowThreadProcessId(args.hwnd,ctypes.byref(pid))
    if pid.value!=args.pid or not args.pid:raise SystemExit("Wrong window")
    if not args.probe and ctypes.windll.user32.GetForegroundWindow()!=args.hwnd:
        raise SystemExit("Focus the Wilds window first")
    if not all(shutil.which(k) for k in ("ffmpeg","ffprobe")) or not (HERE/"OrangeGameAudio.exe").is_file():
        raise SystemExit("Build OrangeGameAudio and install FFmpeg with NVENC first")
    if shutil.disk_usage(ROOT).free < (1 if args.probe else 40)*1024**3:
        raise SystemExit("Need space for both capture and MP4")
    prefix="nvenc-probe" if args.probe else "capture-"+args.quest
    stamp=time.strftime("%Y%m%d-%H%M%S")
    folder=ROOT/"runs"/f"{prefix}-{stamp}"
    folder.mkdir(exist_ok=False,parents=True)
    print(folder,flush=True)
    duration="30" if args.probe else "4200"
    sound=subprocess.Popen([HERE/"OrangeGameAudio.exe",str(args.pid),folder/"game.wav",duration])
    video=None
    trace=None
    started=time.perf_counter()
    rc=0
    try:
        video=subprocess.Popen([sys.executable,"-B","-X","utf8",HERE/"record.py",folder/"game",duration,
                                str(args.fps),str(args.hwnd),str(args.pid)])
        chunks=0
        for _ in range(125):
            time.sleep(.1)
            if sound.poll() is not None or video.poll() is not None:raise RuntimeError("Recorder exited before launch")
            mkv=folder/"game.mkv"
            if mkv.exists() and mkv.stat().st_size>chunks+150000:
                if chunks and (folder/"game.wav.partial").exists():
                    print("NVENC growing",chunks,"->",mkv.stat().st_size,flush=True)
                    break
                chunks=mkv.stat().st_size
        else:raise RuntimeError("No growing NVENC video and game audio")
        before=set((ROOT/"runs").glob("*.jsonl"))
        started=time.perf_counter()
        if args.probe:time.sleep(3)
        else:
            options=["--input",args.input]
            if args.game:options+=["--game",str(args.game)]
            if args.resume:options.append("--resume")
            if args.trial_seconds is not None:options+=["--trial-seconds",str(args.trial_seconds)]
            rc=subprocess.call([sys.executable,"-B","-X","utf8","-u",ROOT/"bot.py","run",
                                "--quest",args.quest,"--parts","live"]+options,cwd=ROOT)
            found=set((ROOT/"runs").glob("*.jsonl"))-before
            matching=[]
            for path in found:
                with path.open(encoding="utf-8-sig") as stream:
                    try:first=json.loads(stream.readline())
                    except ValueError:continue
                    if first.get("operation")=="hunt":matching.append(path)
            if len(matching)==1:trace=matching[0]
            time.sleep(1)
    finally:
        for marker in ("game.stop","game.wav.stop"):(folder/marker).touch()
        if video:video.wait()
        sound.wait()
    if not video or video.returncode or sound.returncode:raise SystemExit("Recorder error. Inspect the capture folder.")
    title="probe" if args.probe else "MHWIAutoBot-"+args.quest+"-"+(trace.stem if trace else stamp)
    movie=folder/(title+".mp4")
    combine(folder,trace,started,movie,args.quest)
    if not args.keep_raw:
        if __package__:
            from .archive_media import raw_files, stage
        else:
            from archive_media import raw_files, stage
        print("Staged intermediates",stage(ROOT,raw_files(ROOT,folder,movie)),flush=True)
    return rc


if __name__=="__main__":sys.exit(main())
