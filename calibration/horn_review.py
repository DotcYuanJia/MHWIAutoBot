"""A visible horn window is an independent sample, even if no RB input was sent.

Read a completed trace or a live append-only trace. Call this once per
controller session. Never join timing across a gap, target or boot change.
"""
import argparse
from collections import Counter
from pathlib import Path

if __package__:
    from .duel_windows import name, same_hunt, stream
else:
    from duel_windows import name, same_hunt, stream

FAMILY = {"cToRailgunAttack":"地面", "cToRailgunFly":"空中", "cToRailgunBackStepAttack":"后跳"}
PIERCE = "cPenetrateSlash"


def head_receipt(e):
    # EM0156 has a single temporary weak point (index 0, Head).
    # PARTS and WEAK_POINT are distinct index spaces. The first direct
    # contact in 8fa389 L1898 was WEAK_POINT 0 on L_Fang1.
    if e.get("head_part"):
        return True
    if e.get("part_index") != 0 or e.get("collider_part") not in (0, None):
        return False
    if e.get("part_category") == 0:
        return True
    return e.get("part_category") == 1 and e.get("collider_part") == 0


def measure(rows):
    windows, seen = [], set()
    actor = current = pending = previous_time = None
    last_move = ""
    for line_no, row in enumerate(rows, 1):
        obs = row.get("obs") or {}
        t = row.get("observed_at")
        if t is None or row.get("phase") != "hunt" or not same_hunt(row):
            current = pending = actor = previous_time = None
            continue
        uid = obs["target_unique_index"]
        key = row.get("session"), row.get("boot"), uid, obs.get("target_object_address")
        if key != actor or previous_time is None or not 0 < t - previous_time <= .55:
            current = pending = None
            last_move = ""
        actor, previous_time = key, t
        line = row.get("line", line_no)
        h = name(obs.get("hunter_action_name"))
        m = name(obs.get("action_name"))
        pick = obs.get("aim_decision") or {}
        choice = pick.get("selected") or obs.get("aim_kind")
        live = next((p for p in obs.get("aim_candidates") or ()
                     if p.get("kind")=="active_head" and 0<=p.get("age", 0)<=.20
                     and p.get("distance") is not None), None)
        if obs.get("aim_candidate_uid") != uid:
            live = None
        if current and t-current["last"]>.36:
            current = None
        if live:
            if current is None:
                current = dict(begin=line, end=line, move=m, start=t, last=t, elapsed=row.get("elapsed"),
                               first=live["distance"], nearest=live["distance"], high=live.get("height"),
                               actions=Counter(), targets=Counter(), orders=[], hits=[], changes=[],
                               weak=False, critical=False, head=False, sleep=False)
                windows.append(current)
            current["end"], current["last"] = line, t
            current["nearest"] = min(current["nearest"],live["distance"])
            current["targets"][choice]+=1
            current["actions"][(obs.get("horn_window") or {}).get("choice")]+=1
            if m != current["move"] and last_move!=m:
                current["changes"].append(m)
                if "Sleep" in m:
                    current["sleep"] = True
        if current and "Sleep" in m and t-current["last"]<=.22:
            current["sleep"] = True
        intent = row.get("intent") or {}
        if row.get("dispatch")=="sent" and intent.get("action")=="focus_strike" and not intent.get("wound_finish"):
            pending = None
            if live and (intent.get("horn_route") or choice=="active_head"):
                pending = dict(line=line, time=t, started=None, hit=None, weak=False, head=False)
                current["orders"].append(pending)
                pending["window"]=len(windows)-1
        if pending:
            if h.startswith(PIERCE):
                pending["started"]=pending["started"] or t
            elif pending["started"] or t-pending["time"]>1.25:
                pending=None
        for e in obs.get("hit_parts") or ():
            if e.get("uid")!=uid or not e.get("direct_hunter") or e.get("at") is None or e.get("index") is None:
                continue
            ident=actor,e["index"],e["at"]
            if ident in seen:
                continue
            seen.add(ident)
            action = name(e.get("action"))
            if current and current["start"]-.04<=e["at"]<=current["last"]+.04:
                current["hits"].append((line,action,e.get("part_index"),e.get("joint_a")))
            if pending and pending["started"] and e["at"]>=pending["time"] and action.startswith(PIERCE):
                pending["hit"]=pending["hit"] or e["at"]
                if head_receipt(e):
                    pending["head"]=windows[pending["window"]]["head"]=True
        if pending and pending["started"]:
            w=windows[pending["window"]]
            if "HitWeak" in h or "FinishWeak" in h:
                pending["weak"]=True
            if pending["weak"] and pending["head"]:
                w["weak"]=True
                if m=="cDamageCriticalHit" and last_move!=m and obs.get("weak_damage_action"):
                    w["critical"]=True
        last_move=m
    return windows

def result(w):
    if w["critical"]:
        return "弱点硬直"
    if w["weak"]:
        return "弱点动作"
    if w["head"]:
        return "命中头部"
    if w["orders"]:
        return "已输入，未确认命中头部"
    if w["sleep"]:
        return "睡眠打断"
    return "未发出"


def report(paths):
    lines=["# 煌雷龙 · 临时头部弱点", "",
           "只统计前台交战时，同一目标可见的 active_head。相邻可见样本间隔超过 0.36 秒即分段。表内用时从控制器启动算起。持续时间是首末可见样本的间隔，成功打断会提前结束窗口。", "",
           "出手延迟从首次看见弱点算到发出集中贯穿斩。命中延迟从发出指令算到首次贯穿伤害。硬直需要同一连段的头部直接命中、猎人弱点动作和怪物新进入 cDamageCriticalHit。普通伤口单独处决不计入。"]
    for path in paths:
        path=Path(path)
        ws=measure(stream(path))
        lines += ["",f"## {path.stem}","",
            f'观察到 {len(ws)} 段，其中 {sum(bool(w["orders"]) for w in ws)} 段发出集中贯穿斩，'
            f'{sum(w["head"] for w in ws)} 段确认命中头部，{sum(w["critical"] for w in ws)} 段确认弱点硬直。', "",
            "| 原始行 | 时间（秒） | 雷炮 | 持续（秒） | 首见 / 最近（米） | 选翼采样 | 出手延迟（秒） | 命中延迟（秒） | 结果 |",
            "| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | --- |"]
        for w in ws:
            first=next((v for v in w["orders"] if v["hit"] is not None),None)
            if not first and w["orders"]:
                first=w["orders"][0]
            order=f'{first["time"]-w["start"]:.2f}' if first else "—"
            hit=f'{first["hit"]-first["time"]:.2f}' if first and first["hit"] is not None else "—"
            clock=f'{w["elapsed"]:.2f}' if w["elapsed"] is not None else "—"
            wing=w["targets"]["left_wing"]+w["targets"]["right_wing"]
            lines.append(f'| {w["begin"]}–{w["end"]} | {clock} | {FAMILY.get(w["move"],w["move"])} | '
                         f'{w["last"]-w["start"]:.2f} | {w["first"]:.2f} / {w["nearest"]:.2f} | '
                         f'{wing} | {order} | {hit} | {result(w)} |')
    lines+=["","选翼采样列统计选点器指向左翼或右翼的次数。实际伤害部位由直接命中记录确认。"]
    return "\n".join(lines)+"\n"


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    text=report(args.logs)
    if args.out:
        args.out.write_text(text,encoding="utf-8")
    else:
        print(text,end="")
