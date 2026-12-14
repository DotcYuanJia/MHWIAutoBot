"""Observe attack cycles and the 10-minute budget for a single 600100 trace."""
from collections import Counter, defaultdict
from pathlib import Path
import argparse
import json
import statistics

def stream(path):
    with path.open("rb") as f:
        for n,raw in enumerate(f,1):
            if not raw.endswith(b"\n"):
                break
            r=json.loads(raw)
            r["line"]=n
            yield r

def name(value):
    return (value or "").split(".")[-1]

def same_hunt(r):
    o=r.get("obs") or {}
    return (r.get("foreground") and o.get("playing") and not o.get("loading") and
            o.get("quest_id")==450 and o.get("target_id")==23 and o.get("target_legendary")==2 and
            o.get("target_found") and o.get("target_unique_index") is not None)

def state(r):
    o=r["obs"]
    h=name(o.get("hunter_action_name"))
    m=name(o.get("action_name"))
    if h.startswith("cBattleRide"):return "骑乘怪物与落地"
    if r.get("phase")=="travel" or o.get("mounted") or h.startswith(("cPorter","cFastTravel")):
        return "骑乘、赶路与上下鸟"
    if o.get("wakeup") or "Sleep" in m:return "睡眠准备与开眠"
    if h.startswith("cGuard") or h=="cWpSpOn":return "举剑和格挡反应"
    if o.get("damage_action") or o.get("prone") or h.startswith(("cDamage","cSmash","cDown","cLandSmash","cFeintDie")):
        return "受击与起身"
    if "Dodge" in h and h not in ("cDodgeToDash","cDodgeToRun"):return "翻滚与飞扑"
    if h.startswith(("cWpOff","cWpMoveOff")):return "收刀"
    if h.startswith("cUseItem"):return "使用道具"
    if h.startswith(("cParry","cClose","cTackle")):return "上捞、追击和肩撞"
    if h.startswith("cPenetrateSlash"):return "集中贯穿斩"
    if ("Slash" in h or "Charge" in h or h in ("cStrike","cWpMoveOn","cStealthAttack")):
        return "普通攻击与蓄力"
    if (o.get("distance") or 999)>10:return "十米外步行追位"
    return "十米内调整与过渡"

def measure(rows):
    last=previous=previous_key=None
    start=first=marked=hp=initial=hp600=None
    departure=None
    blurred=False
    counts=Counter()
    spans=Counter()
    hits={}
    active=set()
    for r in rows:
        last=r
        o=r.get("obs") or {}
        if start is None and r.get("phase")=="departing" and r.get("foreground"):
            departure=(r.get("session"),r.get("boot"))
        if start is not None and r.get("foreground") is False and o.get("playing"):
            blurred=True
        if not same_hunt(r):
            previous=None
            continue
        t=r["elapsed"]
        s_id=(r.get("session"),r.get("boot"),o["target_unique_index"])
        active.add(s_id)
        if start is None:
            start=t
            initial=o.get("target_hp")
            hp=o.get("target_max_hp") or o.get("target_hp")
        if first is None and o.get("hit_count",0)>0:first=t
        if t-start>=600 and hp600 is None and t-start<=601.65 and o.get("target_hp") is not None:
            hp600=o["target_hp"]
        if previous and s_id==previous_key:
            dt=t-previous["elapsed"]
            po=previous["obs"]
            if 0<dt<=(1.65 if previous.get("phase")=="travel" else .46):
                spans[state(previous)]+=dt
            if o.get("health")==0 and (po.get("health") or 0)>0:counts["zero"]+=1
        if o.get("health") is not None and (o.get("health") or 0)>0 and o.get("hit_count") is not None:
            if marked is None or o["hit_count"]>=marked["hit_count"]:marked=o
        previous,previous_key=r,s_id
        if r.get("dispatch")=="sent" and (r.get("intent") or {}).get("action"):
            a=r["intent"]
            counts[a["action"]]+=1
            if a.get("face_step"):counts["face"]+=1
        for h in o.get("hit_parts") or ():
            if h.get("uid")==o["target_unique_index"] and h.get("at") is not None and h.get("index"):
                hits[s_id+(h["index"],h["at"])]=h
    if not last or start is None:raise ValueError("No target timeline")
    result=last.get("result_info") or {}
    duration=(result.get("clear_time_ms") or 0)/1000
    full=(bool(hp) and initial is not None and abs(initial-hp)<.5 and not blurred and len(active)==1
        and departure is not None and all(departure) and departure==next(iter(active))[:2]
        and departure==(last.get("session"),last.get("boot")))
    cleared=(full and last.get("outcome")=="success" and last.get("phase")=="complete"
        and result.get("mission_id")==450 and result.get("members")==1 and result.get("weapon_type")==0
        and result.get("end_type")==2 and (last.get("quest") or {}).get("asset_id")=="600100" and duration>0)
    return dict(first=first-start if first is not None else None,counts=counts,spans=spans,
                result=result,duration=duration,cleared=cleared,full=full,trace=last.get("session"),
                hp=hp,hp600=hp600,hits=list(hits.values()),last=marked or {},
                loot=last.get("loot") or {})

