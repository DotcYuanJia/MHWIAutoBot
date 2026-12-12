"""Fit Great Sword time-to-contact and exit by observed input origin.

Restrict to normal dispatched LMB or a verified leap route during an uninterrupted assigned hunt.
A hit from the previous swing can occur after the next button was pressed.
Only count a matching receipt from the destination stroke.
"""
from collections import defaultdict,Counter
from pathlib import Path
import argparse
import math
import statistics
if __package__:
    from .roll_review import short,samples
    from .exchange_review import groups
else:
    from roll_review import short,samples
    from exchange_review import groups

DEST={"draw":"cVerticalSlash","cut":"cVerticalSlash","guard_cut":"cVerticalSlash",
      "strong":"cStrongVerticalSlash","spirit":"cSpiritVerticalSlash2","leap":"cSpiritSideSlash"}
HOLD={"cCharge","cIdleToCharge","cStrongCharge","cSpiritCharge","cWpMoveOn","cSpiritVerticalSlash"}
STROKES=set(DEST.values())
WALK={"cAttackToWalk","cAttackToWalkLater"}
RUN={"cRun","cRunStop","cDash","cDashStop","cDodgeToRun","cDodgeToDash","cWalkStop","cWalk","cMove","cMoveStop","cIdle"}
STAND={"cIdle","cMove","cMoveStop","cIdleTurn","cAimWalk","cAimWalkStop","cAimIdle","cCloseMove"}
LABEL={"draw":"移动拔刀","cut":"持刀纵斩","guard_cut":"精防回击","strong":"强蓄力斩","spirit":"真蓄力末段","leap":"肩撞后飞身跃入斩"}

def classify(o,h,previous):
    if o.get("drawn") is False:return "draw" if h in RUN else None
    if not o.get("drawn"):return None
    if h in ("cGuardReaction_Tech","cGuardReaction_TechMiddle"):return "guard_cut"
    if h in WALK:
        if o.get("hunter_motion_id")==346 and previous in ("cGuardReaction_Tech","cGuardReaction_TechMiddle"):
            return "guard_cut"
        if o.get("hunter_motion_id")!=341 or (o.get("hunter_action_frame") or 0)>55:return None
        h=previous
    if h=="cVerticalSlash":return "strong"
    if h=="cStrongVerticalSlash":return "spirit"
    if h=="cTackle":
        flags=o.get("gs_flags") or {}
        if not flags:return None
        return "spirit" if flags.get("tackle_category")==2 and flags.get("tackle_index")==17 else "strong"
    if h in STAND:return "cut"


def sent(r):
    return (r.get("intent") or {}).get("action") if r.get("dispatch")=="sent" else None


def cases(rows):
    seg=last_h=prev_h=None
    jobs=[]
    for r,g in groups(rows):
        o=r["obs"];t=r["observed_at"];h=short(o.get("hunter_action_name"))
        if not h or o.get("mounted") or o.get("wakeup") or o.get("hit_tracking") is not True:
            jobs=[];last_h=prev_h=None;continue
        if g!=seg:
            jobs=[];seg=g;last_h=prev_h=None
        if h!=last_h:
            if not (h in WALK and last_h in WALK):prev_h=last_h
            last_h=h
        pending=[]
        for job in jobs:
            dt=t-job["at"]
            if dt>5.6:continue
            damage=o.get("hit_damage",0);hits=o.get("hit_count",0)
            if hits<job["count"] or damage<job["total"]:continue
            if hits>job["count"]:
                callback=short(o.get("last_hit_action"))
                time=o.get("last_hit_time")
                if callback==job["aim"] and time is not None and job["at"]<time<=t+.05 and damage>job["total"]:
                    if not job.get("touch"):
                        job.update(touch=time-job["at"],damage=o.get("last_hit_damage",0))
                job.update(count=hits,total=damage)
            if h in HOLD and h!=job["from"]:
                job.setdefault("windup",dt)
                if job["kind"]=="strong" and h=="cStrongCharge":
                    bit=(o.get("gs_tracks")or{}).get("strong_tackle") or {}
                    if bit.get("source")=="bits" and bit.get("open"):job.setdefault("shoulder",dt)
            if h==job["aim"]:
                job.setdefault("entry",dt)
                bit=(o.get("gs_tracks")or{}).get("dodge") or {}
                if bit.get("source")=="bits" and bit.get("open"):job.setdefault("roll",dt)
            if "entry" in job and h!=job["aim"]:
                job["exit"]=dt
                job["exit_name"]=h
                yield job
            elif not job.get("entry") and (o.get("damage_action") or o.get("prone") or
                    sent(r) in ("tackle","focus_strike","secondary","offset","charge") or
                    h in STROKES and h!=job["from"] or (sent(r)=="attack" and h==job["from"])):
                continue
            else:pending.append(job)
        jobs=pending
        if o.get("damage_action") or o.get("prone") or o.get("in_combat") is False:continue
        if sent(r)=="secondary" and h=="cTackle" and (r.get("intent")or{}).get("leap"):
            k="leap"
        elif sent(r)=="attack":k=classify(o,h,prev_h)
        else:continue
        if not k:continue
        aim=o.get("aim_decision")or{}
        jobs.append({"kind":k,"at":t,"from":h,"previous":prev_h,"aim":DEST[k],"line":r["line"],
                     "name":short(o.get("action_name")),"bank":o.get("motion_bank_id"),"motion":o.get("motion_id"),
                     "frame":o.get("action_frame"),"angle":aim.get("relative"),"selected":aim.get("selected"),
                     "distance":aim.get("distance"),"count":o.get("hit_count",0),"total":o.get("hit_damage",0)})


