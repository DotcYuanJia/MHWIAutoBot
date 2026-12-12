"""Small, foreground-only offline camp calibration for the virtual Xbox pad."""
import argparse
import ctypes
import json
import math
import time
import uuid
from pathlib import Path
import statistics

import bot
from gamepad_input import GamepadExecutor, Report, NEUTRAL, axis, vector
from xbox_target import XInput


def delta(degrees):
    return (degrees+180)%360-180


def difference(a,b):
    return delta(b["camera_yaw_deg"]-a["camera_yaw_deg"])


class Camp:
    def __init__(self, game):
        self.folder=game/"reframework/data/OrangeAutoBot"
        self.executable=game/"MonsterHunterWilds.exe"
        self.session=uuid.uuid4().hex
        self.stream=self.folder/"status.json"
        self.command=self.folder/"command.json"
        self.samples=[]
        self.header=bot.read(self.stream)
        self.boot=self.header.get("boot")
        self.start=time.monotonic()
        self.last=0
        self.ctrl=None
        self.lock=None
        self.reader=bot.StatusReader(self.stream)

    def begin(self):
        import msvcrt
        if not self.boot or self.header.get("gamepad_protocol")!=1:
            raise RuntimeError("Reload the installed hand controller scripts before calibration")
        o=self.header.get("obs",{})
        if (time.time()-self.stream.stat().st_mtime>3 or self.header.get("phase")!="idle" or
                not o.get("offline") or o.get("playing") or o.get("loading") or
                not o.get("player_ready") or not o.get("hunter_action_name","").endswith(".cIdle")):
            raise RuntimeError("Calibration requires an idle hunter in offline camp")
        self.lock=(self.folder/"worker.lock").open("a+b")
        self.lock.seek(0)
        try:
            msvcrt.locking(self.lock.fileno(),msvcrt.LK_NBLCK,1)
        except OSError:
            self.lock.close()
            self.lock=None
            raise RuntimeError("Another pilot is running")
        self.ctrl=GamepadExecutor(self.executable)
        self.tick(3.)
        return self.samples[-1]

    def close(self):
        try:
            if self.ctrl:self.ctrl.close()
        finally:
            if self.lock:
                try:
                    if bot.read(self.command).get("session")==self.session:
                        bot.write(self.command,{"boot":self.boot,"session":self.session,"enabled":False})
                finally:
                    self.lock.close()

    def tick(self,seconds):
        end=time.monotonic()+seconds
        while True:
            now=time.monotonic()
            if ctypes.windll.user32.GetAsyncKeyState(0x77)&0x8000 or not self.ctrl.foreground():
                raise RuntimeError("F8 or focus change, calibration stopped")
            if now-self.last>.36:
                if bot.read(self.folder/"stop.json").get("session")==self.session:
                    raise RuntimeError("Stopped by command")
                bot.write(self.command,{"boot":self.boot,"enabled":True,"session":self.session,
                    "mode":"pad_probe","until_time":int(time.time())+2})
                self.last=now
            s,age=self.reader.poll()
            if s and s.get("boot")!=self.boot:raise RuntimeError("Script boot changed")
            if s and s.get("session")==self.session:
                o=s.get("obs",{})
                if (s.get("phase")!="pad_probe" or not o.get("offline") or o.get("full_screen")
                        or o.get("playing") or o.get("result") or o.get("loading") or not o.get("player_ready")
                        or not isinstance(o.get("camera_yaw_deg"),(int,float))):
                    raise RuntimeError("Calibration lost the camp state: "+str(s.get("detail","")))
                if not self.samples or s["sequence"]!=self.samples[-1]["sequence"]:
                    self.samples.append({"sequence":s["sequence"],"t":round(now-self.start,5),
                        "engine":s["observed_at"],"camera_yaw_deg":o["camera_yaw_deg"],
                        "actor":o.get("hunter_action_name"),"player_position":o.get("player_position")})
            if now-self.start>1.5 and (not self.samples or now-self.start-self.samples[-1]["t"]>.28):
                raise RuntimeError("Stale calibration sample")
            self.ctrl.poll()
            if now>=end:return
            time.sleep(.006)

    def pulse(self,report,seconds=.22):
        start=self.samples[-1]
        idx=len(self.samples)
        if not self.ctrl.frame(report,seconds):raise RuntimeError("Cannot request stick input")
        self.tick(.065)
        if self.ctrl.target.reader.read(self.ctrl.slot)!=report:raise RuntimeError("Axis readback mismatch")
        self.tick(seconds-.065+.46)
        if self.ctrl.target.reader.read(self.ctrl.slot)!=NEUTRAL:raise RuntimeError("Stick did not return to zero")
        end=self.samples[-1]
        a,b=start["player_position"],end["player_position"]
        return dict(state=report.summary(),start=start["t"],end=end["t"],duration=seconds,
                    yaw=round(difference(start,end),3),drift=round(math.hypot(b["x"]-a["x"],b["z"]-a["z"]),3),
                    dx=round(b["x"]-a["x"],4),dz=round(b["z"]-a["z"],4),verified=True,
                    actions=sorted(set((r.get("actor")or"").split(".")[-1] for r in self.samples[idx:])))

def calibrate(game,walk=False):
    camp=Camp(game)
    evidence={"mode":"offline_camp","pulses":[],"session":camp.session}
    out=bot.ROOT/"runs"/("pad-calibration-"+time.strftime("%Y%m%d-%H%M%S")+"-"+camp.session[:6]+".json")
    out.parent.mkdir(parents=True,exist_ok=True)
    try:
        first=camp.begin()
        evidence["slot"]=camp.ctrl.slot
        evidence["before"]=camp.ctrl.target.before
        for gain in (.15,.29,.45,.62,.80,1.):
            for sign in (1,-1):
                row=camp.pulse(Report(rx=axis(gain*sign)))
                evidence["pulses"].append(row)
                print("RS",gain*sign,"yaw",row["yaw"],flush=True)
                if row["drift"]>.12:raise RuntimeError("Unexpected hunter movement")
        turn=evidence["pulses"][-2:]
        rate=statistics.mean(abs(p["yaw"])/p["duration"] for p in turn)
        if not 30<=rate<=1080 or turn[0]["yaw"]*turn[1]["yaw"]>=0:
            raise RuntimeError("Camera response not verified")
        evidence["measured_rate"]=round(rate,2)
        evidence["horizontal_sign"]=1 if turn[0]["yaw"]>0 else -1
        evidence["return_error"]=round(difference(first,camp.samples[-1]),3)
        if walk:
            for yaw in (110.,-70.):
                x,y=vector(yaw,.72)
                row=camp.pulse(Report(lx=x,ly=y),.18)
                evidence["pulses"].append(row)
                print("LS",yaw,row["actions"],row["drift"],flush=True)
        evidence["complete"]=True
    finally:
        camp.close()
        evidence["samples"]=camp.samples
        if camp.ctrl:
            evidence["feedback"]=camp.ctrl.feedback
            time.sleep(.35)
            evidence["after"]=XInput().slots()
        out.write_text(json.dumps(evidence,indent=1,ensure_ascii=False),encoding="utf8")
        print(out)
    return evidence


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game",type=Path,default=bot.DEFAULT_GAME)
    parser.add_argument("--walk",action="store_true",help="Also try a pair of short opposite LS inputs")
    args=parser.parse_args()
    calibrate(args.game,args.walk)
