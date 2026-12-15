"""Measure how a confirmed defensive interaction returns to offense in a solo Rey Dau event.

Only game and controller evidence is used. A reaction row is not itself
proof of a parry, of an avoided hit or of the damage caused by a command.
"""
from collections import Counter
from pathlib import Path
from statistics import median
import argparse

if __package__:
    from .duel_windows import name, stream, same_hunt
    from .series import independent
else:
    from duel_windows import name, stream, same_hunt
    from series import independent

MAX_GAP = .42
ATTACK={"attack", "offset", "tackle", "focus_strike", "secondary", "charge", "sneak_attack"}
CHASE={481:(20,270),482:(83,160),484:(0,139)}
PARRY={477:(42,216),479:(42,216),480:(42,216)}
NAMES={"guard":"精防","roll":"翻滚","tackle":"肩撞","offset":"相杀反应"}
FREE={"cMove","cAimIdle","cAimWalk","cIdle","cAttackToWalk","cAttackToWalkLater","cMoveStop",
      "cRun","cDash","cWalk","cRunStop","cAimWalkStop","cDashStop"}


def command(r):
    if r.get("dispatch") != "sent":return None
    i=r.get("intent") or {}
    if i.get("sustain") or i.get("wound_finish"):return None
    return i.get("action")


def reaction(o,h):
    if h in ("cGuardReaction_Tech","cGuardReaction_TechMiddle") and o.get("just_guard_action"):
        return "guard"
    if h.startswith(("cDodge","cAimDodge")) and h not in ("cDodgeToRun","cDodgeToDash"):
        return "roll"
    if h=="cTackle":return "tackle"
    if (h.startswith("cParrySlashHit") or h=="cCloseMove") and (o.get("offset_response") or {}).get("proof"):
        return "offset"


def in_range(o,h):
    # A conservative subset of actionable melee samples. Do not infer
    # a legal swing from move_action_enabled alone during a locked hit.
    a=o.get("aim_decision") or {}
    age=o.get("aim_age")
    if (o.get("aim_candidate_uid")!=o.get("target_unique_index")
            or age is None or not 0<=age<=.18 or o.get("prone") or o.get("damage_action")
            or o.get("mounted") or o.get("wakeup") or o.get("ground_escape") or o.get("storm")
            or o.get("beam_risk") or o.get("rail_escape") or o.get("body_attack_read_error")
            or (o.get("body_attack_shapes") or 0)>0 or o.get("gs_sensor_error")
            or o.get("rail_sensor_error") or o.get("ground_sensor_error")
            or (o.get("health") or 0)<=0):return False
    clip=o.get("hunter_motion_id")
    f=o.get("hunter_action_frame")
    # Offset.observe runs before the general aim decision. This chase
    # uses its own reach rather than the standing cut's contact volume.
    if reaction(o,h)=="offset":
        close=h=="cCloseMove"
        interval=(CHASE if close else PARRY).get(clip)
        facing=o.get("facing_bearing_deg")
        return bool(o.get("hunter_motion_bank_id")==20 and interval and f is not None
                    and interval[0]<=f<=interval[1] and facing is not None and abs(facing)<=55
                    and (o.get("aim_distance") or 99)<=(10 if close else 6.5)
                    and not o.get("rey_spark_frame") and not (o.get("enemy_intent") or {}).get("change_requested"))
    if not a.get("ready"):return False
    if h in FREE and o.get("move_action_enabled"):return True
    if o.get("hunter_motion_bank_id")!=20 or f is None:return False
    if h=="cGuardReaction_Tech" and clip==129 and o.get("just_guard_action"):return 10<=f<=90
    if h=="cGuardReaction_TechMiddle" and clip==131 and o.get("just_guard_action"):return 16<=f<=109
    if h=="cTackle" or h.startswith(("cDodge","cAimDodge")):
        t=o.get("gs_tracks") or {}
        allowed=("strong","spirit","offset") if h=="cTackle" else ("tackle","offset")
        for key in allowed:
            b=t.get(key+"_bits") or t.get(key) or {}
            if t.get("slot")==0 and b.get("source")=="bits" and (b.get("pre") or b.get("open")):
                return True
    return False


