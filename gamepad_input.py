"""Translate a semantic order into time-limited Xbox reports, without sending any keys."""
from __future__ import annotations
import atexit
from collections import deque
from dataclasses import dataclass
import json
import math
from pathlib import Path
import threading
import time

from orange_input import GameWindow, valid_ride_input
from autobot.quests import rey_mission
from input_timer import InputTimer
from xbox_target import Button as B, NEUTRAL, Report, XboxTarget


YAW = {"forward": 0, "forward_right": 45, "right": 90, "back_right": 135,
       "back": 180, "back_left": -135, "left": -90, "forward_left": -45}
MOVE = {"strafe", "approach", "sprint", "dodge"}
TAP = {"mount": B.UP, "rescue_mount": B.UP, "dismount": B.A, "mount_accelerate": B.RB,
       "restock": B.Y, "map": B.VIEW, "world_map": B.Y, "confirm": B.A, "back": B.B,
       "sneak_attack": B.B, "use_selected": B.X, "sheathe": B.X, "secondary": B.B}


def number(n):
    if type(n) not in (int, float) or not math.isfinite(n):
        raise ValueError("Expected a finite input value")
    return n


def clamp(value, low, high):
    return min(high, max(low, value))


def axis(value):
    return round(clamp(number(value), -1., 1.) * 32767)


def vector(yaw, strength=1.):
    """Zero degrees is forward. Positive yaw turns toward camera-right."""
    r = math.radians(number(yaw) % 360)
    size = clamp(number(strength), 0., 1.)
    return axis(math.sin(r) * size), axis(math.cos(r) * size)


@dataclass(frozen=True)
class Profile:
    yaw_rate: float = 221.07
    right_deadzone: float = .24
    response_power: float = 2.
    horizontal_sign: int = 1
    focus: str = "hold"
    item_cycle: str = "B"
    confirm: str = "A"

    def __post_init__(self):
        if not 30 <= number(self.yaw_rate) <= 1080 or not 0 <= number(self.right_deadzone) < .8:
            raise ValueError("Invalid camera calibration")
        if not .5 <= number(self.response_power) <= 5.:
            raise ValueError("Invalid camera response exponent")
        if type(self.horizontal_sign) is not int or self.horizontal_sign not in (1,-1) or self.focus not in ("hold","toggle"):
            raise ValueError("Invalid camera or focus mode")
        if self.item_cycle not in ("B","X","RIGHT","LEFT") or self.confirm not in ("A","B"):
            raise ValueError("Invalid controller layout")

    @classmethod
    def load(cls, path=None):
        path = Path(path) if path else Path(__file__).with_name("gamepad.json")
        if not path.is_file():
            return cls()
        return cls(**json.loads(path.read_text(encoding="utf-8-sig")))

    def camera(self, degrees, moving=False):
        # Translate an angular error into a bounded rate command. Another
        # bearing sample, guard or roll may replace it at any time.
        limit = 18 if moving else 90
        d = clamp(number(degrees), -limit, limit)
        if abs(d) < .55:
            return 0, 0.
        span = clamp(abs(d) / self.yaw_rate, .070, .135 if moving else .195)
        gain = clamp(abs(d)*.91 / (span*self.yaw_rate), .025, 1.)
        speed = self.right_deadzone + gain**(1./self.response_power)*(1.-self.right_deadzone)
        return axis(math.copysign(speed, d)*self.horizontal_sign), span


@dataclass(frozen=True)
class Pulse:
    until: float
    report: Report


def _tap_duration(i, action):
    default = .16 if action in MOVE else .085
    return clamp(number(i.get("duration",default)), .035, 2.9 if action=="charge" else 1.65)


def _left(i, draw=False):
    explicit = "draw_yaw" if draw else "move_yaw"
    if explicit in i:
        return vector(i[explicit], i.get("stick", 1.))
    key = "draw_direction" if draw else "direction"
    direction = i.get(key, "forward")
    if not draw and i.get("forward") is True and direction in ("left","right"):
        direction = "forward_"+direction
    if direction not in YAW:raise ValueError("Unknown left-stick direction")
    return vector(YAW[direction], i.get("stick", 1.))


