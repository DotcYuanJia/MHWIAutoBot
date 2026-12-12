"""Great Sword training trials. Input is limited to the foreground game."""
import argparse
import ctypes
import gzip
import json
import math
import msvcrt
import os
from pathlib import Path
import shutil
import time
import uuid

from bot import DEFAULT_GAME, ROOT, read, write
from orange_input import controller_for


def tap(executor, action, duration=0.14, **options):
    if not executor.apply(dict(options, action=action, duration=duration)):
        raise RuntimeError("Game input unavailable")
    until = time.monotonic() + duration + 0.02
    while time.monotonic() < until:
        executor.poll()
        time.sleep(0.006)
    executor.poll()


def brief(frame):
    return {k: frame[k] for k in ("tick", "t", "base_action", "motion_id", "motion_frame",
        "motion_bank_id", "drawn", "player_position", "charge_level", "combo_hits", "combo_damage",
        "dummy_distance", "dummy_bearing_deg") if k in frame}


class TrialSession:
    def __init__(self, game, ctrl, condition):
        self.ctrl = ctrl
        self.folder = game / "reframework" / "data" / "OrangeAutoBot"
        self.token = uuid.uuid4().hex
        self.boot = read(self.folder / "status.json").get("boot")
        self.stream = self.folder / ("training-" + self.token + ".jsonl")
        self.file = None
        self.lease = 0
        self.frame = {}
        self.events = []
        self.label = ""
        self.last_seen = time.monotonic()
        self._partial = b""
        self.condition = condition
        self.cancel_target = None
        self.measure_item = None
        self.quick_request = None
        self.measure_style = None
        self.moving_item_frames = None
        self.mobility_trace = None

    def control(self, enabled):
        write(self.folder / "command.json", {"boot": self.boot, "session": self.token,
            "mode":"training", "enabled": enabled, "until_time": int(time.time()) + 2,
            "cancel_target": self.cancel_target, "measure_item":self.measure_item,
            "measure_style":self.measure_style, "quick_request":self.quick_request})

    def update(self):
        now = time.monotonic()
        self.ctrl.poll()
        if ctypes.windll.user32.GetAsyncKeyState(0x77) & 0x8000:
            raise RuntimeError("Stopped by F8")
        if not self.ctrl.foreground():
            raise RuntimeError("Game lost focus; trial interrupted")
        if now >= self.lease:
            self.control(True)
            self.lease = now + 0.45
        if self.file is None and self.stream.exists():
            self.file = self.stream.open("rb")
        if self.file is not None:
            data = self._partial + self.file.read()
            lines = data.split(b"\n")
            self._partial = lines.pop()
            for line in lines:
                row = json.loads(line)
                if row.get("in_training") is not True or row.get("weapon_type") != 0:
                    raise RuntimeError("Training / Great Sword not confirmed: " + str(brief(row)) + str(row.get("error","")))
                self.frame = row
                if self.moving_item_frames is not None:
                    self.moving_item_frames.append(row)
                if self.mobility_trace is not None:
                    trace = self.mobility_trace
                    if trace["last"] != (row.get("base_action"), row.get("drawn")):
                        trace["states"].append(brief(row))
                        trace["last"] = (row.get("base_action"), row.get("drawn"))
                    if isinstance(row.get("charge_level"), int):
                        trace["peak_charge_level"] = max(row["charge_level"], trace.get("peak_charge_level",0))
                self.last_seen = now
        if now - self.last_seen > 4:
            raise RuntimeError("No training telemetry; reset scripts in REFramework")
        return self.frame

    def wait(self, predicate, timeout):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            frame = self.update()
            if frame and predicate(frame):
                return True
            time.sleep(0.003)
        return False

    def event(self, name, **data):
        self.events.append({"trial": self.label, "event": name, "before": brief(self.update()),
                            "wall": time.perf_counter(), **data})

    def press(self, action, duration=0.085, **data):
        self.event("input", action=action, duration=duration, **data)
        view=dict(self.frame)
        view.setdefault("focus_active",(view.get("base_action") or "").endswith(".cAimIdle"))
        if not self.ctrl.apply(dict(data, action=action, duration=duration),obs=view):
            raise RuntimeError("Input was not sent: " + action)

    def neutral(self):
        return self.wait(lambda f: (f.get("base_action") or "").split(".")[-1] in
                         {"cIdle", "cAimIdle", "cIdleTurn", "cStandby"}, 9)

    def align(self):
        if self.condition != "dummy":
            return
        end = time.monotonic() + 22
        best, last_progress = 100000, time.monotonic()
        while time.monotonic() < end:
            f = self.update()
            distance, yaw = f.get("dummy_distance"), f.get("dummy_bearing_deg")
            if distance is None or yaw is None:
                self.wait(lambda row: row.get("dummy_distance") is not None, .15)
                continue
            if abs(yaw) > 7:
                self.press("turn", degrees=max(-50, min(50, yaw)))
                self.wait(lambda row: False, .10)
                continue
            if distance < 3.5 or (distance < 7 and time.monotonic()-last_progress > .8):
                self.ctrl.release()
                return
            if distance < best-.3:
                best, last_progress = distance, time.monotonic()
            self.press("approach", min(.38, max(.12,(distance-3)*.05)), sprint=not f["drawn"] and distance>9)
            self.wait(lambda row: False, .16)
        raise RuntimeError("Failed to line up with the training cart: " + str((distance, yaw)))

    def arm(self):
        self.ctrl.release()
        if not self.neutral():
            raise RuntimeError("Hunter did not return to neutral: " + str(brief(self.frame)))
        if (self.frame.get("base_action") or "").endswith(".cAimIdle"):
            self.press("focus", .10)
            self.wait(lambda f: not (f.get("base_action") or "").endswith(".cAimIdle"), 1)
        self.align()
        self.ctrl.release()
        self.neutral()
        if not self.frame.get("drawn"):
            self.press("attack")
            self.wait(lambda f: f.get("drawn"), 3)
            self.wait(lambda f: False, 0.3)
            if not self.neutral() or not self.frame.get("drawn"):
                raise RuntimeError("Could not draw the Great Sword")

    def line_up_run(self):
        if self.condition != "dummy":
            return True
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            f = self.update()
            distance = f.get("dummy_distance")
            yaw = f.get("dummy_bearing_deg")
            if distance is None or yaw is None:
                self.wait(lambda row: False, .15)
                continue
            if abs(yaw) > 8:
                self.press("turn", degrees=max(-45, min(45, yaw)))
            elif 8.5 <= distance <= 10.5:
                self.ctrl.release()
                return self.neutral()
            else:
                direction = "forward" if distance > 10.5 else "back"
                self.press("approach", min(.35, max(.10, abs(distance-9.5)*.06)), direction=direction)
            self.wait(lambda row: False, .16)
        self.ctrl.release()
        return False

    def finish_mobility(self, sent):
        self.ctrl.release()
        idle = self.neutral()
        trace = self.mobility_trace or {}
        self.mobility_trace = None
        trace.pop("last", None)
        self.event("end", returned_idle=idle, command_sent=sent, response=trace)

    def moving_draw(self, label, sprint, keep_forward, hold):
        self.label = "setup"
        self.ctrl.release()
        if not self.neutral():
            raise RuntimeError("Hunter did not settle before moving draw")
        if self.frame.get("drawn") is True:
            self.press("sheathe", .14)
            if not self.wait(lambda f: f.get("drawn") is False, 3) or not self.neutral():
                raise RuntimeError("Could not confirm sheathed setup")
        if self.frame.get("drawn") is not False or not self.line_up_run():
            raise RuntimeError("Could not verify the draw approach")
        self.label = label
        self.event("start")
        self.press("approach", 1.60, sprint=sprint)
        gait = "cDash" if sprint else "cRun"
        def ready(f):
            moving = f.get("drawn") is False and (f.get("base_action") or "").split(".")[-1] == gait
            if self.condition != "dummy":
                return moving
            dist = f.get("dummy_distance")
            return moving and dist is not None and dist <= 6.5 and abs(f.get("dummy_bearing_deg", 180)) <= 15
        sent = self.wait(ready, 1.55)
        if sent:
            self.mobility_trace = {"states":[], "last":None}
            if keep_forward:
                self.press("charge" if hold > .5 else "attack", hold, draw_direction="forward")
            else:
                self.press("attack", hold)
            self.wait(lambda f: False, hold + .25)
        else:
            self.event("source_frame_not_observed", source=gait, drawn=False)
        self.finish_mobility(sent)

    def moving_sheathe(self, continuous=False):
        self.label = "setup"
        self.arm()
        if not self.line_up_run():
            raise RuntimeError("Could not line up for sheathing test")
        self.label = "drawn-walk-to-continuous-sprint" if continuous else "drawn-walk-to-sprint-sheathe"
        self.event("start")
        start = self.frame.get("player_position") or {}
        self.press("approach", 1.1)
        def moved_while_drawn(f):
            p = f.get("player_position") or {}
            if not all(k in start and k in p for k in ("x","z")):
                return False
            return f.get("drawn") is True and (p["x"]-start["x"])**2 + (p["z"]-start["z"])**2 >= .16
        sent = self.wait(moved_while_drawn, 1.0)
        if sent:
            self.mobility_trace = {"states":[], "last":None}
            self.press("approach", 1.60, sprint=True)
            if continuous:
                begin = time.monotonic()
                renew = begin + .65
                while time.monotonic()-begin < 3.20:
                    self.update()
                    if not self.ctrl.sprinting():
                        raise RuntimeError("Sprint expired before renewal")
                    if time.monotonic() >= renew:
                        self.press("approach", 1.60, sprint=True)
                        renew = time.monotonic() + .65
                    time.sleep(.004)
                self.mobility_trace["continuous_hold_s"] = round(time.monotonic()-begin,3)
                self.mobility_trace["dash_observed"] = any(
                    s.get("drawn") is False and (s.get("base_action") or "").endswith(".cDash")
                    for s in self.mobility_trace["states"])
            else:
                self.wait(lambda f: False, 1.65)
        else:
            self.event("source_frame_not_observed", source="drawn, moved at least 0.4 m")
        self.finish_mobility(sent)

    def trial(self, label, opener, duration, follow=None, threshold=0, source="cVerticalSlash"):
        self.label = "setup"
        self.cancel_target = {"attack":"strong_slash"}.get(follow, follow)
        self.lease = 0
        self.arm()
        self.label = label
        self.event("start")
        self.press(opener, duration)
        if follow:
            arrived = self.wait(lambda f: (f.get("base_action") or "").split(".")[-1] == source
                                and f.get("motion_frame", -1) >= threshold, 4)
            if arrived:
                self.press(follow, 0.10 if follow != "guard" else 0.45)
            else:
                self.event("source_frame_not_observed", source=source, threshold=threshold)
        else:
            self.wait(lambda f: False, duration + 0.24)
        self.wait(lambda f: False, 0.38)
        idle = self.neutral()
        self.event("end", returned_idle=idle)
        print(label, self.events[-1]["before"].get("tick"), flush=True)

    def chain(self, hold):
        self.label = "setup"
        self.arm()
        self.label = "vertical-strong-true" + ("-charged" if hold else "-tap")
        self.event("start")
        self.press("attack")
        for action, threshold in [("cVerticalSlash", 64), ("cStrongVerticalSlash", 78)]:
            ok = self.wait(lambda f: (f.get("base_action") or "").endswith("." + action)
                           and f.get("motion_frame", -1) >= threshold, 4.8)
            if not ok:
                self.event("source_frame_not_observed", source=action)
                break
            if hold:
                self.press("charge", 2.75)
                expected = "cStrongCharge" if action == "cVerticalSlash" else "cSpiritCharge"
                self.wait(lambda f: (f.get("base_action") or "").endswith("." + expected)
                    and (f.get("max_charge") or f.get("charge_level", 0)>=3), 2.70)
                self.press("release")
            else:
                self.press("attack")
        self.wait(lambda f: False, .6)
        self.event("end", returned_idle=self.neutral())
        print(self.label, flush=True)


    def protection(self, extra=False, verify=False):
        """Input/transition tests. Strike the air so hit-stop is measured separately."""
        def phase(name,threshold=0,timeout=4.7):
            ok=self.wait(lambda f: (f.get("base_action") or "").rsplit(".",1)[-1] in name.split("|")
                         and f.get("motion_frame",-1)>=threshold,timeout)
            if not ok:self.event("source_frame_not_observed",source=name,threshold=threshold)
            return ok

        # Each step names the source action, its pre-input threshold and
        # a single physical command. No action is forced through a game API.
        roll="cDodge|cDodgeFront|cDodgeLeft|cDodgeRight|cDodgeBack"
        vertical=("cIdle|cIdleTurn",0,"attack",.09,{})
        stronger=("cVerticalSlash",42,"attack",.11,{})
        charge=("cIdle|cIdleTurn",0,"charge",2.70,{})
        tackle=("cCharge",8,"tackle",.11,{"confirmed_charge":True})
        side=("cIdle|cIdleTurn",0,"secondary",.11,{})
        def key(name,f,action,duration=.12,**kw):
            return (name,f,action,duration,kw)
        trials=[
            ("charge-tackle-guard",[charge,tackle,key("cTackle",46,"guard",.54)]),
            ("charge-tackle-leap",[charge,tackle,key("cTackle",31,"secondary",.12,leap=True)]),
            ("roll-front-tackle",[key("cIdle|cIdleTurn",0,"dodge",direction="forward"),key(roll,17,"attack")]),
            ("roll-left-tackle",[key("cIdle|cIdleTurn",0,"dodge",direction="left"),key(roll,19,"attack")]),
            ("roll-right-guard",[key("cIdle|cIdleTurn",0,"dodge",direction="right"),key(roll,13,"guard",.70)]),
            ("vertical-to-guard",[vertical,key("cVerticalSlash",61,"guard",.61)]),
            ("side-to-secondary-f57",[side,key("cSideSlash",57,"secondary")]),
            ("side-to-secondary-f73",[side,key("cSideSlash",73,"secondary")]),
            ("strong-to-secondary-f56",[vertical,stronger,key("cStrongVerticalSlash",56,"secondary")]),
            ("strong-to-secondary-f70",[vertical,stronger,key("cStrongVerticalSlash",70,"secondary")]),
            ("strong-charge-tackle",[vertical,key("cVerticalSlash",42,"charge",2.7),key("cStrongCharge",24,"tackle",confirmed_charge=True)]),
            ("strong-to-step-guard",[vertical,stronger,key("cStrongVerticalSlash",82,"approach",.25),
                  key("cAttackToWalk|cAttackToWalkLater",1,"guard",.42)]),
        ]
        if extra:
            trials=[
                ("roll-guard",[key("cIdle|cIdleTurn",0,"dodge",direction="forward"),key(roll,14,"guard",.72)]),
                ("side-tackle-guard",[side,key("cSideSlash",56,"secondary"),key("cTackle",43,"guard",.56)]),
                ("strong-hold-guard",[vertical,stronger,key("cStrongVerticalSlash",99,"guard",.69)]),
                ("vertical-step-guard",[vertical,key("cVerticalSlash",63,"approach",.22),
                         key("cAttackToWalk|cAttackToWalkLater",1,"guard",.42)]),
                ("strong-charge-shoulder",[vertical,key("cVerticalSlash",43,"charge",2.7),
                         key("cStrongCharge",22,"tackle",confirmed_charge=True)]),
                ("true-charge-shoulder",[vertical,stronger,key("cStrongVerticalSlash",57,"charge",2.72),
                         key("cSpiritCharge",74,"tackle",confirmed_charge=True)]),
                ("roll-right-to-guard",[key("cIdle|cIdleTurn",0,"dodge",direction="right"),key(roll,18,"guard",.66)]),
                ("guard-roll-shoulder",[key("cIdle|cIdleTurn",0,"guard",1.2),
                         key("cGuard",12,"dodge",direction="left"),key(roll,18,"attack")]),
            ]
        if verify:
            trials=[trials[0],trials[2],trials[6],trials[10]]
        for label,steps in trials:
            self.label="setup"
            self.cancel_target=None
            self.arm()
            self.label=label
            self.event("start")
            for source,threshold,action,duration,kw in steps:
                if not phase(source,threshold):break
                self.press(action,duration,**kw)
            self.wait(lambda f:False,.78)
            self.ctrl.release()
            self.event("end",returned_idle=self.neutral())
            print(label,self.frame.get("tick"),flush=True)

    def moving_item(self):
        item = self.measure_item
        self.label = "moving-use-" + item
        self.event("start")
        if self.frame.get("drawn") is True:
            self.press("sheathe", .14)
            if not self.wait(lambda f: f.get("drawn") is False, 4) or not self.neutral():
                self.event("end", verified=False, reason="Could not confirm sheathed neutral")
                return
        if not self.wait(lambda f: isinstance((f.get("pouch") or {}).get("inventory"),dict), 1.5):
            self.event("end", verified=False, reason="Pouch unreadable")
            return
        bag = self.frame["pouch"]
        if (bag.get("inventory",{}).get(item) or 0) <= 0:
            self.event("end", verified=False, reason="Item absent")
            return
        if item == "demon_powder" and bag.get("buffs",{}).get("powder") != 0:
            self.event("end", verified=False, reason="Powder active or timer unreadable")
            return
        if item != "demon_powder" and not (0 < (bag.get("hp") or 0) < (bag.get("max_hp") or 0)):
            self.event("end", verified=False, reason="No confirmed missing HP; healing item not requested")
            return
        selected_route = self.measure_style == "selected"
        if selected_route:
            for _ in range(45):
                f = self.update()
                if type(f.get("selected")) is not int or type(f.get("wanted")) is not int:
                    self.event("end",verified=False,reason="Item bar identity unavailable")
                    return
                if f["selected"] == f["wanted"]:
                    break
                self.press("next_item")
                self.wait(lambda row: False,.23)
            else:
                self.event("end",verified=False,reason="Desired item not found on the item bar")
                return
        start = self.frame.get("player_position")
        def travel(p,q):
            if not p or not q or not all(k in p and k in q for k in ("x","y","z")):
                return None
            return math.dist(tuple(p[k] for k in ("x","y","z")), tuple(q[k] for k in ("x","y","z")))
        self.press("approach",1.60,sprint=True)
        def sprinting(f):
            return (f.get("drawn") is False and (f.get("base_action") or "").endswith(".cDash")
                    and (travel(start,f.get("player_position")) or 0)>=.45)
        if not self.wait(sprinting,1.25):
            self.ctrl.release()
            self.event("end",verified=False,reason="Sheathed sprint and displacement not confirmed")
            return
        self.moving_item_frames = []
        physical = None
        if selected_route:
            f = self.update()
            bag = f.get("pouch") or {}
            if (not sprinting(f) or type(f.get("wanted")) is not int or f.get("selected")!=f["wanted"]
                    or f.get("usable") is not True or not (bag.get("inventory",{}).get(item) or 0)):
                self.ctrl.release()
                self.moving_item_frames=None
                self.event("end",verified=False,reason="Could not reconfirm the selected, usable item during sprint")
                return
            if ((item=="demon_powder" and (bag.get("buffs") or {}).get("powder")!=0)
                    or (item!="demon_powder" and not 0 < (bag.get("hp") or 0) < (bag.get("max_hp") or 0))):
                self.ctrl.release()
                self.moving_item_frames=None
                self.event("end",verified=False,reason="The health deficit or inactive buff no longer applies")
                return
            physical={"name":item,"requested":True,"tick":f["tick"],"at":f["t"],"before":bag,
                      "position":f.get("player_position"),"action":f.get("base_action"),"evidence":{
                          "route":"verified_item_bar_E", "selected":f["selected"], "wanted":f["wanted"],
                          "approach_displacement":travel(start,f.get("player_position"))}}
            self.press("approach",1.60,sprint=True,use_selected=True)
        else:
            self.quick_request = uuid.uuid4().hex
            self.event("quick_request",item=item,request=self.quick_request,
                       approach_displacement=travel(start,self.frame.get("player_position")))
            self.control(True)
        end = time.monotonic()+4.6
        renew = time.monotonic()+.6 if selected_route else 0
        while time.monotonic()<end:
            f = self.update()
            if f.get("quick_error"):
                raise RuntimeError(f["quick_error"])
            receipt = f.get("quick_use",{})
            if not selected_route and receipt.get("request")==self.quick_request and not receipt.get("requested"):
                break
            if time.monotonic()>=renew:
                self.press("approach",1.6,sprint=True)
                renew=time.monotonic()+.6
            time.sleep(.004)
        self.ctrl.release()
        frames,self.moving_item_frames = self.moving_item_frames,None
        receipt = physical or next((r["quick_use"] for r in frames if (r.get("quick_use") or {}).get("request")==self.quick_request),{})
        self.quick_request=None
        self.control(True)
        base=receipt.get("before",{})
        after=[r for r in frames if receipt.get("tick") is not None and r["tick"]>=receipt["tick"]]
        actions=[]
        first_effect=None
        first_hp=None
        potion_count=base.get("inventory",{}).get(item)
        path=0
        previous=receipt.get("position")
        for r in after:
            current=r.get("player_position")
            path+=travel(previous,current) or 0
            previous=current
            t=round(r["t"]-receipt["at"],3)
            a=r.get("base_action")
            if not actions or actions[-1]["action"]!=a:
                actions.append({"action":a,"after_s":t,"moved":round(path,3)})
            b=r.get("pouch",{})
            count=b.get("inventory",{}).get(item)
            timer=(b.get("buffs") or {}).get("powder")
            hp=b.get("hp")
            effect = ("pouch_decreased" if count is not None and potion_count is not None and count<potion_count
                      else "powder_timer_started" if item=="demon_powder" and (timer or 0)>0 else None)
            pos=travel(receipt.get("position"),current)
            if first_effect is None and effect:
                first_effect={"kind":effect,"after_s":t,"tick":r["tick"],"path":round(path,3),
                              "displacement":pos,"action":a,"count":count,"powder":timer,"hp":hp}
            if first_hp is None and item!="demon_powder" and hp is not None and hp>base.get("hp",hp):
                first_hp={"after_s":t,"hp":hp,"displacement":pos,"action":a}
        self.event("end",verified=bool(receipt.get("requested") and first_effect),
                   receipt=receipt,first_effect=first_effect,first_hp_rise=first_hp,actions=actions,
                   travel_after_request=round(path,3),last_pouch=after[-1].get("pouch") if after else None)
        print(item, "requested:",receipt.get("requested"),"effect:",first_effect,"HP change:",first_hp,flush=True)