def opening(o):
    m=name(o.get("action_name"))
    if o.get("motion_bank_id")==4 and m in ("cDamageScarDown","cDamageScarDownCombat","cDamageScarDownFly"):
        return "伤口硬直"
    if o.get("motion_bank_id")!=3:return
    if m=="cDamageCriticalHit" and o.get("motion_id")==79:return "弱点硬直"
    if m=="cDamageDown":return "倒地"
    if m=="cToDamageFallDown":return "空中落地"
    if m=="cDamageTrapIvy":return "藤蔓束缚"
    if m=="cDamagePrePointHit":return "贯穿命中前段"
    if m=="cDamageMax":return "大硬直"
    if m=="cDamageParryFly":return "空中相杀硬直"
    if m=="cDamageParry":return "相杀硬直"


def summarize(rows):
    previous=episode=gap=owner=None
    interactions=[]
    windows=[]
    counts=Counter()
    hits=set()
    rates=[]
    latest={}
    issued={}
    prior_kind=None
    def finish_window():
        if gap and gap["last"]-gap["at"]>=.45:
            windows.append(gap)

    for r in rows:
        latest=r
        o=r.get("obs") or {}
        t=r.get("observed_at")
        if not same_hunt(r) or r.get("phase")!="hunt" or t is None:
            finish_window()
            gap=previous=episode=owner=prior_kind=None
            continue
        actor=(r.get("session"),r.get("boot"),o.get("quest_id"),o.get("target_unique_index"),o.get("target_object_address"))
        if previous is None or owner!=actor or not 0<t-previous<=MAX_GAP:
            finish_window()
            gap=previous=episode=prior_kind=None
        if previous is not None:
            counts["time"]+=t-previous
        previous,owner=t,actor
        h=name(o.get("hunter_action_name"))
        k=command(r)
        line=r.get("line")
        if (o.get("offense") or {}).get("resumed") and k in ATTACK:
            counts["resume"]+=1
        if k in ATTACK:
            counts["attack"]+=1
        if o.get("sheathe_rate"):
            rates.append(o["sheathe_rate"])
        if k=="offset":
            issued[actor,t]={"line":line,"move":name(o.get("action_name")),"started":False,"confirmed":False,"follow":False}
        z=o.get("offset_response") or {}
        if z.get("at") is not None:
            event=issued.get((actor,z["at"]))
            if event and 0<=t-z["at"]<=8:
                event["started"] |= bool(z.get("started"))
                event["confirmed"] |= bool(z.get("started") and z.get("proof"))
                event["follow"] |= bool(z.get("proof") and z.get("state")=="follow_observed")
        kind=reaction(o,h)
        if kind and kind!=prior_kind:
            episode={"at":t,"line":line,"kind":kind,"ready":None,"issued":None}
            interactions.append(episode)
        prior_kind=kind
        if episode and t-episode["at"]>3:
            episode=None
        if episode:
            if episode["ready"] is None and in_range(o,h):
                episode["ready"]=t
            if k in ATTACK:
                episode["issued"]=t
                episode=None

        key=opening(o)
        if gap and key!=gap["key"]:
            finish_window()
            gap=None
        if key and not gap:
            gap={"at":t,"last":t,"line":line,"key":key,"issued":None,"impact":None,"damage":0.,
                 "cancel":None,"first":None,"distance":o.get("distance"),"start_action":h}
        if gap:
            gap["last"]=t
            if k in ATTACK and gap["issued"] is None:
                gap["issued"]=t-gap["at"]
                gap["first"]=k
            if gap["cancel"] is None and (r.get("intent") or {}).get("close_route")=="pierce_roll" and k=="dodge":
                gap["cancel"]=t-gap["at"]
        for e in o.get("hit_parts") or ():
            if not e.get("direct_hunter") or e.get("uid")!=actor[3] or e.get("at") is None or e.get("index") is None:
                continue
            proof=(actor,e["at"],e["index"])
            if proof in hits:continue
            hits.add(proof)
            counts["damage"]+=e.get("damage",0)
            if gap and gap["at"]<=e["at"]<=t+.025:
                gap["damage"]+=e.get("damage",0)
                if gap["impact"] is None:gap["impact"]=max(0,e["at"]-gap["at"])
    finish_window()
    return dict(counts=counts,offsets=list(issued.values()),windows=windows,episodes=interactions,
                last=latest,rate=median(rates) if rates else None)

