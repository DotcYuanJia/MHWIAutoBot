"""Audit transitions into a sheathe, buffered rolls, and health losses."""
import argparse
from collections import Counter
import json
from pathlib import Path
from statistics import median
if not __package__:
    import sys
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from autobot.quests import rey_mission

SHEATH={"cWpMoveOff":"移动收刀","cWpDodgeOff":"翻滚收刀","cWpOff":"原地收刀"}
START={"cWpMoveOff":51,"cWpDodgeOff":40}
ROLL={"cDodge","cDodgeFront","cDodgeBack","cDodgeLeft","cDodgeRight","cEscapeDodge",
      "cAimDodgeFront","cAimDodgeBack","cAimDodgeLeft","cAimDodgeRight"}


def samples(path):
    with path.open(encoding="utf-8-sig") as stream:
        for line,raw in enumerate(stream,1):
            if not raw.strip():continue
            try:r=json.loads(raw)
            except json.JSONDecodeError:
                if not raw.endswith("\n"):break
                raise
            r["line"]=line
            yield r


def short(value):
    return (value or "").rsplit(".",1)[-1]


def valid(r):
    o=r.get("obs") or {}
    return (r.get("foreground") is True and o.get("target_found") is True
            and o.get("playing") is True and rey_mission(o,r.get("quest"))
            and not o.get("loading") and o.get("target_unique_index",-1)>=0
            and o.get("health") is not None)


def continuous(r,q):
    if not r or not valid(r) or r["obs"]["health"]<=0:return False
    if (r.get("boot"),r.get("session"))!=(q.get("boot"),q.get("session")):return False
    if not 0<q["elapsed"]-r["elapsed"]<=.65+1e-9:return False
    x,y=r["obs"],q.get("obs") or {}
    if valid(q):return x["target_unique_index"]==y["target_unique_index"] and x["quest_id"]==y["quest_id"]
    return (q.get("foreground") is True and not y.get("loading") and y.get("health")==0
            and y.get("quest_id") in (None,-1,x["quest_id"])
            and rey_mission(x,q.get("quest"))
            and y.get("target_unique_index") in (None,-1,x["target_unique_index"])
            and (y.get("failed") is True or short(y.get("hunter_action_name")).startswith("cDie")))


def review(rows):
    starts=Counter()
    drops=[]
    probes=[]
    shift_rolls=[]
    previous=last_sent=queue=None
    for r in rows:
        o=r.get("obs") or {}
        a=short(o.get("hunter_action_name"))
        t=r["elapsed"]
        it=r.get("intent") or {}
        if not continuous(previous,r):
            queue=last_sent=None
        else:
            p=previous["obs"]
            h=short(p.get("hunter_action_name"))
            if h!=a and a in SHEATH:
                starts[a]+=1
                if a=="cWpDodgeOff" and last_sent and t-last_sent["elapsed"]<=.65:
                    u=last_sent["intent"]
                    if short(last_sent["obs"].get("hunter_action_name")) in ROLL and (
                            u.get("sprint") or u.get("action") in ("sprint","sheathe")):
                        shift_rolls.append(last_sent["elapsed"])
            if queue:
                dt=t-queue["at"]
                if dt>.65:queue=None
                elif a in ROLL:
                    queue.update(state="observed",delay=dt)
                    queue=None
                elif o.get("damage_action") or o["health"]==0 or a.startswith("cDamage"):
                    queue.update(state="interrupted")
                    queue=None
                elif it.get("action") in ("dodge","guard","tackle") and r.get("dispatch")=="sent":
                    queue.update(state="replaced")
                    queue=None
            loss=p["health"]-o["health"]
            if loss>=10 or (o["health"]==0 and loss>0):
                drops.append(dict(at=t,line=r.get("line"),prior=h,loss=loss,
                    clip=p.get("hunter_motion_id"),frame=p.get("hunter_action_frame"),
                    enemy=short(p.get("action_name")),dead=o["health"]==0))
        if valid(r) and r.get("dispatch")=="sent" and it:
            last_sent=r
            if a in SHEATH and it.get("action")=="dodge":
                f=o.get("hunter_action_frame")
                queue=dict(at=t,source=a,frame=f,state="unknown",early=a in START and f is not None and f<START[a])
                probes.append(queue)
        previous=r
    return dict(starts=starts,probes=probes,drops=drops,shift_rolls=shift_rolls)


def summarize(paths):
    report=["# 历战王煌雷龙 · 收刀与回避","","按 0.65 秒以内的相邻、同一目标、同一会话前台记录统计，"
            "结算丢失目标时仅接纳紧邻的明确死亡。掉血前一条是收刀动作，仅表示时间相邻。"
            "指令只计已派发的翻滚，回读在首次受击、下一次防御指令、采样中断或 0.65 秒时截止。"
            "预输入可能在几百毫秒后才生效。动作出现不证明成功躲过。","",""
            "| 日志 | ≥10 HP 下降 | 前一拍移动收刀 | 前一拍滚中收刀 | 另计不足 10 HP 的致命下降 | 移动 / 滚中收刀段 | 滚中冲刺后确认收刀 |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    detail=[]
    probes=[]
    for path in paths:
        data=review(samples(path))
        probes+=data["probes"]
        events=data["drops"]
        major=[e for e in events if e["loss"]>=10]
        cls=Counter(e["prior"] for e in major)
        starts=data["starts"]
        label=path.stem.rsplit("-",1)[-1]
        report.append(f"| {label} | {len(major)} | {cls['cWpMoveOff']} | {cls['cWpDodgeOff']} | "
                      f"{len(events)-len(major)} | {starts['cWpMoveOff']} / {starts['cWpDodgeOff']} | {len(data['shift_rolls'])} |")
        for e in events:
            if e["prior"] not in SHEATH:continue
            frame=e["frame"]
            f=f"{frame:.1f}" if frame is not None else "?"
            detail.append(f"| {label} L{e['line']} | {e['at']:.2f} | {e['enemy']} | "
                          f"{SHEATH[e['prior']]} {e['clip']} f{f} | {e['loss']:.1f}{' 力尽' if e['dead'] else ''} |")
    report+=["","| 收刀时请求翻滚 | 派发 | 确认动作 | 先受击 | 被下一条防御替代 | 未确认 | 已确认样本延迟中位数 |",
             "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for source,f in START.items():
        for early in (True,False):
            group=[q for q in probes if q["source"]==source and q["early"]==early and q["frame"] is not None]
            c=Counter(q["state"] for q in group)
            delays=[q["delay"] for q in group if "delay" in q]
            delay=f"{median(delays):.2f}s" if delays else "—"
            report.append(f"| {SHEATH[source]} {'<' if early else '≥'} f{f} | {len(group)} | {c['observed']} | "
                          f"{c['interrupted']} | {c['replaced']} | {c['unknown']} | {delay} |")
    return "\n".join(report+["","| 日志及行号 | 控制器秒 | 前一拍怪物动作 | 前一拍猎人动作 | 掉血 |",
                            "| --- | ---: | --- | --- | ---: |",*detail])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",type=Path,nargs="+")
    print(summarize(parser.parse_args().logs))
