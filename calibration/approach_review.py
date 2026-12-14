"""Check gamepad movement orders against actual clips and first hunter hits."""
from pathlib import Path
import argparse

if __package__:
    from .air_rail_review import stamp, identity, sent, action, hunter, fmt
    from .duel_windows import same_hunt, stream
else:
    from air_rail_review import stamp, identity, sent, action, hunter, fmt
    from duel_windows import same_hunt, stream


def check(rows):
    pending=None
    for r in rows:
        o=r.get("obs") or {}
        t=r.get("observed_at")
        good=same_hunt(r) and not o.get("mounted") and t is not None
        command=sent(r)
        model=o.get("approach_cost") or {}
        selected=model.get("chosen") and command.get("action")=="dodge"
        if pending:
            age=t-pending["time"] if t is not None else 99
            if (not good or identity(r)!=pending["who"] or not 0<t-pending["last"]<=.43
                    or age>4.8 or selected):
                pending["end"]="观测结束" if age<=4.8 else "超时"
                yield pending
                pending=None
        if not good:continue
        adopt=not pending and model.get("adopted") and command.get("close_route")=="roll_stow"
        if selected or adopt:
            route=command.get("close_route")
            if route not in ("roll","roll_stow","roll_leap"):continue
            goal=(model.get(route) or {}).get("eta") if selected else model.get("roll_exit")
            pending=dict(who=identity(r),line=r["line"],clock=r.get("elapsed"),time=t,last=t,route=route,
                         ground=model.get("ground"),goal="起飞" if o.get("air_rail") else "地面",
                         start="主动" if selected else "续接",target=action(r),d=model.get("distance"),
                         eta=goal,run=(model.get("run") or {}).get("eta"),clips=[],hit=None,amount=None,
                         stow=None,roll=None,first=o.get("hit_count",0),end=None)
        if pending:
            pending["last"]=t
            age=t-pending["time"]
            h=hunter(r)
            if h in ("cDodge","cDodgeFront") and o.get("hunter_motion_bank_id")==20 and o.get("hunter_motion_id")==60:
                if pending["roll"] is None:pending["roll"]=age
            if h=="cWpDodgeOff" and o.get("hunter_motion_id")==4 and pending["stow"] is None:
                pending["stow"]=age
            if not pending["clips"] or h!=pending["clips"][-1]:
                pending["clips"].append(h)
            for e in o.get("hit_parts") or []:
                if (e.get("direct_hunter") and e.get("uid")==o.get("target_unique_index")
                        and e.get("at",-1)>pending["time"] and e.get("index",0)>pending["first"]
                        and e.get("damage",0)>0 and pending["roll"] is not None):
                    pending.update(hit=e["at"]-pending["time"],amount=e["damage"],part=e.get("joint_a"),
                                   end=e["action"].split(".")[-1])
                    break
            if not pending["end"] and (o.get("damage_action") or o.get("prone")):pending["end"]="受击中断"
            if not pending["end"] and age>.25 and command.get("action") in ("guard","dodge"):
                pending["end"]="防御接管"
            if not pending["end"] and age>.44 and pending["roll"] is None:pending["end"]="未进入前滚"
            if pending["end"]:
                yield pending
                pending=None
    if pending:
        pending["end"]="记录截断"
        yield pending


def report(path):
    labels={"roll":"前滚","roll_stow":"滚中收刀","roll_leap":"前滚接肩撞"}
    def sec(s):return "—" if s is None else f"{s:.2f}"
    lines=["# 接敌路线实测","","从发出指令算起，核对同一目标、连续前台观测中首次由猎人造成的直接伤害。"
           "续接是从正在进行的翻滚开始计时。另一条路线的耗时是模型估计。遇到改招、受击或记录截断，不据此推算节省值。","",
           "| 行 | 路线 | 水平距离（米） | 预估接触（秒） | 进入滚中收刀（秒） | 首次命中（秒） | 动作或状态 | 伤害 |",
           "|---:|---|---:|---:|---:|---:|---|---:|"]
    for x in check(stream(path)):
        lines.append(f"| {x['line']} | {x['goal']} · {x['start']} · {labels[x['route']]} | {fmt(x['d'])} | {sec(x['eta'])} | "
                     f"{sec(x['stow'])} | {sec(x['hit'])} | {x['end']} | {fmt(x['amount'])} |")
    return "\n".join(lines)+"\n"


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("log",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    text=report(args.log)
    if args.out:args.out.write_text(text,encoding="utf8")
    else:print(text)
