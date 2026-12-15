"""Optional read-only stopping conditions for the two solo Rey Dau events."""
from dataclasses import dataclass
from autobot.quests import rey_mission


def short(value):
    return (value or "").replace("+", ".").rsplit(".",1)[-1]


def name(o):
    return short(o.get("hunter_action_name"))


@dataclass
class Trial:
    seconds: int
    first: float = None
    last: float = None
    uid: object = None
    previous: dict = None
    stroke: dict = None
    misses: int = 0

    def inspect(self, phase, o, now, foreground):
        if self.first is not None and now-self.first >= self.seconds:
            return "contact budget reached"
        if now > self.seconds+180 and self.first is None:
            return "no contact within travel budget"
        if (self.first is not None and foreground and o.get("health")==0 and not o.get("loading")
                and (rey_mission(o) or o.get("quest_id") in (-1,None)) and name(o).startswith("cDie")):
            return "faint after contact"
        if (not foreground or phase!="hunt" or not rey_mission(o) or o.get("target_id")!=23
                or o.get("target_legendary")!=2 or o.get("weapon_type")!=0
                or not o.get("target_found") or not o.get("playing") or o.get("loading")):
            self.previous=self.stroke=None
            self.misses=0
            return
        who=o.get("target_unique_index"),o.get("target_object_address")
        valid=self.previous and self.uid==who and 0<now-self.last<=.45
        prev=self.previous if valid else {}
        if not valid:
            self.misses=0
            self.stroke=None
        self.uid,self.previous,self.last=who,o,now
        if self.first is None:
            if o.get("mounted") or (o.get("distance") or 999)>16:return
            self.first=now
        if prev.get("health") is not None and o.get("health") is not None:
            loss=prev["health"]-o["health"]
            if loss>=55 or (prev["health"]>0 and o["health"]<=0):
                return f"critical contact, HP -{loss:.1f}"
        if o.get("mounted") or o.get("wakeup") or not o.get("hit_tracking") or not o.get("in_combat"):
            self.stroke=None
            self.misses=0
            return
        h=name(o)
        hit=(o.get("hit_count") or 0)>(prev.get("hit_count") or 0)
        source=short(o.get("last_hit_action"))
        if hit:
            self.misses=0
            if self.stroke and source==self.stroke["action"]:
                self.stroke["hit"]=True
        if self.stroke and self.stroke["action"]!=h:
            if self.stroke["observed"] and not self.stroke["hit"] and not o.get("damage_action"):
                self.misses+=1
            self.stroke=None
            if self.misses>=2:return "two complete swings without a matching hit"
        clip={"cVerticalSlash":(213,43),"cStrongVerticalSlash":(237,65),"cSpiritVerticalSlash2":(248,119)}.get(h)
        if clip and prev and name(prev)!=h and not o.get("damage_action"):
            self.stroke={"action":h,"observed":False,"hit":hit and source==h}
        if self.stroke and clip and o.get("hunter_motion_bank_id")==20 and o.get("hunter_motion_id")==clip[0]:
            if (o.get("hunter_action_frame") or 0)>=clip[1]:self.stroke["observed"]=True
