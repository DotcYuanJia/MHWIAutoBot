"""Estimate Great Sword walking, rolling, sheathing and strike clocks from local traces."""
from collections import defaultdict
from pathlib import Path
from statistics import median
import argparse
import math

if __package__:
    from .duel_windows import same_hunt, name, stream
else:
    from duel_windows import same_hunt, name, stream


def observations(path):
    for row in stream(path):
        o=row.get("obs") or {}
        p=o.get("player_position")
        if not same_hunt(row) or not p or o.get("mounted") or not row.get("observed_at"):continue
        key=row.get("intent") if row.get("dispatch")=="sent" else None
        yield dict(t=row["observed_at"],u=o["target_unique_index"],x=p["x"],y=p["y"],z=p["z"],
                   h=name(o.get("hunter_action_name")),f=o.get("hunter_action_frame",-1),
                   b=o.get("hunter_motion_bank_id"),j=o.get("hunter_motion_id"),
                   hp=o.get("health",0),hit=o.get("hit_count"),damage=o.get("hit_damage"),
                   hurt=o.get("damage_action"),last=name(o.get("last_hit_action")),
                   order=(key or {}).get("action"),d=o.get("aim_distance"),height=o.get("aim_height",0))


def dist(a,b):
    return math.hypot(b["x"]-a["x"],b["z"]-a["z"])


def linked(a,b):
    return a["u"]==b["u"] and 0<b["t"]-a["t"]<.35 and a["hp"]>0 and b["hp"]>0


def pieces(rows):
    start=0
    for i in range(1,len(rows)):
        a,b=rows[i-1],rows[i]
        if not linked(a,b) or b["h"]!=a["h"] or b["f"]+10<a["f"]:
            if linked(a,b) and 0<=rows[start]["f"]<=15 and not b["hurt"]:
                yield rows[start:i],b
            start=i


def fit(paths):
    samples=defaultdict(list)
    def add(k,v):samples[k].append(v)
    for path in paths:
        rows=list(observations(path))
        for piece,b in pieces(rows):
            a=piece[0]
            h,n=a["h"],b["h"]
            dt=b["t"]-a["t"]
            gap=dist(a,b)
            if h in ("cMove","cAimWalk","cDash","cRun") and dt>.26 and gap>.5:
                for s,t in zip(piece,piece[1:]):
                    if t["f"]<13:continue
                    speed=dist(s,t)/(t["t"]-s["t"])
                    if .2<speed<11:add("walk" if h in ("cMove","cAimWalk") else h[1:].lower(),speed)
            if a["b"]==20 and a["j"]==60 and h in ("cDodgeFront","cDodge"):
                branch={"cMove":"roll","cWpDodgeOff":"to_stow"}.get(n)
            elif h=="cWpMoveOff" and n=="cDash":branch="stow"
            elif h=="cWpDodgeOff" and n=="cDash":branch="roll_exit"
            else:branch=None
            if branch and .25<dt<2.2:
                add(branch+"_t",dt)
                add(branch+"_d",gap)
            if h in ("cWpDodgeOff","cWpMoveOff"):
                switch=40 if h=="cWpDodgeOff" else 51
                q=min(piece,key=lambda r:abs(r["f"]-switch))
                if abs(q["f"]-switch)<5:
                    add("roll_edge" if switch==40 else "stow_edge",dist(a,q))
        for i,a in enumerate(rows):
            if a["order"]!="attack" or a["hit"] is None or a["hurt"] or not a["d"]:continue
            if a["h"] in ("cDash","cRun","cDashStop","cRunStop","cWpDodgeOff","cWpMoveOff"):key="draw"
            elif a["h"] in ("cMove","cIdle","cAimIdle","cAimWalk"):key="cut"
            else:continue
            start=a
            for b in rows[i+1:i+27]:
                if not linked(start,b) or b["t"]-a["t"]>1.75:break
                if (b["hit"] or 0)>a["hit"] and b["last"]=="cVerticalSlash":
                    add(key+"_touch",b["t"]-a["t"])
                    add(key+"_reach",math.sqrt(max(0,a["d"]**2-a["height"]**2)))
                    break
                if b["hurt"] or b["order"] in ("attack","dodge","tackle","guard","offset"):break
                start=b
    return samples


def render(samples):
    """Median and interquartile interval. The policy uses the actual clip switch as a gate."""
    out=["-- Fit by calibration/fit_approach.py. Median, Q1, Q3, samples. Seconds and metres.","return {"]
    for k,v in sorted(samples.items()):
        u=sorted(v)
        out.append("    %s={%.3f,%.3f,%.3f,%d},"%(k,median(u),u[len(u)//4],u[(3*len(u))//4],len(u)))
    return "\n".join(out+["}",""])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    parser.add_argument("--out",type=Path)
    a=parser.parse_args()
    t=render(fit(a.logs))
    if a.out:a.out.write_text(t,encoding="utf8",newline="\n")
    else:print(t,end="")
