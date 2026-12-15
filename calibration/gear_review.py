"""Offline sheathing timing and delayed-area regression. Never attaches a game."""
from collections import Counter,defaultdict
from math import hypot
from pathlib import Path
from statistics import median
import argparse

from .duel_windows import name, same_hunt, stream
from .series import independent

CLIPS={"cWpMoveOff":3,"cWpDodgeOff":4}
FINISH={"cDash","cTiredDash","cRun","cMove","cRunStop","cIdle","cWalk","cWalkStop"}
DIRECTION=("前","右前","右","右后","后","左后","左","左前")
IGNORED={"might_seed","well_done_steak","mega_demondrug","demon_powder","demondrug"}


def measure(rows):
    """Only adjacent live samples with unchanged owner and increasing clock."""
    rates=defaultdict(list)
    speed=defaultdict(list)
    flag=defaultdict(list)
    ends=defaultdict(list)
    previous=None
    start=None
    changed=False
    for row in rows:
        o=row.get("obs") or {}
        t=row.get("observed_at")
        p=o.get("player_position")
        f=o.get("hunter_action_frame")
        if (row.get("phase")!="hunt" or not same_hunt(row) or t is None
                or not p or f is None or o.get("mounted") or o.get("damage_action")):
            previous=start=None
            continue
        h=name(o.get("hunter_action_name"))
        owner=(row.get("session"),row.get("boot"),o.get("quest_id"),o.get("target_unique_index"),
               o.get("target_object_address"))
        clip=CLIPS.get(h)
        if o.get("hunter_motion_bank_id")!=20 or o.get("hunter_motion_id")!=clip:
            clip=None
        if previous:
            last,actor,old,prior,point=previous
            dt=t-last
            if owner!=actor or not 0<dt<=.225:
                previous=start=None
            elif old==clip and clip and f>prior:
                rate=(f-prior)/dt
                if .028<dt<.19 and 40<rate<110:
                    rates[clip].append(rate)
                    v=hypot(p["x"]-point["x"],p["z"]-point["z"])/dt
                    speed[clip,int((prior+f)/40)].append(v)
            elif old and start is not None and h in FINISH and t-start>.32 and prior>=(99 if old==3 else 47):
                ends[old].append(t-start)
        if clip and (not previous or previous[2]!=clip or previous[3]>=f):
            start=t if f<22 else None
            changed=False
        if clip and start is not None and not changed and o.get("drawn") is False:
            flag[clip].append(f)
            changed=True
        if not clip:start=None
        previous=t,owner,clip,f,p
    return rates,flag,ends,speed


def assess(path):
    from .replay_rey import replay
    from .compare_policy import bridge_status
    counts=Counter()
    margins=[]
    routes=[]
    solver=None

    def prepare(lua,live,t):
        nonlocal solver
        if solver is None:solver=lua.eval('require("orange.discharge").delayed_roll')
        bridge_status(lua,live,t)

    def observe(r,i,why,o):
        n=r["line"]
        a=i and i.action
        first=r.get("intent") or {}
        counts["rows"]+=1
        if a in ("next_item","use_selected") or i and (i.item or i.side_item) in IGNORED:
            counts["obsolete"]+=1
        if o.mounted and a in {"attack","guard","charge","focus_strike","tackle","offset","dodge","slinger_shot"}:
            counts["mounted_ground"]+=1
        if a=="dodge" and o.exchange and o.exchange.pulse_roll:
            counts["redirect"]+=1
        if first.get("action")=="dodge" and r.get("dispatch")=="sent" and first.get("direction") and o.ground_events:
            # Feed the original direction into the same solver independently
            # of any upstream change to the steering state during the replay.
            saved=o.exchange and o.exchange.pulse_roll
            if o.exchange:o.exchange.pulse_roll=None
            solver(o,r["observed_at"],name(o.hunter_action_name),first["direction"])
            q=o.exchange and o.exchange.pulse_roll
            if q:
                margins.append((n,q["from"],q.to,q.original,q.margin,q.lower,a,i and i.direction))
            if o.exchange:o.exchange.pulse_roll=saved
        if i and (i.quick_rise or i.offset_exit or i.close_route=="pierce_roll"
                or o.offense and o.offense.keep_drawn or o.beam_risk and o.beam_risk.response=="run_for_dive"):
            label=("肩撞后短上捞" if i.quick_rise else "上捞反应后迈步" if i.offset_exit
                   else "贯穿斩后追位" if i.close_route=="pierce_roll" else "保留持刀"
                   if o.offense and o.offense.keep_drawn else "雷炮飞扑准备")
            if not routes or routes[-1][1]!=label or n>routes[-1][0]+10:
                routes.append((n,label))
        if o.beam_risk and o.beam_risk.stow:counts["stow_beam"]+=1

    replay(path,[],observe=observe,prepare=prepare)
    if counts["obsolete"] or counts["mounted_ground"]:raise ValueError(f"Unexpected control path for {path.name}")
    return counts,margins,routes