def text_report(path,result):
    m=result
    sec=m["duration"]
    clock=f"游戏计时为 {int(sec//60)} 分 {sec%60:05.2f} 秒。" if sec else "本段没有游戏结算记录。"
    lines=[f"# {path.stem} · 单人狩猎时间分配","",
           clock+("已验证通关和结算。" if m['cleared'] else "不作为独立完整通关成绩。")]
    if m["first"] is not None and m["full"]:
        lines.append(f"从首次观测到目标至首次猎人命中回调约 {m['first']:.1f} 秒。")
    if not m["cleared"] and m["last"].get("target_hp") is not None:
        lines.append(f"最后读到目标体力 {m['last']['target_hp']:.1f}，记录到 {m['counts']['zero']} 次猎人体力归零。")
    if m["full"] and m["hp600"] is not None:
        fraction=m['hp600']/m['hp']
        lines.append(f"从首次观测到目标起约 10 分钟，目标剩余体力 {m['hp600']:.1f}（{fraction:.1%}）。"
                     "这是日志时间上的近似位置，最终成绩以游戏结算为准。")
    if m["cleared"] and m["hp"]:
        health=m["hp"]
        lines.append(f"按目标总血量计算，此次平均每分钟扣除 {health*60/sec:.0f} 点。"
                     f"要在 10 分钟内讨伐，含赶路和换区，平均至少需要 {health/10:.0f} 点。")
        claims=m["loot"].get("claims") or {}
        received=all((claims.get(k) or {}).get("verified") and claims[k].get("sent_to_box") and
                     claims[k].get("remaining")==0 for k in ("REWARD","JUDGE"))
        lines.append(f"记录到 {m['counts']['zero']} 次血量归零和 {m['loot'].get('carve_animations',0)} 次剥取动作。"
                     +(f"任务奖励 {claims['REWARD'].get('initial','未知')} 栏、鉴定奖励 {claims['JUDGE'].get('initial','未知')} 栏均已确认入箱。"
                       if received else "入箱记录不完整。"))
    lines.extend(["","## 时间分配","","| 当前动作 | 秒 | 占可比时间 |","|---|---:|---:|"])
    total=sum(m["spans"].values())
    for key,val in m["spans"].most_common():
        lines.append(f"| {key} | {val:.1f} | {val/total:.1%} |")
    lines+=["",f"前台同一目标可比时间为 {total:.1f} 秒。按每个间隔起点的猎人动作归类，各行不重复。"
            "交战中跳过大于 0.46 秒的间隔，赶路时跳过大于 1.65 秒的间隔。"
            "过渡时段包含动作硬直和走位，不能全部视为可节省的时间。"]

    grouped=defaultdict(list)
    for hit in m["hits"]:
        if not hit.get("direct_hunter") or hit.get("attack_type")!="app.cAttackParamPl":
            continue
        a=name(hit.get("action"))
        if a.startswith("cPenetrateSlash"):a="集中贯穿斩及追加"
        grouped[a].append(hit)
    if grouped:
        lines+=["","## 直接攻击回读","",
                "| 猎人动作 | 回调数 | 头部 / 可核对 | 总伤害 | 单次中位数 | 最大 |",
                "|---|---:|---:|---:|---:|---:|"]
        for a,allhits in sorted(grouped.items(),key=lambda item:-sum(h["damage"] for h in item[1])):
            dmg=[h["damage"] for h in allhits]
            parts=[h for h in allhits if h.get("part_category")==0 and h.get("part_index") is not None]
            head=sum(h.get("head_part") is True for h in parts)
            lines.append(f"| {a} | {len(dmg)} | {head}/{len(parts)} | {sum(dmg):.1f} | {statistics.median(dmg):.1f} | {max(dmg):.1f} |")
        lines+=["","回调按会话、目标、序号和时间去重。同一连段可能出现多次回调。"
                 "仅统计主猎人直接攻击，排除桶、随从、环境伤害以及没有回读到的最后一刀。"]
    return "\n".join(lines)+"\n"

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    report=text_report(args.log,measure(stream(args.log)))
    if args.out:args.out.write_text(report,encoding="utf-8")
    else:print(report)
