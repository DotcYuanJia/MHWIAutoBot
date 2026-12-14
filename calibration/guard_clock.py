"""Separate collision-time armor, subsequent reactions and accepted button routes."""
from collections import Counter
from pathlib import Path
import argparse
import statistics
if __package__:
    from .volume_review import receipts, samples, value, short, kind, valid, row_name
else:
    from volume_review import receipts, samples, value, short, kind, valid, row_name


def tag(receipt):
    flags=receipt.event.get("flags") or {}
    before=receipt.pre[-1]["obs"] if receipt.pre else {}
    after=receipt.row["obs"]
    active={short(x.get("hunter_action_name")) for x in [before,after]}
    if flags.get("guard") and receipt.response=="精防动作" and flags.get("tech_window"):
        return "精防双证据"
    if flags.get("guard") and receipt.response=="格挡动作":
        return "普通格挡"
    if flags.get("hyper") and flags.get("base_hyper") and "cTackle" in active:
        return "肩撞霸体"
    if flags.get("hyper"):
        return "其他霸体"
    if receipt.response=="受击动作":
        return "受击"
    if flags.get("guard"):
        return "仅格挡标志"
    return "未定"


def lead_text(sample):
    if sample is None:return "—"
    return f"{sample:.0f}"


def dedup(rows):
    unique={}
    for r in rows:
        e=r.event
        x=(r.row.get("boot"),r.row.get("session"),r.row["obs"].get("target_unique_index"),e["at"])
        group=unique.setdefault(x,[])
        group.append(r)
    return list(unique.values())


def flags_of(e):
    f=e.get("flags") or {}
    bits=[v for k,v in (("guard","挡"),("tech_window","精防窗"),("hyper","减伤霸体"),("super","抗打断"))
          if f.get(k)]
    if f.get("no_hit_timer",0)>0:bits.append("回避计时")
    return "、".join(bits) or ("无" if f else "缺读")


ACTIVE_TRACKS=("guard","dodge","tackle","strong_tackle","sheathe","strong","spirit","offset","focus_strike")


def complete_tracks(t):
    return t.get("slot")==0 and t.get("slots")==3 and all(
        (t.get(k+"_bits") or t.get(k) or {}).get("source")=="bits" for k in ACTIVE_TRACKS)