def _timeline(parts):
    """Compile non-blocking sub-pulses. Always terminates in neutral."""
    result=[]
    start=0.
    edges=sorted({t for a,b,_ in parts for t in (a,b) if b>a})
    if not edges:return ()
    for edge in edges:
        if edge<=start:continue
        buttons=lt=rt=lx=ly=rx=ry=0
        for a,b,p in parts:
            if a<=start<b:
                buttons |= int(p.buttons)
                lt,rt=max(lt,p.lt),max(rt,p.rt)
                if p.lx or p.ly:lx,ly=p.lx,p.ly
                if p.rx or p.ry:rx,ry=p.rx,p.ry
        current=Report(buttons,lt,rt,lx,ly,rx,ry)
        if result and result[-1].report==current:result.pop()
        result.append(Pulse(edge,current))
        start=edge
    return tuple(result)

def residual(sequence, elapsed):
    """Carry existing absolute edges into a new, camera-only update."""
    if elapsed < 0:return ()
    return tuple(Pulse(step.until-elapsed,step.report) for step in sequence if step.until>elapsed)


_HEALS=frozenset(("potion","mega_potion","max_potion","ancient_potion","dust_of_life","lifepowder"))
_BARRELS=frozenset(("mega_barrel_bomb","large_barrel_bomb"))


def _radial_plan(i,o,phase):
    """Only a freshly matched palette may direct the right stick."""
    proof=o.get("radial")
    item=i.get("item")
    if (i["action"]!="radial_use" or phase not in ("hunt","travel") or not isinstance(proof,dict)
            or o.get("radial_status")!="use"
            or not o.get("playing") or not o.get("target_found") or o.get("target_unique_index") is None
            or proof.get("uid")!=o["target_unique_index"] or proof.get("name")!=item
            or o.get("drawn") is not False or type(o.get("mounted")) is not bool
            or any(o.get(k) for k in ("loading","ending","result","damage_action","prone","focus_active",
                                      "guard_active","slinger_aim_active","beam_risk","ground_escape","storm"))
            or any(i.get(k)!=proof.get(k) for k in ("at","page","slot","size","confirm","arrow","auto"))
            or type(i.get("at")) not in (int,float) or not math.isfinite(i["at"])
            or any(type(i.get(k)) is not int for k in ("page","slot","size"))
            or not 0<=i["page"]<8 or not 2<=i["size"]<=12 or not 0<=i["slot"]<i["size"]
            or i.get("confirm") not in ("release","click")
            or type(proof.get("current")) is not int or not 0<=proof["current"]<8):
        return None
    if item in _HEALS:
        if not 0<number(o.get("health_ratio"))<=.68 or (o.get("inventory") or {}).get(item,0)<1:
            return None
    elif item in _BARRELS:
        if (phase!="hunt" or o["mounted"] or i.get("moving") or not o.get("barrel_can_place")
                or (o.get("wakeup") or {}).get("stage")!="verify"):
            return None
    elif item!="whetstone" or not o["mounted"] or not o.get("mount_navigating") or o.get("sharpness_full"):
        return None
    if i.get("auto"):
        if (item not in _HEALS or proof.get("kind")!=2 or proof.get("value")!=105
                or i.get("sprint") and not o["mounted"]):return None
    elif proof.get("kind")!=0 or type(proof.get("value")) is not int or proof["value"]<1:
        return None
    x,y=_left(i) if i.get("moving") else (0,0)
    buttons=int(B.LB | (B.RB if i.get("moving") and i.get("sprint") else 0))
    if i.get("arrow") or proof.get("current")!=i["page"]:return None
    rx,ry=vector(360*i["slot"]/i["size"])
    click=i["confirm"]=="click"
    edge=.298 if click else .250
    parts=[(0,edge+.070,Report(buttons,lx=x,ly=y)),(.145,edge,Report(rx=rx,ry=ry))]
    if click:parts.append((.210,.278,Report(int(B.RS))))
    return _timeline(parts)