def measure(game, ctrl, suite, condition, seconds, item="demon_powder", route="quick"):
    deadline = time.monotonic() + 30
    while not ctrl.foreground():
        if time.monotonic() > deadline:
            raise RuntimeError("The game did not receive focus within 30 seconds")
        time.sleep(.05)
    session = TrialSession(game, ctrl, condition)
    if suite == "pouch":
        session.measure_item = "demon_powder"
    elif suite == "moving-item":
        session.measure_item, session.measure_style = item,route
    folder = ROOT / "calibration" / "runs" / (time.strftime("%Y%m%d-%H%M%S") + "-" + session.token[:6])
    folder.mkdir(parents=True)
    metadata = {"suite":suite, "condition":condition, "timebase":"REFramework os.clock seconds",
                "input_backend":ctrl.backend}
    if suite == "moving-item":
        metadata["item"] = session.measure_item
        metadata["use_path"] = "Items.quick_use" if route=="quick" else "verified_item_bar"
    write(folder / "session.json", metadata)
    lock = (session.folder / "worker.lock").open("a+b")
    lock.seek(0)
    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    try:
        if not session.wait(lambda f: True, 5):
            raise RuntimeError("Training stream did not start")
        if suite == "moving-item":
            session.moving_item()
        if suite in ("protection","protection-extra","protection-check"):
            session.protection(suite=="protection-extra",suite=="protection-check")
        if suite == "mobility-sheathe":
            session.moving_sheathe(continuous=True)
        if suite == "mobility":
            for label, sprint, keep_forward, hold in (
                ("run-to-draw-release-w", False, False, .10),
                ("run-to-draw-hold-w", False, True, .10),
                ("dash-to-draw-hold-w", True, True, .10),
                ("dash-to-draw-charge", True, True, 1.40),
            ):
                session.moving_draw(label, sprint, keep_forward, hold)
            session.moving_sheathe()
        if suite in ("all", "moves"):
            for move, duration in [("attack", .09), ("secondary", .12), ("guard", .85),
                                   ("offset", .9), ("charge", .88), ("charge", 1.55),
                                   ("charge", 2.38), ("focus_strike", .24),
                                   ("dodge", .10), ("sheathe", .13)]:
                session.trial(f"{move}-{duration}", move, duration)
            session.trial("charge-to-tackle", "charge", 2.65, "tackle", 8, "cCharge")
        if suite in ("all", "combo"):
            session.chain(False)
            session.chain(True)
        if suite in ("all", "cancel", "edge"):
            for follow in ("dodge", "attack", "guard"):
                points = (12, 30, 48, 66, 84)
                if suite == "edge":
                    points = {"dodge":(33, 36, 39, 42, 51, 54), "attack":(36, 42, 48, 54),
                              "guard":(63, 72, 78, 81)}[follow]
                for threshold in points:
                    session.trial(f"vertical-to-{follow}-f{threshold}", "attack", .085, follow, threshold)
        if suite == "probe":
            session.wait(lambda f: False, 0.75)
            print(json.dumps(session.frame, ensure_ascii=False))
        if suite == "observe":
            session.label = "passive-observation"
            session.event("start", source="no inputs dispatched")
            session.wait(lambda f: False, seconds)
            session.event("end")
        if suite == "pouch":
            session.label = "pouch-demon-powder"
            session.event("start")
            if session.frame.get("drawn"):
                session.press("sheathe", .14)
                if not session.wait(lambda f: not f.get("drawn") and f.get("base_action", "").endswith(".cIdle"), 5):
                    raise RuntimeError("Hunter could not sheathe")
            bag = session.frame.get("pouch", {})
            before = bag.get("inventory", {}).get("demon_powder", 0)
            if (bag.get("buffs") or {}).get("powder", 0) > 0 or not before:
                raise RuntimeError("Powder already active or missing; skipping consumption")
            seen = []
            for i in range(45):
                f = session.update()
                if type(f.get("selected")) is not int or type(f.get("wanted")) is not int:
                    raise RuntimeError("Item bar unreadable: " + str(f.get("cursor_error", f.get("selected"))))
                if f["selected"] == f["wanted"] and f.get("usable"):
                    session.wait(lambda row: False, .10)
                    if session.frame.get("selected") != f["wanted"]:
                        continue
                    session.press("use_selected")
                    break
                seen.append(f["selected"])
                session.press("next_item")
                session.wait(lambda row: False, .23)
            else:
                raise RuntimeError("Item bar did not select the powder: " + str(seen))
            verified = session.wait(lambda f: f.get("pouch",{}).get("buffs",{}).get("powder", 0)>0
                or f.get("pouch",{}).get("inventory",{}).get("demon_powder",before)<before, 5)
            session.event("end", verified=verified, pouch=session.frame.get("pouch"), before_count=before)
            print("Powder verified:", verified, session.frame.get("pouch"), flush=True)
    finally:
        ctrl.release()
        session.control(False)
        if session.file is not None:
            session.file.close()
        (folder / "inputs.json").write_text(json.dumps(session.events, indent=2), encoding="utf-8")
        if session.stream.exists():
            time.sleep(0.21)
            with session.stream.open("rb") as src, gzip.open(folder / "frames.jsonl.gz", "wb") as dst:
                shutil.copyfileobj(src, dst)
        lock.close()
        print(folder, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["map", "world-map", "map-click", "confirm", "back",
                                         "left", "right", "down", "up", "measure", "position", "dismount",
                                         "restock", "box-side"])
    parser.add_argument("--suite", choices=["probe", "moves", "cancel", "edge", "combo", "pouch", "observe", "mobility", "mobility-sheathe", "moving-item", "protection", "protection-extra", "protection-check", "all"], default="all")
    parser.add_argument("--item",choices=["demon_powder","max_potion","mega_potion"],default="demon_powder")
    parser.add_argument("--route",choices=["quick","selected"],default="quick")
    parser.add_argument("--seconds", type=float, default=25)
    parser.add_argument("--condition", choices=["air", "dummy"], default="air")
    parser.add_argument("--turn", type=float, default=0)
    parser.add_argument("--walk", type=float, default=0)
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME)
    parser.add_argument("--input",choices=("gamepad","keyboard"),default="gamepad")
    args = parser.parse_args()
    game = args.game.resolve()
    ctrl = controller_for(game / "MonsterHunterWilds.exe",args.input,
                          read_only=args.mode=="measure" and args.suite=="observe")
    try:
        if ctrl.backend=="gamepad" and not ctrl.wait_for_game(
                lambda: ctypes.windll.user32.GetAsyncKeyState(0x77) & 0x8000):
            return
        if args.mode == "position":
            if args.turn:
                tap(ctrl, "turn", degrees=args.turn)
            if args.walk:
                tap(ctrl, "approach", duration=min(1.6, args.walk), sprint=True)
            return
        if args.mode != "measure":
            movement = {"left": "left", "right": "right", "down": "back", "up": "forward"}
            if args.mode in movement:
                tap(ctrl, "strafe", direction=movement[args.mode])
            else:
                bindings = {"map-click":"confirm" if args.input=="gamepad" else "attack",
                            "restock":"restock", "box-side":"focus"}
                tap(ctrl, bindings.get(args.mode, args.mode.replace("-", "_")))
            return
        measure(game, ctrl, args.suite, args.condition, min(600, max(1, args.seconds)), args.item, args.route)
    finally:
        ctrl.close()


if __name__ == "__main__":
    main()