def fmt(v):
    return f"{median(v):.2f}" if v else "—"


def report(paths):
    independent(paths)
    text=["# 收刀与延迟落雷核对","",
          "按前台连续观测统计中位数。只有同一任务、目标实例、动作、基础层和递增的帧才参与测速。"
          "完整段只计开头和结束都清楚、接普通移动的收刀。最后一列是进入普通移动的耗时，不代表首次可翻滚的时间。","",
          "| 记录 | 动作 | 有效帧间隔 | 动作帧/秒 | 持刀标记关闭帧 | 原生翻滚与道具解锁 | 解锁秒数 | 完整段数 | 完整秒数 |",
          "|---|---|---:|---:|---:|---:|---:|---:|---:|"]
    more=[]
    dist=[]
    count=0
    for path in paths:
        code=path.stem[-6:]
        rates,flag,ends,speed=measure(stream(path))
        for clip,gate,label in ((3,51,"普通收刀"),(4,40,"滚中收刀")):
            if not rates[clip]:continue
            text.append(f"| {code} | {label} | {len(rates[clip])} | {fmt(rates[clip])} | {fmt(flag[clip])} | "
                        f"{gate} | {gate/median(rates[clip]):.3f} | {len(ends[clip])} | {fmt(ends[clip])} |")
        dist.append("| "+code+" | "+" | ".join(fmt(speed[3,k]) for k in range(6))+" |")
        counts,margins,actions=assess(path)
        count+=counts["rows"]
        more.extend([f"## {code}","",
                     f"回放 {counts['rows']:,} 条观测，其中 {counts['stow_beam']} 帧在收刀期间评估雷炮，"
                     f"{counts['redirect']} 次在提交翻滚前重新选向。",""])
        if actions:
            more.extend(["，".join(f"第 {n} 行{label}" for n,label in actions)+"。",""])
        if margins:
            more.extend(["| 行 | 实录原方向 | 单独重算 | 原间距 | 新间距 | 偏转一格后最小间距 | 全程回放实际选择 |",
                         "|---:|---|---|---:|---:|---:|---|"])
            for n,old,new,orig,margin,low,move,direction in margins:
                order={"forward":"前","forward_right":"右前","right":"右","back_right":"右后",
                       "back":"后","back_left":"左后","left":"左","forward_left":"左前"}.get(direction,direction)
                text_move=f"翻滚向{order}" if move=="dodge" else move or "保持"
                more.append(f"| {n} | {DIRECTION[old]} | {DIRECTION[new]} | {orig:.2f} | {margin:.2f} | {low:.2f} | {text_move} |")
            more.append("")
    text+=["","## 普通收刀分段移动速度（米/秒）","",
           "| 记录 | 0–19 | 20–39 | 40–59 | 60–79 | 80–99 | 100 以后 |","|---|---:|---:|---:|---:|---:|---:|",*dist,"",
           "从动作表读取 20/3 和 20/4 的开放帧。按角色自身时钟换算，估计各段移动距离。滚中收刀样本少，暂不外推到其他动作。","",
           "## 固定观测回放","",
           f"共 {count:,} 条。未生成自动增益、吃饭、循环选择物品或骑乘地面攻击输入。"
           "本次只回放战斗选招，轮盘按键与界面回读另做模拟测试。","",
           "单独重算沿用实录翻滚请求，检查剩余动作、两条受击胶囊、滚动和落点，包含延迟落雷结束前的停留。"
           "间距单位为米，负数表示预测相交，偏转一格取原方向及左右各 45 度的最差结果。全程回放另从起点运行当前策略，"
           "在更早阶段就可能改变方向。新输入不会改变旧日志里的后续位置，因此不能把几何改善当作实际闪避。","",*more]
    return "\n".join(text).rstrip()+"\n"


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    result=report(args.logs)
    if args.out:args.out.write_text(result,encoding="utf8")
    else:print(result)