def _continue_radial(pending,move):
    """Keep the original stick/confirm/release edges during a steering update."""
    if not pending or not move:return move
    segments=[]
    start=0.
    end=pending[-1].until
    for pulse in pending:
        held=pulse.report
        segments.append((start,pulse.until,Report(int(held.buttons & ~B.RB),rx=held.rx,ry=held.ry)))
        start=pulse.until
    start=0.
    for pulse in move:
        rep=pulse.report
        if rep.buttons & ~int(B.RB):return move
        segments.append((start,pulse.until,Report(rep.buttons,lx=rep.lx,ly=rep.ly)))
        if pulse.until>end:segments.append((max(start,end),pulse.until,Report(rx=rep.rx,ry=rep.ry,lt=rep.lt)))
        start=pulse.until
    return _timeline(segments)


def plan(intent, *, obs=None, phase="", held=NEUTRAL, profile=None, pending=()):
    """Pure, offline-replayable plan. None means reject and release."""
    p=profile or Profile()
    o=obs or {}
    i={"action":intent} if isinstance(intent,str) else intent
    if not isinstance(i,dict) or not isinstance(o,dict) or not isinstance(held,Report):return None
    name=i.get("action",i.get("kind"))
    if not isinstance(name,str) or not valid_ride_input(name,o,phase):return None
    if name=="release" and not i.get("track_blade"):return ()
    parts=[]

    def add(rep,end,begin=0.):
        if end>begin:parts.append((begin,end,rep))

    def tap(button,end,start=0.,continuous=False):
        if not continuous and held.buttons & button:
            start=max(start,.034)
        add(Report(int(button)),start+end,start)

    try:
        if name in ("radial_page","radial_use"):
            return _radial_plan(i,o,phase)
        duration=_tap_duration(i,name)
        if name=="ride_weapon":
            tap(B.RB,duration)
        elif name=="ride_knife":
            tap(B.Y,duration)
        elif name=="ride_brace":
            add(Report(rt=255),duration)
        elif name=="quest_skip":
            if (phase!="loot" or not rey_mission(o) or o.get("success") is not True
                    or o.get("player_ready") is not True or o.get("playing") is not False
                    or o.get("result") or o.get("failed") or o.get("loading") or o.get("ending")):
                return None
            if i.get("mode")=="camera":
                tap(B.VIEW,.095)
            elif (i.get("mode")=="return" and o.get("hunter_action_name")=="app.PlayerCommonAction.cIdle"
                    and o.get("drawn") is False and o.get("mounted") is False and o.get("move_action_enabled") is True
                    and type(i.get("carved")) is int and i["carved"]>=1
                    and (i.get("proof")=="exhausted" or i.get("proof")=="three_and_disabled" and i["carved"]>=3)):
                tap(B.VIEW,1.6)
            else:
                return None
        elif name=="blade_aim":
            # Never re-press Y, extend an offset or cancel a pending button
            # edge to move the right stick. Copy only ongoing blade inputs.
            if o.get("drawn") is not True or p.focus!="hold" or not i.get("track_blade"):
                return None
            edge=0.
            for sub in pending:
                v=sub.report
                if v.rt or int(v.buttons) & ~int(B.Y|B.B):return None
                add(Report(v.buttons,lx=v.lx,ly=v.ly),sub.until,edge)
                edge=sub.until
            if "extend_offset" in i:
                # Extend only the unbroken Y+B prefix. A release which has
                # already passed must stay released, even on a delayed tick.
                extra=number(i["extend_offset"])
                chord=int(B.Y|B.B)
                if (phase!="hunt" or not rey_mission(o) or o.get("quest_asset_id")!="650002"
                        or o.get("hunter_motion_bank_id")!=20 or o.get("hunter_motion_id")!=474
                        or (o.get("hunter_action_name") or "").split(".")[-1]!="cParryCharge"
                        or not 0<extra<=.181 or held.buttons!=chord or held.rt or not pending):
                    return None
                until=0.
                for sub in pending:
                    if sub.report.buttons!=chord:break
                    until=sub.until
                if not 0<until<=.5:return None
                add(Report(chord),until+extra,until)
        elif name=="release":
            pass
        elif name=="hook_pillar":
            q=o.get("rock_scan") or {}
            if (not isinstance(q,dict) or o.get("drawn") is not False or o.get("mounted") is not False
                    or not rey_mission(o) or o.get("slinger_aim_active") is not True
                    or q.get("status")!="loaded" or q.get("targeted") is not True or q.get("launched")
                    or q.get("uid_target")!=o.get("target_unique_index") or not q.get("uid")
                    or q.get("slinger") is not True):
                return None
            add(Report(lt=255),duration+.06)
            tap(B.B,duration)
        elif name=="slinger_aim":
            if o.get("drawn") is not False or o.get("mounted") is not False:return None
            x,tx=p.camera(i.get("degrees",0),True)
            y,ty=p.camera(i.get("pitch",0),True)
            gain=min(1,32767/max(1,math.hypot(x,y)))
            span=max(tx,ty)
            add(Report(rx=round(x*gain),ry=round(y*gain)),span)
            if p.focus=="hold" or not o.get("slinger_aim_active"):
                add(Report(lt=255),.29 if p.focus=="hold" else .085)
        elif name=="turn":
            value,span=p.camera(i.get("degrees",0))
            add(Report(rx=value),span)
            # A camera correction must not implicitly cancel a held aim.
            # In 8a0d50 the first turn cleared LT at slash f3, well
            # before the earliest focus-strike input at slash f32.
            if (p.focus=="hold" and held.lt and not i.get("exit_focus")
                    and (o.get("focus_active") or o.get("slinger_aim_active") or i.get("maintain_focus"))):
                add(Report(lt=255),max(.56,span))
        elif name in MOVE:
            x,y=_left(i)
            add(Report(lx=x,ly=y),duration)
            if name=="dodge":
                if i.get("dive") is True:
                    add(Report(int(B.RB)),duration)
                tap(B.A,min(.12,duration))
            elif i.get("exit_focus") is True:
                if p.focus=="toggle":add(Report(lt=255),.085)
            elif name=="sprint" or i.get("sprint") is True:
                add(Report(int(B.RB)),duration)
            elif p.focus=="hold" and (held.lt and o.get("focus_active") or
                                      i.get("face_step") and o.get("drawn") is True):
                add(Report(lt=255),duration)
            if "steer_degrees" in i:
                value,span=p.camera(i["steer_degrees"],True)
                add(Report(rx=value),min(span,duration))
            if name!="dodge" and i.get("use_selected") is True:
                tap(B.X,min(duration,.085))
        elif name=="attack" and i.get("quick_rise"):
            if (phase!="hunt" or not rey_mission(o) or not o.get("drawn") or o.get("mounted") is not False
                    or o.get("weapon_type")!=0 or o.get("hunter_motion_bank_id")!=20
                    or o.get("hunter_motion_id")!=217 or not (o.get("hunter_action_name") or "").endswith(".cTackle")
                    or not 30<=number(o.get("hunter_action_frame",-1))<=75 or duration>.15):
                return None
            tap(B.Y|B.B,duration)
        elif name in ("charge","attack"):
            # Do not interrupt repeated sustain requests. A second attack,
            # including one that follows a held Y, needs a new edge.
            start=.034 if held.buttons&B.Y and (name=="attack" or not i.get("sustain")) else 0.
            if "draw_direction" in i or "draw_yaw" in i or i.get("forward") is True:
                x,y=_left(i,True)
                add(Report(lx=x,ly=y),start+min(.16,duration))
            add(Report(int(B.Y)),start+duration,start)
            if (p.focus=="hold" and o.get("focus_active") and held.lt) or i.get("focus") is True:
                add(Report(lt=255),start+duration if p.focus=="hold" else .085)
        elif name=="guard":
            add(Report(rt=255),duration)
        elif name=="offset":
            tap(B.Y|B.B,duration)
        elif name=="tackle":
            origin=i.get("tackle_source")
            if origin=="roll_tackle":tap(B.Y,duration)
            elif origin=="side_tackle":tap(B.B,duration)
            elif origin is not None:return None
            elif held.buttons&B.Y:
                add(Report(int(B.Y)),min(duration,.055))
                tap(B.B,duration)
            elif i.get("confirmed_charge") is True:
                tap(B.B,duration)
            else:return None
        elif name=="focus":
            # The controller layout is independent of the keyboard Alt toggle.
            active=o.get("focus_active") or o.get("slinger_aim_active")
            if active and p.focus=="hold":return ()
            add(Report(lt=255),max(.47,duration) if p.focus=="hold" else .085)
        elif name=="focus_strike":
            active=i.get("focus_active") or o.get("focus_active")
            already=bool(held.lt) if p.focus=="hold" else bool(active)
            start=.0 if already else .045
            if not already or p.focus=="hold":
                add(Report(lt=255),duration+start+.04 if p.focus=="hold" else .085)
            tap(B.RB,duration,start)
        elif name=="slinger_shot":
            aim=p.focus=="hold" or i.get("hold_aim") is True
            start=.045 if aim and not held.lt else 0.
            if aim:add(Report(lt=255),start+duration+.03)
            add(Report(rt=255),start+duration,start)
        elif name=="next_item":
            # Keep LB down between successive cursor updates (~200ms).
            # Repeated taps of LB alone can also re-center the camera.
            add(Report(int(B.LB)),.36)
            cycle=B[p.item_cycle]
            if i.get("reverse"):cycle={B.B:B.X,B.X:B.B,B.RIGHT:B.LEFT,B.LEFT:B.RIGHT}[cycle]
            tap(cycle,.077,.034 if held.buttons & B.LB else .075)
        elif name in TAP:
            button=TAP[name]
            # X with a sheathed weapon uses the selected item. Never
            # repeat a stale sheath command if sheathing is confirmed.
            if name=="sheathe" and o.get("drawn") is False:return ()
            if name=="confirm":
                button=B.B if phase=="loot" else B[p.confirm]
            elif name=="back":button=B.B if p.confirm=="A" else B.A
            elif name=="sneak_attack" and i.get("rear_approach"):
                if (phase!="hunt" or not rey_mission(o) or o.get("in_combat") is not False
                        or o.get("mounted") is not False or o.get("drawn") is not False):
                    return None
                x,y=_left(i)
                add(Report(lx=x,ly=y),.175)
            # Release the item modifier before using X, including cases
            # where the cursor reached the requested item on the first tap.
            start=.045 if held.buttons & B.LB and button in (B.X,B.B) else 0.
            tap(button,duration,start,continuous=name in ("mount_accelerate","sheathe"))
        else:
            return None
        if (i.get("track_blade") and p.focus=="hold" and o.get("drawn") is True
                and name in ("attack","charge","secondary","offset","tackle","blade_aim","release","turn","focus_strike")):
            value,span=p.camera(i.get("blade_yaw",0))
            add(Report(lt=255),.38)
            add(Report(rx=value),min(.135,span))
        return _timeline(parts)
    except (TypeError,ValueError,OverflowError):
        return None

