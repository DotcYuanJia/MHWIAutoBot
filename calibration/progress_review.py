"""Review intervals between observed direct hunter hits, independent of controller stage."""
from collections import Counter
from pathlib import Path
import argparse

if __package__:
    from .duel_windows import same_hunt, stream
    from .decision_review import stage
else:
    from duel_windows import same_hunt, stream
    from decision_review import stage

UNKNOWN="证据缺口"


def active(row, uid):
    o=row.get("obs") or {}
    return (same_hunt(row) and o.get("target_unique_index")==uid and o.get("hit_tracking")
            and (o.get("health") or 0)>0 and o.get("hunter_action_name")
            and o.get("target_object_address") is not None and not o.get("hit_hook_error"))


def receipts(row, uid, seen):
    o=row["obs"]
    t=row.get("observed_at")
    if t is None:
        return
    for e in o.get("hit_parts") or ():
        k=e.get("index"),e.get("at")
        if (e.get("uid")!=uid or not k[0] or k[1] is None or k in seen
                or not 0<=t-k[1]<=.55 or (e.get("damage") or 0)<=0):
            continue
        seen.add(k)
        yield e


def phase(row):
    o=row["obs"]
    if "cFeintDie" in (o.get("hunter_action_name") or ""):
        return "受击/恢复"
    if "cBattleRide" in (o.get("hunter_action_name") or ""):
        return "骑乘怪物"
    if o.get("wakeup") or "Sleep" in (o.get("action_name") or ""):
        return "睡眠流程"
    if o.get("mounted") or "cPorter" in (o.get("hunter_action_name") or ""):
        return "骑乘与上下鸟"
    return stage(row)


def review(rows):
    """Never infer a miss from a missing observation. Keep that time inside the interval."""
    owner=uid=prev=None
    seen=set()
    totals=Counter()
    windows=[]
    current=None
    for row in rows:
        o=row.get("obs") or {}
        t=row.get("elapsed")
        if t is None:continue
        key=row.get("session"),row.get("boot")
        if owner is None:
            if not (same_hunt(row) and o.get("mounted") is False and (o.get("distance") or 99)<=16
                    and active(row,o.get("target_unique_index"))):continue
            owner,uid=key,o["target_unique_index"]
        elif owner!=key or row.get("outcome") or o.get("ending") or o.get("result"):
            break
        good=active(row,uid)
        events=list(receipts(row,uid,seen)) if good else []
        direct=False
        for hit in events:
            if hit.get("direct_hunter") is True and hit.get("attack_type")=="app.cAttackParamPl":
                totals["direct"]+=hit["damage"]
                totals["count"]+=1
                direct=True
            elif hit.get("attack_type")=="app.cAttackParamGimmick":
                totals["gimmick"]+=hit["damage"]
            else:
                totals["unclassified"]+=hit["damage"]
        if current is None:
            current=dict(start=t,line=row["line"],mix=Counter(),ready=0,blocked=0)
        if prev is not None:
            dt=t-prev["elapsed"]
            if dt<0:break
            b=prev.get("obs") or {}
            limit=1.65 if b.get("mounted") or (b.get("distance") or 0)>42 else .43
            known=(dt<=limit and good and active(prev,uid)
                   and o.get("target_object_address")==b.get("target_object_address")
                   and isinstance(o.get("hit_count"),int) and isinstance(b.get("hit_count"),int)
                   and o["hit_count"]-b["hit_count"]==len(events))
            category=phase(prev) if known else UNKNOWN
            current["mix"][category]+=dt
            if known and not b.get("mounted") and not b.get("prone") and not b.get("damage_action"):
                if (b.get("aim_decision") or {}).get("ready") and b.get("move_action_enabled"):
                    current["ready"]+=dt
                if (b.get("exchange") or {}).get("block")=="follow_up":
                    current["blocked"]+=dt
            totals["elapsed"]+=dt
            if not known:totals["unknown"]+=dt
        if direct:
            if t>current["start"]:
                current.update(end=t,until=row["line"],length=t-current["start"])
                windows.append(current)
            current=dict(start=t,line=row["line"],mix=Counter(),ready=0,blocked=0)
        prev=row
    # Do not rank a cut-off end of file or the return-to-camp period.
    return totals,sorted(windows,key=lambda x:-x["length"])


def report(paths):
    lines=["# 主猎人直接命中间隔","",
           "从首次下鸟并进入 16 米内开始，以同一目标的主猎人直接攻击回调为进展。回调按序号与时间去重，"
           "机关伤害单列。随从、状态伤害、环境和怪物回血不能从剩余血量倒算为猎人伤害。","",
           "每段截止到下一次可确认的直接命中，时间取控制器首次记录该回调的时间。切换战斗阶段、移动、发出指令和短时丢失目标不重开计时。"
           "切后台、归零、缺少姿态或命中回读、目标身份不连续、近身间隔超过 0.43 秒或远距离间隔超过 1.65 秒均列为证据缺口。"
           "未等到下一击的尾段不参加排行。各阶段包含硬直和有效准备，不能直接视作可节省的时间。","",
           "可达指部位选点已就绪且允许移动，不代表蓄力、角度、取消与体力条件也成立。预留仅计实际进入"
           "后招保留分支的时长。两列均按前一拍计算，可能与主要时间去向重叠。",""]
    for path in paths:
        c,windows=review(stream(path))
        if not windows:
            lines.extend([f"## {path.stem}","","有效直接命中不足，无法比较间隔。",""])
            continue
        lines.extend([f"## {path.stem[-6:]}","",
                      f"回读直接命中 {c['count']} 次，合计 {c['direct']:.1f}。机关伤害 {c['gimmick']:.1f}。"
                      f"未分类回调伤害 {c['unclassified']:.1f}。观察窗口 {c['elapsed']:.1f} 秒，证据缺口 {c['unknown']:.1f} 秒。","",
                      "| 范围 | 原始日志行 | 秒 | 可达秒数 | 预留秒数 | 主要时间去向 |","|---|---|---:|---:|---:|---|"])
        close=[q for q in windows if not any(q["mix"][k]>0 for k in ("骑乘与上下鸟","骑乘怪物","睡眠流程",UNKNOWN))]
        for group,tag in ((windows,"整场"),(close,"连续地面交战")):
            for q in group[:3]:
                details="、".join(f"{k} {v:.1f} 秒" for k,v in q["mix"].most_common(3))
                lines.append(f"| {tag} | {q['line']}–{q['until']} | {q['length']:.1f} | "
                             f"{q['ready']:.2f} | {q['blocked']:.2f} | {details} |")
        lines.append("")
    return "\n".join(lines)


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("logs",nargs="+",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    result=report(args.logs)
    if args.out:args.out.write_text(result,encoding="utf8")
    else:print(result)