def fmt(x):
    return "—" if x is None else f"{x:.2f}"


def report(paths):
    independent(paths)
    parts=["# 交互后再进攻与硬直利用","",
           "只使用单怪活动中前台且目标一致的战斗观测。切后台、切换实例、相邻样本超过 420 毫秒都切断统计。"
           "未发新指令可能是在维持蓄力或防御，不能直接当作浪费时间。",""]
    for path in paths:
        r=summarize(stream(path))
        last=r["last"]
        counts,wins,receipts=r["counts"],r["windows"],r["offsets"]
        t=counts["time"]
        if t<=0:raise ValueError(f"No comparable combat in {path.name}")
        parts.extend([f"## {path.stem[-6:]}　{(last.get('quest') or {}).get('title','')}","",
            f"可比交战 {t:.1f} 秒，进攻请求 {counts['attack']} 次，每分钟 {60*counts['attack']/t:.1f} 次。"
            f"主猎人直接回调 {counts['damage']:.1f}，每分钟 {60*counts['damage']/t:.1f}。"
            "排除爆桶、环境、随从与未回读的最后一击。进攻请求含攻击、蓄力起手、上捞、肩撞、集中贯穿斩、横扫和偷袭。","",
            f"上捞派发 {len(receipts)} 次，进入起手 {sum(s['started'] for s in receipts)} 次，有相杀证据 "
            f"{sum(s['confirmed'] for s in receipts)} 次，回读到追击 {sum(s['follow'] for s in receipts)} 次。"
            "同一请求可能进入普通上捞，起手成功不代表相杀成功。",""])
        if r["rate"]:
            parts+= [f"收刀时钟中位 {r['rate']:.0f} 动作帧/秒。记录到 {counts['resume']} 次在移动或交互等待结束前恢复进攻。",""]
        parts+=["### 交互后的首个近身机会","",
            "以游戏回读到的动作分段。只统计 3 秒内部位已可达、有移动或指定派生条件、且无贴身判定或明确落雷风险的样本。"
            "从首个候选时刻到下一次进攻输入计时，新交互或采样中断即停止。候选仍可能被后续招式打断。"
            "中位数只计成功衔接，未观察到后续的次数单列。","",
            "| 交互 | 观察到机会 | 0.4 秒内发攻 | 未观察到后续 | 已衔接延迟中位（秒） |",
            "|---|---:|---:|---:|---:|"]
        for key,label in NAMES.items():
            selected=[e for e in r["episodes"] if e["kind"]==key and e["ready"] is not None]
            spans=[e["issued"]-e["ready"] for e in selected if e["issued"] is not None]
            parts.append(f"| {label} | {len(selected)} | {sum(s<=.4 for s in spans)} | "
                         f"{len(selected)-len(spans)} | {fmt(median(spans) if spans else None)} |")
        parts+=["","### 逐段硬直","",
            "按怪物动作切段，以实际硬直的首条观测为零点，持续至少 0.45 秒。"
            "直接伤害按目标、编号和回调时刻去重，可能来自之前已经启动的攻击。破坏伤口、硬直、倒地可能相连，表中分开记录。"
            "追位列只标记从集中贯穿斩退出时为继续进攻而发的翻滚。","",
            "| 行 | 动作 | 时长 | 起始距离 | 追位秒 | 新进攻秒 | 首中秒 | 直接伤害 |",
            "|---:|---|---:|---:|---:|---:|---:|---:|"]
        for g in wins:
            parts.append(f"| {g['line']} | {g['key']} | {g['last']-g['at']:.2f} | {fmt(g['distance'])} | "
                         f"{fmt(g['cancel'])} | {fmt(g['issued'])} | {fmt(g['impact'])} | {g['damage']:.1f} |")
        parts.append("")
    return "\n".join(parts)+"\n"


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("traces",nargs="+",type=Path)
    ap.add_argument("--out",type=Path)
    opts=ap.parse_args()
    text=report(opts.traces)
    if opts.out:opts.out.write_text(text,encoding="utf8")
    else:print(text,end="")