def quantile(values,q):
    if not values:return None
    return sorted(values)[math.ceil(q*len(values))-1]


def summarize(seq):
    result={}
    for kind in DEST:
        group=[r for r in seq if r["kind"]==kind]
        if not group:continue
        row={"n":len(group)}
        for key in ("entry","touch","roll","shoulder","exit","damage"):
            vals=[r[key]for r in group if key in r]
            row[key+"_n"]=len(vals)
            if vals:
                row[key]=round(statistics.median(vals),3)
                row[key+"_q75"]=round(quantile(vals,.75),3)
        result[kind]=row
    return result


def collect(paths):
    result=[]
    for path in paths:
        for r in cases(samples(path)):
            r["source"]=path.stem[-6:];result.append(r)
    return result


def render(data,paths):
    lines=["-- Observed seconds after a tap or leap. Generated by calibration/gs_commitment.py.",
        "-- "+", ".join(p.stem[-6:]for p in paths),"return {"]
    for kind,g in data.items():
        if g["touch_n"]<8:continue
        line=["n="+str(g["n"])]
        for key in ("entry","touch","roll","shoulder","exit","damage"):
            if g[key+"_n"]>=8:line+=[key+"="+str(g[key]),key+"_q75="+str(g[key+"_q75"])]
        lines.append("    "+kind+"={"+",".join(line)+"},")
    return "\n".join(lines+["}",""])


def report(sets):
    out=["# 大剑普通输入的衔接时钟","",
        "只计目标实例未变、相邻观测不超过 420 毫秒、前台、已派发的普通攻击或肩撞后的飞身跃入斩，且看到了对应动作的开始和结束。"
        "受击或防守中断而未进入目标动作、未观察到结尾、长按蓄力、眠爆和重复输入的旧请求不计。"
        "命中用不同于前一刀的目标动作名、猎人命中计数与伤害增量共同核对。攻击回调与输入取游戏时钟。"
        "因此命中数不能当成全部按键的成功率。","",
        "翻滚开放取实战中首次读到的开放位，样本偏向停留得更久的动作，不把未读到的取消位当作永久锁定。"
        "强肩撞只计强蓄力动作期间的开放位。预输入和实际开始时间分别由实时轨道判断。",""]
    for label,paths,data in sets:
        out.extend(["## "+label,"","记录 "+"、".join(p.stem[-6:] for p in paths)+"。","",
           "| 路线 | 命中 / 完整动作 | 进入动作 s | 命中中位 / P75 s | 翻滚开放 s（样本） | 强肩撞开放 s（样本） | 命中伤害中位 |",
           "|---|---:|---:|---:|---:|---:|---:|"])
        for k,g in data.items():
            def field(n):
                return f"{g[n]:.2f} ({g[n+'_n']})" if n in g else "—"
            touch=f"{g['touch']:.2f} / {g['touch_q75']:.2f}"if 'touch'in g else '—'
            out.append(f"| {LABEL[k]} | {g['touch_n']}/{g['n']} | {g['entry']:.2f} | {touch} | {field('roll')} | {field('shoulder')} | {g.get('damage','—')} |")
        out.append("")
    return "\n".join(out)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("paths",nargs="+",type=Path)
    p.add_argument("--holdout",type=Path,nargs="+",required=True)
    p.add_argument("--report",type=Path)
    p.add_argument("--lua",type=Path)
    a=p.parse_args()
    files=a.paths+a.holdout
    seen={f.resolve()for f in files}
    if len(seen)!=len(files):p.error("Repeated file or fitting/holdout overlap")
    if any(f and f.resolve()in seen for f in (a.report,a.lua)):p.error("Refuse to replace source logs")
    sets=[(name,ls,summarize(collect(ls))) for name,ls in (("拟合",a.paths),("按场留出核对",a.holdout))]
    if a.lua:a.lua.write_text(render(sets[0][2],a.paths),encoding="utf8")
    if a.report:a.report.write_text(report(sets),encoding="utf8")
    else:print(report(sets))


if __name__=="__main__":main()