class GamepadExecutor:
    """One owned device, one interruptible order, and a fail-closed timer."""
    backend = "gamepad"
    def __init__(self, game_exe=None, *, target=None, foreground=None, profile=None,
                 clock=time.perf_counter, threaded=True):
        self.clock=clock
        self.profile=profile or Profile.load()
        self.foreground=foreground if foreground is not None else GameWindow(game_exe).foreground
        self.target=target if target is not None else XboxTarget()
        self.slot=self.target.index
        self.current=NEUTRAL
        self._plan=()
        self._start=None
        self._lock=threading.RLock()
        self._exit=threading.Event()
        self._fault=None
        self._closed=False
        self._thread=None
        self.feedback={"reports":0,"matched":0,"lost_focus":0}
        self.last_request=None
        self._read=False
        self._order_id=0
        self._radial=False
        self._ack_index=-1
        self._receipts=deque(maxlen=32)
        if threaded:
            self._thread=threading.Thread(target=self._watch,daemon=True,name="Gamepad release timer")
            self._thread.start()
        atexit.register(self.close)

    def _send(self,value,force=False):
        if force or value!=self.current:
            self.target.send(value)
            self.current=value
            self.feedback["reports"]+=1
            self._read=False

    def _zero(self):
        self._radial=False
        self._plan=()
        self._start=None
        self._send(NEUTRAL)

    def wait_for_game(self, stop):
        """Allow the game to recognize a newly attached, neutral pad."""
        ready=time.monotonic()+2.8
        while time.monotonic()<ready:
            if stop():return False
            self.poll()
            time.sleep(.04)
        return True

    def take_receipts(self):
        """Observed states, independent of scheduling and game animations."""
        with self._lock:
            batch=list(self._receipts)
            self._receipts.clear()
            return batch

    def release(self):
        with self._lock:
            if not self._closed:self._zero()

    def close(self):
        self._exit.set()
        if self._thread and threading.current_thread() is not self._thread:
            self._thread.join(.35)
        with self._lock:
            if self._closed:return
            self._closed=True
            atexit.unregister(self.close)
            try:
                self._zero()
            finally:
                self.target.close()

    def _watch(self):
        try:
            with InputTimer() as timer:
                while not self._exit.is_set():
                    # Use a shorter final wait at each button edge. A
                    # 35 ms tap need not round up to another full poll.
                    with self._lock:
                        self.poll()
                        delay=.004
                        if self._plan:
                            elapsed=self.clock()-self._start
                            edge=next((p.until for p in self._plan if p.until>elapsed),elapsed)
                            delay=clamp(edge-elapsed,.0005,delay)
                    timer.sleep(delay)
        except Exception as exc:
            with self._lock:
                self._fault=exc
            self.close()

    def poll(self):
        with self._lock:
            if self._fault:raise OSError("Virtual gamepad disconnected") from self._fault
            if self._closed or not self._plan:return
            if not self.foreground():
                self.feedback["lost_focus"]+=1
                self._zero()
                return
            elapsed=self.clock()-self._start
            if elapsed<0:
                self._zero()
                return
            index=next((k for k,p in enumerate(self._plan) if elapsed<p.until),None)
            if index is None:
                self._zero()
                return
            pulse=self._plan[index]
            self._send(pulse.report)
            if self._ack_index!=index:
                state=self.target.reader.read(self.slot)
                if state is None:raise OSError("Owned XInput slot is no longer available")
                if state==self.current:
                    if not self._read:self.feedback["matched"]+=1
                    self._read=True
                    self._ack_index=index
                    self._receipts.append({"order":self._order_id,"step":index,
                                           "after_ms":round((self.clock()-self._start)*1000,2)})

    def _submit(self, order):
        if self._closed:
            raise OSError("Virtual gamepad closed")
        if order is None or not self.foreground():
            self._zero()
            self.last_request=None
            return False
        self._start=self.clock()
        self._plan=order
        self._order_id+=1
        self._ack_index=-1
        self.last_request={"slot":self.slot,"order":self._order_id,
                           "sequence":[{"until_ms":round(p.until*1000),**p.report.summary()} for p in order],
                           **self.feedback}
        if not order:
            self._zero()
            return True
        try:
            self._send(order[0].report)
            return True
        except BaseException:
            self._zero()
            raise

    def apply(self, intent, *, obs=None, phase=""):
        with self._lock:
            self.poll()
            name=intent.get("action") if isinstance(intent,dict) else None
            if self._radial and name in ("approach","strafe","sprint") and self._start is not None:
                origin=self.clock()
                tail=tuple(p for p in residual(self._plan,origin-self._start) if p.report.buttons & B.LB)
                urgent=any((obs or {}).get(k) for k in ("ground_escape","storm","beam_risk","rail_escape","damage_action"))
                if tail and not urgent:
                    normal=plan(intent,obs=obs,phase=phase,held=self.current,profile=self.profile)
                    sent=self._submit(_continue_radial(tail,normal))
                    if sent:self._start=origin
                    return sent
            self._radial=name in ("radial_use","radial_page")
            if name=="blade_aim":
                # Planning time must not move any release deadline. A measured
                # offset correction can lengthen an existing hold explicitly.
                origin=self.clock()
                tail=residual(self._plan,origin-self._start) if self._start is not None else ()
                order=plan(intent,obs=obs,phase=phase,held=self.current,profile=self.profile,pending=tail)
                if order is None:return False
                sent=self._submit(order)
                if sent:self._start=origin
                return sent
            return self._submit(plan(intent,obs=obs,phase=phase,held=self.current,profile=self.profile))

    def sprinting(self):
        with self._lock:
            return bool(self.current.buttons & B.RB and self.current.ly>0)

    def frame(self, report, duration=.10):
        """Short, renewable raw reports for a future vision controller."""
        with self._lock:
            if not isinstance(report,Report) or type(duration) not in (float,int) or not .01<=duration<=.25:
                self.release()
                return False
            return self._submit((Pulse(duration,report),))

    def __enter__(self):
        return self

    def __exit__(self,*exc):
        self.close()
