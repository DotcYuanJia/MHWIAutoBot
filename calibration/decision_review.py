"""Read the hunter's timeline independently of navigation and aim labels."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
from statistics import median
if not __package__:
    import sys
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from autobot.quests import rey_mission


ATTACKS=("cVerticalSlash","cStrongVerticalSlash","cSpiritVerticalSlash","cSideSlash",
         "cStrongSideSlash","cSpiritSideSlash","cParrySlash","cUpSlash","cPenetrateSlash",
         "cStealthAttack","cStealthJumpAttack","cCloseSlash")
INPUTS={"attack","charge","offset","secondary","focus_strike","sneak_attack"}
MAX_GAP=.65


def val(x):
    return type(x) in (int,float) and math.isfinite(x)


def name(o):
    return (o.get("hunter_action_name") or "").rsplit(".",1)[-1]


def event(r):
    return (r.get("intent") or {}).get("action")


def valid(r):
    o=r.get("obs") or {}
    return (r.get("foreground") is True and o.get("playing") is True
            and rey_mission(o,r.get("quest"))
            and o.get("target_found") is True and val(o.get("target_unique_index"))
            and o["target_unique_index"]>=0 and not o.get("loading")
            and o.get("hit_tracking") is True and not o.get("hit_hook_error")
            and val(o.get("hit_count")) and val(o.get("hit_damage"))
            and val(o.get("health")) and o["health"]>0 and val(o.get("distance")))


def pair(a,b):
    if not valid(a) or not valid(b) or not 0<b["elapsed"]-a["elapsed"]<=MAX_GAP+1e-9:
        return False
    x,y=a["obs"],b["obs"]
    if (a.get("boot"),a.get("session"),x["target_unique_index"],x["quest_id"]) != (
            b.get("boot"),b.get("session"),y["target_unique_index"],y["quest_id"]):
        return False
    n,d=y["hit_count"]-x["hit_count"],y["hit_damage"]-x["hit_damage"]
    return (n==0 and d==0) or (n>0 and d>0)


def active_defense(o):
    return o.get("guard_active") or name(o).startswith(("cGuard","cDodge","cAimDodge","cTackle"))


def stage(row):
    o=row["obs"]
    a=name(o)
    if o.get("damage_action") or a.startswith(("cDamage","cSmash","cDown","cSlip","cDie")):
        return "受击/恢复"
    if o.get("mounted") or a.startswith("cPorter"):return "骑乘/上下鸟"
    if active_defense(o):return "防御动作"
    if a.startswith(ATTACKS) or "Charge" in a:return "攻击/蓄力"
    if o.get("wakeup"):return "眠爆准备"
    if (o.get("pursuit") or {}).get("block"):return "接近停滞"
    if o.get("decision_owner")=="anticipate" or (o.get("combat_plan") or {}).get("prepare"):
        return "预测走位"
    if o.get("decision_owner")=="evade" or row.get("detail")=="defending" or o.get("rey_response"):
        return "威胁走位"
    if event(row)=="turn" or row.get("detail")=="align hunter with strike point":return "转向"
    if a.startswith(("cRun","cWalk","cMove","cDash","cAttackToWalk")):return "徒步移动"
    if a.startswith("cIdle"):return "待机"
    return "其他" if a else "无动作读数"


def swings(rows,start):
    """Partition actual attack actions. A new input can precede the
    current hit, so never give it credit for that hit. Treat gaps and
    mixed/missing callback identities as unknown instead of misses.
    """
    result=[]
    current=previous=None
    queued=None
    for i in range(start,len(rows)):
        r=rows[i]
        o=r.get("obs") or {}
        t=r["elapsed"]
        if not o.get("playing") and (r.get("outcome") or o.get("ending") or o.get("result")):
            break
        if previous is None or not pair(previous,r):
            current=queued=None
            previous=r if valid(r) else None
            if previous and event(r) in INPUTS and r.get("dispatch")=="sent":queued=i
            continue
        p=previous["obs"]
        h=name(o)
        # L223-L227 of ab5b83: the same vertical slash blends 20/302
        # into 20/213 before the first hit. Keep the animation together.
        key=h
        f,prev=o.get("hunter_action_frame"),p.get("hunter_action_frame")
        restart=(val(f) and val(prev) and f+6<prev and o.get("hunter_motion_id")==p.get("hunter_motion_id")
                 and o.get("hunter_motion_bank_id")==p.get("hunter_motion_bank_id"))
        old=current
        if current and (current["key"]!=key or restart):
            current["finished"]=True
            current=None
        if (active_defense(o) and h!=name(p)) or o.get("mounted") or o.get("damage_action"):
            queued=None
        if queued is not None and t-rows[queued]["elapsed"]>3.5:queued=None
        if h.startswith(ATTACKS) and current is None:
            # Do not assume an entire swing was observed if the trace
            # first reappeared partway through its animation.
            if h!=name(p) or restart:
                current=dict(key=key,first=i,last=i,request=queued,finished=False,
                             hits=0,damage=0,uncertain=False)
                result.append(current)
                queued=None
        if current:current["last"]=i
        hits=o["hit_count"]-p["hit_count"]
        if hits:
            cause=(o.get("last_hit_action") or "").rsplit(".",1)[-1]
            options=[current] if current is old else [old,current]
            match=[w for w in options if w and w["key"]==cause]
            if hits==1 and len(match)==1:
                match[0]["hits"]+=1
                match[0]["damage"]+=o["hit_damage"]-p["hit_damage"]
            else:
                for w in options:
                    if w:w["uncertain"]=True
        if event(r) in INPUTS and r.get("dispatch")=="sent":
            queued=i
        previous=r
    for w in result:
        w["result"]="hit" if w["hits"] else "unknown" if w["uncertain"] or not w["finished"] else "empty"
    return result


def audit(rows):
    """An unobserved interval is neither failed defense nor zero progress."""
    start=next((i for i,r in enumerate(rows) if valid(r) and r["obs"]["distance"]<=16
                and r["obs"].get("mounted") is False),None)
    if start is None:return None
    parts=Counter()
    periods=[]
    seen=set()
    sent={}
    receipts=Counter()
    hit_times=[]
    mix=Counter()
    post=[]
    run=None
    recovery=None
    unknown=0
    far=0
    switched=reset=0
    part_time=Counter()
    last=-1
    for i in range(start,len(rows)):
        r=rows[i]
        t=r["elapsed"]
        o=r.get("obs") or {}
        if not o.get("playing") and (r.get("outcome") or o.get("ending") or o.get("result")):break
        prev=rows[i-1] if i>start else None
        continuous=bool(prev and pair(prev,r))
        dt=t-prev["elapsed"] if prev else 0
        if not continuous:
            run=recovery=None
            if prev:unknown+=max(0,dt)
            if not valid(r):continue
        if last<0:last=t
        last=t
        choice=o.get("aim_decision")
        if choice:
            parts["evaluated"]+=1
            if choice.get("changed") and choice.get("ready") and not choice.get("original_ready"):
                parts["alternative"]+=1
                if choice.get("applied") and event(r) in INPUTS and r.get("dispatch")=="sent":
                    parts["switched_attack"]+=1
        if r.get("dispatch")=="sent" and event(r) in INPUTS:
            rid=(r.get("intent") or {}).get("request_id")
            if rid is not None:sent[(r.get("session"),rid)]=t
        reply=o.get("order_result") or {}
        key=(r.get("session"),reply.get("id"))
        if key in sent and key not in seen:
            seen.add(key)
            receipts[reply.get("state","unknown")]+=1
        if continuous:
            p=prev["obs"]
            if p.get("aim_kind") and o.get("aim_kind") and p["aim_kind"]!=o["aim_kind"]:
                switched+=1
                if prev.get("arrived_at") is not None and r.get("arrived_at") is None:reset+=1
            st=stage(prev)
            mix[st]+=dt
            if p["distance"]>20:far+=dt
            pd=p.get("aim_decision")
            if pd:
                part_time["evaluated"]+=dt
                if pd.get("changed") and pd.get("ready") and not pd.get("original_ready"):
                    part_time["alternative"]+=dt
                if pd.get("original_block"):part_time[pd["original_block"]]+=dt
            if not run:
                run={"first":i-1,"last":i-1,"mix":Counter(),"phases":Counter(),"sent":0,"orders":0}
            if active_defense(p) and not active_defense(o):
                recovery={"at":t,"line":i+1}
                post.append(recovery)
            if recovery and t-recovery["at"]<20:
                if (o.get("aim_decision") or {}).get("ready") and o.get("move_action_enabled") and not o.get("damage_action"):
                    recovery.setdefault("geometry",t-recovery["at"])
                if event(r) in INPUTS and r.get("dispatch")=="sent":
                    recovery.setdefault("sent",t-recovery["at"])
                if name(o).startswith(ATTACKS):
                    recovery.setdefault("attack",t-recovery["at"])
                if o["hit_count"]>p["hit_count"]:
                    recovery["hit"]=t-recovery["at"]
                    recovery=None
            else:recovery=None
            if o["hit_count"]>p["hit_count"]:
                hit_times.append((t,o["hit_count"]-p["hit_count"],o["hit_damage"]-p["hit_damage"]))
                run=None
            else:
                if run["last"]==run["first"]:periods.append(run)
                run["last"]=i
                run["mix"][st]+=dt
                run["phases"][prev.get("phase","?")]+=dt
                if event(prev) in INPUTS:
                    run["orders"]+=1
                    run["sent"]+=prev.get("dispatch")=="sent"
    for w in periods:
        w["start"]=rows[w["first"]]["elapsed"]
        w["end"]=rows[w["last"]]["elapsed"]
        w["duration"]=w["end"]-w["start"]
    return dict(start=start,arrival=rows[start]["elapsed"],last=last,unknown=unknown,coverage=sum(mix.values()),
                far=far,ts=hit_times,periods=sorted(periods,key=lambda x:-x["duration"]),mix=mix,
                parts=parts,part_time=part_time,post=post,sent=len(sent),replies=receipts,switches=switched,resets=reset,
                swings=swings(rows,start))


def summarize(path):
    rows=[]
    with path.open(encoding="utf-8-sig") as f:
        for ln,line in enumerate(f,1):
            if not line.strip():continue
            try:r=json.loads(line)
            except json.JSONDecodeError:
                if not line.endswith("\n"):break
                raise
            r["line"]=ln
            rows.append(r)
    result=audit(rows)
    if not result:return [f"## {path.stem}","缺少符合条件的目标、猎人或命中回读。"]
    v=result
    def duration(items):
        return "、".join(f"{k} {t:.1f}s" for k,t in items.most_common() if t>=.05)
    near60=[x for x in v["ts"] if x[0]<=v["arrival"]+60]
    lines=[f"## {path.stem}","",f"首次下鸟且根距 ≤16 米在 {v['arrival']:.2f} 秒（L{rows[v['start']]['line']}）。"
           f"随后 60 秒的可比采样新增 {sum(x[1] for x in near60)} 次主猎人命中，{sum(x[2] for x in near60):.1f} 伤害。",
           f"到场后有效区间 {v['coverage']:.1f} 秒，其中根距超过 20 米 {v['far']:.1f} 秒。不可比较 {v['unknown']:.1f} 秒。",
           f"瞄准部位类型切换 {v['switches']} 次，切换同一拍丢失到场标识 {v['resets']} 次。",
           "",duration(v["mix"]),"","| 连续未见主猎人命中的时间 | 原始行号 | 阶段 | 实际动作构成 | 进攻请求 / 已派发 |",
           "| --- | --- | --- | --- | ---: |"]
    for w in v["periods"][:3]:
        lines.append(f"| {w['start']:.2f}–{w['end']:.2f}（{w['duration']:.2f}s） | L{rows[w['first']]['line']}–{rows[w['last']]['line']} | "
                     f"{duration(w['phases'])} | {duration(w['mix'])} | {w['orders']} / {w['sent']} |")
    lines+=["","| 实际攻击动作 | 有本人同名命中 | 完整观察未见命中 | 未知 | 确认伤害 |",
            "| --- | ---: | ---: | ---: | ---: |"]
    for h in sorted({w["key"] for w in v["swings"]}):
        group=[w for w in v["swings"] if w["key"]==h]
        count=Counter(w["result"] for w in group)
        lines.append(f"| {h} | {count['hit']} | {count['empty']} | {count['unknown']} | "
                     f"{sum(w['damage'] for w in group):.1f} |")
    lines+=["",f"防御动作结束共 {len(v['post'])} 次。以下秒数是各自有回读的样本中位数。"]
    for k,label in [("geometry","部位进入范围且可移动"),("sent","进攻派发"),("attack","攻击动作"),("hit","本人命中")]:
        values=[r[k] for r in v["post"] if k in r]
        lines.append(f"- {label} "+(f"{median(values):.2f} 秒，{len(values)} 段。" if values else "未观察到或未记录。"))
    if v["parts"]["evaluated"]:
        lines+=["",f"部位对照 {v['part_time']['evaluated']:.2f} 秒。原点够不到、另有可达部位 {v['part_time']['alternative']:.2f} 秒，"
                 f"这种情况下实际切点并派发进攻 {v['parts']['switched_attack']} 次。",
                 f"已派发且有请求编号的进攻 {v['sent']} 次。匹配回读 {dict(v['replies'])}，未见对应记录 {v['sent']-sum(v['replies'].values())} 次。"]
        switched=[]
        for r in v["swings"]:
            if r["request"] is None:continue
            a=rows[r["request"]]
            d=a["obs"].get("aim_decision") or {}
            if d.get("applied") and d.get("ready") and not d.get("original_ready"):
                state={"hit":"有同名命中","empty":"未见命中","unknown":"未知"}[r["result"]]
                switched.append(f"- L{a['line']}，{a['elapsed']:.2f}s，{d.get('original')} → {d.get('selected')}，"
                                f"随后 {r['key']} {state}。")
        if switched:
            lines+=["","换点后下一个可配对的攻击动作如下。配对只表示时间先后，无法确认实际命中的关节。",*switched]
    else:lines+=["","旧日志缺少同帧备选部位与进攻请求编号，不能反推未选部位或逐单确认。"]
    return lines


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    args=parser.parse_args()
    lines=["# 历战王煌雷龙 · 独立进展与反击窗口","",
           "以猎人命中计数与伤害同时增加为进展。跨部位和阶段连续统计，切后台、换目标、倒地力尽、缺读、计数异常或相隔超过 0.65 秒断开。"
           "未知时间包含上述断点。未命中区间按连续未增加的相邻样本计，是时长下界，可能包含必要的骑乘、撤离和防御。"
           "反击观察截至下一次防御结束、断档、下一次命中或 20 秒，几何可达不等于安全出刀。旧版没有完整的候选信息。",
           "按攻击动作名切段，真蓄两段分开。只给同名动作记单次、可唯一对应的主猎人回调，含肩撞在内的其他伤害仍计入总进展。"
           "动作从中途开始观察时跳过，未覆盖退出或回调有歧义时保留未知。未见命中可能包含被打断的挥刀。"
           "进攻回读 observed 包含拔刀和蓄力过渡。换点只关联 3.5 秒内最近的已派发进攻，遇到防守、受击或上鸟即断开。"]
    for p in args.logs:lines+=["",*summarize(p)]
    print("\n".join(lines))


if __name__=="__main__":main()