def report(path):
    contacts=list(receipts(samples(path)))
    grouped=dedup(contacts)
    states=Counter()
    choices=Counter()
    tracks=Counter()
    guard_inputs=Counter()
    projections=Counter()
    plan_rows=[]
    scene_errors=Counter()
    observed=Counter()
    for r in samples(path):
        o=r["obs"]
        if not valid(r) or r.get("phase")!="hunt":continue
        if o.get("gs_sensor_error"):scene_errors[o["gs_sensor_error"]]+=1
        t=o.get("gs_tracks") or {}
        if t:
            tracks["samples"]+=1
            tracks["full"]+=complete_tracks(t)
        action=r.get("intent")or{}
        q=o.get("gs_plan")or{}
        if q.get("choice"):choices[q["choice"]]+=1
        if o.get("gs_response"):
            event=o["gs_response"]
            observed[event.get("action"),event.get("result")]+=1
        if r.get("dispatch")=="sent" and action.get("action") in ("tackle","guard"):
            a=action["action"]
            guard_inputs[a]+=1
            plan_rows.append((r["line"],r["elapsed"],short(o.get("hunter_action_name")),o.get("hunter_action_frame"),
                a,action.get("tackle_source") or q.get("choice"),q.get("left"),q.get("delay")))
        risk=o.get("beam_risk")or{}
        if risk.get("source"):projections[risk["source"]]+=1
    outcomes=[]
    leads=[]
    for group in grouped:
        c=group[0]
        states[tag(c)]+=1
        e=c.event
        framed=c.pre[-1] if c.pre else None
        before=framed["obs"] if framed else {}
        source=short(before.get("hunter_action_name")) or "—"
        if before.get("hunter_motion_id") is not None:
            source+=f" {before.get('hunter_motion_bank_id')}/{before['hunter_motion_id']} f{value(before.get('hunter_action_frame'),1)}"
        order=next((r for r in reversed(c.pre) if r.get("dispatch")=="sent" and
                    (r.get("intent") or {}).get("action") in ("guard","tackle","dodge","offset")),None)
        last="—"
        if order:
            ms=(e["at"]-order["observed_at"])*1000
            last=order["intent"]["action"]+f" {ms:.0f}"
            if tag(c)=="精防双证据" and order["intent"]["action"]=="guard":leads.append(ms)
        signals=c.forecasts()+c.forecasts(True) if e.get("request") is not None else c.warning()
        signals.sort(key=lambda r:r["observed_at"])
        label=kind(e)
        if label=="身体":
            label+=f" {e.get('request')}/{e.get('index')}"
        elif label=="待定" and e.get("attack"):
            label=f"形状 {e['attack'][7]} · r{e['attack'][6]:.2f}"
        outcomes.append(f"| {c.row['line']} | {c.elapsed:.3f} | {row_name(c.row)} | {label} | {source} | "
                        f"{flags_of(e)} | {tag(c)} | {last} | {lead_text(c.lead(signals))} | {value(c.loss,1)} |")
    text=[f"# {path.stem} 大剑保护时序", "",
          "## 读数核对","",
          f"游戏共发出 {len(contacts)} 次命中回调，按同一局、同一目标、同一时刻合并为 {len(grouped)} 组。"
          f"下表按每组首条回调归类。当前 {len(ACTIVE_TRACKS)} 路取消位完整读取 {tracks['full']} / {tracks['samples']} 个持刀或大剑动作样本，传感器报错 {sum(scene_errors.values())} 条。","",
          "| 接触结果 | 次数 |","|---|---:|"]
    for k,v in states.most_common():text.append(f"| {k} | {v} |")
    text+=["",f"派发格挡 {guard_inputs['guard']} 次，肩撞 {guard_inputs['tackle']} 次。"
           f"具有格挡输入的双证据精防 {len(leads)} 组，最近一次格挡输入提前量中位数为 {value(statistics.median(leads) if leads else None)} 毫秒。",
           "","双证据精防要求回调时格挡与精防窗口同时有效，随后看到精防标记和 Tech 或 TechMiddle 反应。"
           "肩撞霸体要求同次接触有基础霸体轨和猎人霸体标记，并且相邻动作包含肩撞。"
           "普通抗打断标记不单独认作肩撞保护。短时间的多次接触可能共享血量差。",
           "", "## 接触明细","",
           "上一动作来自回调前的末次导出。输入列给出之前 1.23 秒内最后一条防守或相杀指令及提前毫秒。"
           "预警列只统计同激活身体或同请求的前摇预测，以及直接匹配到位置和时窗的雷暴预告。"
           "按键、候选路线和伤害变化分别观察，无法单凭本表证明某次输入造成某一结果。","",
           "| 行 | 秒 | 怪物 | 接触形状 | 上一猎人动作 | 接触时标记 | 回读 | 输入 ms | 预警 ms | 净掉血 |",
           "|---:|---:|---|---|---|---|---|---|---:|---:|",*outcomes,"","## 已派发的格挡与肩撞","",
           "| 行 | 秒 | 前一动作 | 局部帧 | 按键 | 路线候选 | 预计接触剩余帧 | 保护启动预算帧 |",
           "|---:|---:|---|---:|---|---|---:|---:|"]
    for i,t,h,f,a,k,l,b in plan_rows:
        text.append(f"| {i} | {t:.3f} | {h} | {value(f,1)} | {a} | {k or '—'} | {value(l,1)} | {value(b,1)} |")
    text+=["","## 诊断计数","",f"按观测帧累计的路线选择为 {dict(choices)}。","",
           f"按动画应答去重的状态为 {dict(observed)}。","",f"雷炮空间判断来源为 {dict(projections)}。",""]
    return "\n".join(text)


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("log",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    if args.out and args.out.suffix!=".md":
        ap.error("choose a separate .md file")
    body=report(args.log)
    if args.out:args.out.write_text(body,encoding="utf8")
    else:print(body)
