"""Summarize observed Great Sword training trials without sending game input."""
import argparse
import bisect
from collections import defaultdict
import gzip
import json
from pathlib import Path
import statistics


HERE = Path(__file__).resolve().parent
NEUTRAL = {"cIdle", "cIdleTurn", "cStandby", "cAimIdle"}
KEYS = {"attack": "左键", "charge": "长按左键", "secondary": "右键", "guard": "R",
        "offset": "左键+右键", "focus_strike": "左Alt+左Shift", "dodge": "方向键+空格",
        "sheathe": "左Shift", "tackle": "蓄力中右键", "release": "松键",
        "next_item": "滚轮向下", "use_selected": "E"}


def name(frame):
    return str(frame.get("base_action") or "").split(".")[-1]


def pose(frame):
    keep = ("tick", "t", "base_action", "sub_action", "base_category", "base_index",
            "motion_bank_id", "motion_id", "motion_frame", "motion_end_frame",
            "charge_level", "cancel_common", "cancel_weapon", "drawn", "dummy_distance")
    return {k: frame[k] for k in keep if k in frame}


def duration(a, b):
    return round(b["t"] - a["t"], 4)


def part_key(frame):
    return name(frame), frame.get("motion_bank_id"), frame.get("motion_id")


def segments(frames):
    out = []
    for i, row in enumerate(frames):
        if i and part_key(frames[i-1]) == part_key(row):
            continue
        end = i+1
        while end < len(frames) and part_key(frames[end]) == part_key(row):
            end += 1
        seg = {"first": pose(row), "last": pose(frames[end-1]), "samples": end-i,
               "observed_s": duration(row, frames[end-1])}
        if end < len(frames):
            seg["next_tick"] = frames[end]["tick"]
        out.append(seg)
    return out


def hud(frames):
    result = {}
    for key in ("combo_hits", "combo_damage"):
        pairs = [(a[key], b[key]) for a, b in zip(frames, frames[1:])
                 if isinstance(a.get(key), (int, float)) and isinstance(b.get(key), (int, float))]
        result[key] = round(sum(max(0, b-a) for a, b in pairs), 3) if pairs else None
        result[key+"_read_pairs"] = len(pairs)
        result[key+"_resets"] = sum(b < a for a, b in pairs)
    return result


def match(action, before, frame):
    n = name(frame).lower()
    if action == "dodge":
        return frame.get("dodge_action") is True or "dodge" in n
    if action == "guard":
        return frame.get("guard_active") is True or n in {"cguard", "cguardstart"}
    if action == "tackle":
        return "tackle" in n
    if action == "attack":
        return "verticalslash" in n or "strongcharge" in n or "spiritcharge" in n
    if action == "secondary":
        return "sideslash" in n or "wideslash" in n
    if action == "charge":
        return "charge" in n or ("verticalslash" in n and frame.get("charge_level", 0) > 0)
    if action == "offset":
        return "parry" in n or "offset" in n or "upswing" in n or "rising" in n or n == "cslashup"
    if action == "focus_strike":
        return "penetrateslash" in n or "focus" in n or "weakpoint" in n or "concentration" in n
    if action == "sheathe":
        return before.get("drawn") is True and frame.get("drawn") is False
    if action == "release":
        return "charge" in name(before).lower() and ("slash" in n or "swing" in n)
    if action == "next_item":
        return frame.get("selected") is not None and frame["selected"] != before.get("selected")
    if action == "use_selected":
        p0=before.get("pouch",{}).get("buffs",{}).get("powder")
        p1=frame.get("pouch",{}).get("buffs",{}).get("powder")
        return (before.get("selected")==before.get("wanted")==175 and p0==0 and p1 is not None and p1>0)
    return False


def analyze_input(event, window, follow):
    action = event["action"]
    before = window[0]
    out = {"input": action, "keys": KEYS.get(action, action), "hold_s": event.get("duration"),
           "input_event_wall": event.get("wall"),
           "physical_options": {k:v for k,v in event.items() if k not in
                                {"event","trial","action","before","duration","wall"}},
           "sample_before_send": pose(before), "role": "follow" if follow else "opener",
           "next_observation_gap_ms": round(duration(before, window[1])*1000, 2) if len(window)>1 else None,
           "observed_until": pose(window[-1]), "hud": hud(window), "result": "no_evidence"}
    levels = [r["charge_level"] for r in window if isinstance(r.get("charge_level"),(int,float))]
    if levels:
        out["peak_charge_level"] = max(levels)
    if len(window)>1:
        out["next_logged_sample"] = pose(window[1])
    first_change = next((r for r in window[1:] if name(r) != name(before)), None)
    if first_change:
        out.update(first_action_change=pose(first_change), first_change_ms=round(duration(before, first_change)*1000,2))
    first_motion = next((r for r in window[1:] if part_key(r) != part_key(before)), None)
    if first_motion:
        out["first_motion_change"] = pose(first_motion)
    matched_before = match(action, before, before)
    left_initial = False
    for i, row in enumerate(window[1:],1):
        same_kind = match(action, before, row)
        # A follow-up attack may already be inside a matching vertical slash.
        # Require a new action class or a fresh entry after the original ended.
        if not same_kind:
            left_initial = True
            continue
        previous = window[i-1]
        restarted = (action == "attack" and part_key(previous) == part_key(row)
                     and isinstance(previous.get("motion_frame"), (int,float))
                     and isinstance(row.get("motion_frame"), (int,float))
                     and previous["motion_frame"] - row["motion_frame"] >= 10)
        if matched_before and name(row) == name(before) and not left_initial and not restarted:
            continue
        out.update(result="accepted", response=pose(row), response_ms=round(duration(before,row)*1000,2),
                   preceding=pose(window[i-1]),
                   response_bracket_ms=[round(duration(before,window[i-1])*1000,2),round(duration(before,row)*1000,2)],
                   neutral_before_response=any(name(r) in NEUTRAL for r in window[1:i]))
        break
    return out


def process_session(folder):
    inputs_file = folder/"inputs.json"
    frame_file = folder/"frames.jsonl.gz"
    summary = {"id":folder.name, "trials":[], "frames":0}
    manifest=folder/"session.json"
    if manifest.is_file():
        info=json.loads(manifest.read_text(encoding="utf-8-sig"))
        summary["suite"], summary["condition"] = info.get("suite"), info.get("condition")
    if not (inputs_file.is_file() and frame_file.is_file()):
        summary["status"] = "files_pending"
        return summary
    events = json.loads(inputs_file.read_text(encoding="utf-8-sig"))
    with gzip.open(frame_file,"rt",encoding="utf-8-sig") as stream:
        rows = [json.loads(line) for line in stream if line.strip()]
    if not rows:
        summary["status"] = "no_frames"
        return summary
    ticks = [r["tick"] for r in rows]
    if any(b<=a for a,b in zip(ticks,ticks[1:])) or any(b["t"]<a["t"] for a,b in zip(rows,rows[1:])):
        raise ValueError("non-monotonic training telemetry")
    gaps = [duration(a,b)*1000 for a,b in zip(rows,rows[1:])]
    summary.update(status="captured",frames=len(rows), median_tick_ms=round(statistics.median(gaps),2) if gaps else None,
                   max_tick_ms=round(max(gaps),2) if gaps else None, inputs=sum(e.get("event")=="input" for e in events))
    def tick(e):
        return e.get("before",{}).get("tick")
    starts = [i for i,e in enumerate(events) if e.get("event")=="start"]
    for start_i in starts:
        start = events[start_i]
        group = []
        for e in events[start_i+1:]:
            if e.get("trial") != start.get("trial") or e.get("event") == "start":
                break
            group.append(e)
            if e.get("event") == "end":
                break
        end = next((e for e in group if e.get("event")=="end"),None)
        trail = {"label":start.get("trial"), "complete":bool(end and (end.get("returned_idle") is True or end.get("verified") is True)),
                 "returned_idle":end.get("returned_idle") if end else None,
                 "markers":[e for e in group if e.get("event") not in {"input","end"}], "inputs":[]}
        summary["trials"].append(trail)
        if tick(start) not in ticks or (end is not None and tick(end) not in ticks):
            trail["issue"] = "missing trial boundary"
            continue
        lo = bisect.bisect_left(ticks,tick(start))
        next_boundary = start_i + len(group) + 1
        last_tick = tick(end) if end else (
            tick(events[next_boundary]) if next_boundary < len(events) else ticks[-1])
        hi = bisect.bisect_right(ticks,last_tick)
        block = rows[lo:hi]
        if not block or any(r.get("in_training") is not True or r.get("weapon_type")!=0 for r in block):
            trail["issue"] = "unverified training stage or weapon"
            continue
        trail.update(elapsed_s=duration(block[0],block[-1]), timeline=segments(block), hud=hud(block),
                     max_tick_gap=max((b["tick"]-a["tick"] for a,b in zip(block,block[1:])),default=0))
        if trail["label"]=="pouch-demon-powder":
            for e in group:
                if e.get("action")!="use_selected" or tick(e) not in ticks: continue
                before=rows[bisect.bisect_left(ticks,tick(e))]
                after=next((r for r in block if r["tick"]>before["tick"] and match("use_selected",before,r)),None)
                trail["pouch_use"]={
                    "selected":before.get("selected"), "requested":before.get("wanted"), "sent_tick":before["tick"],
                    "verified_tick":after["tick"] if after else None,"elapsed_s":duration(before,after) if after else None,
                    "timer_before":before.get("pouch",{}).get("buffs",{}).get("powder"),
                    "timer_after":after.get("pouch",{}).get("buffs",{}).get("powder") if after else None,
                    "count_before":before.get("pouch",{}).get("inventory",{}).get("demon_powder"),
                    "count_after":after.get("pouch",{}).get("inventory",{}).get("demon_powder") if after else None,
                    "controller_verified":end.get("verified") if end else None,
                }
        presses = [e for e in group if e.get("event")=="input"]
        for k,e in enumerate(presses):
            if tick(e) not in ticks: continue
            until = tick(presses[k+1]) if k+1<len(presses) else last_tick
            window = rows[bisect.bisect_left(ticks,tick(e)):bisect.bisect_right(ticks,until)]
            if not window: continue
            inp = analyze_input(e,window,k>0)
            if k+1 < len(presses):
                following = presses[k+1]
                if isinstance(e.get("wall"),(int,float)) and isinstance(following.get("wall"),(int,float)):
                    inp["until_next_command_s"] = round(following["wall"]-e["wall"],4)
            if k>0 and inp["result"]=="no_evidence" and trail["complete"] and end and not trail["markers"]:
                # "Ignored" is observational: enough uninterrupted footage to see the
                # normal return, with no corresponding action appearing before it.
                if (len(window)>2 and duration(window[0],window[-1])>=0.30 and name(window[-1]) in NEUTRAL
                        and name(window[0]) not in NEUTRAL and trail["max_tick_gap"]<=1
                        and e["action"] in {"dodge","guard","attack","tackle"}):
                    inp["result"]="ignored_in_window"
            trail["inputs"].append(inp)
    return summary


def classify(sessions):
    passive = defaultdict(list)
    passive_next = defaultdict(set)
    for session in sessions:
        if session.get("condition") in {"air","dummy"}:
            session["comparison_group"]=session["condition"]
        elif any((t.get("hud",{}).get("combo_hits") or 0)>0 for t in session["trials"]):
            session["comparison_group"]="dummy"
        else:
            session["comparison_group"]=session["id"]
        for trial in session["trials"]:
            if not trial["complete"] or trial["markers"] or len(trial["inputs"])!=1: continue
            timeline = trial.get("timeline",[])
            for index, seg in enumerate(timeline):
                f=seg["last"]
                if name(f) not in NEUTRAL and seg.get("next_tick") and f.get("motion_frame") is not None:
                    key=(session["comparison_group"],part_key(f))
                    passive[key].append(f["motion_frame"])
                    if index+1 < len(timeline):
                        passive_next[key].add(name(timeline[index+1]["first"]))
    for session in sessions:
        for trial in session["trials"]:
            for inp in trial["inputs"]:
                if inp["role"]!="follow": continue
                src=inp["sample_before_send"]
                key=(session["comparison_group"],part_key(src))
                refs=passive[key]
                inp["passive_end_range"]=[round(min(refs),2),round(max(refs),2)] if refs else None
                if inp["result"]=="accepted" and name(inp["response"]) in passive_next[key]:
                    inp["result"] = "no_evidence"
                    inp["cancel"] = "response_also_in_passive_trial"
                elif inp["result"]!="accepted":
                    inp["cancel"]="no_matching_response"
                elif inp["neutral_before_response"] or name(src) in NEUTRAL:
                    inp["cancel"]="after_neutral"
                elif refs and part_key(inp["preceding"])==part_key(src):
                    last=inp["preceding"].get("motion_frame")
                    # Leave a margin of one actual observed tick interval, expressed
                    # on the same motion timeline, before claiming early exit.
                    frames=[s for s in trial["timeline"] if part_key(s["last"])==part_key(src)]
                    spans=[abs(s["last"]["motion_frame"]-s["first"]["motion_frame"])/max(1,s["samples"]-1)
                           for s in frames if s["samples"]>1]
                    margin=max(2.0,*spans) if spans else 2.0
                    inp["cancel"]="earlier_than_observed_passive_end" if last is not None and last+margin<min(refs) else "at_passive_end_or_ambiguous"
                else:
                    inp["cancel"]="direct_transition_without_comparable_end"


def fmt(v, digits=1):
    return "—" if v is None else f"{v:.{digits}f}"


def render(sessions):
    trials=[t for s in sessions for t in s["trials"]]
    count=sum(len(t["inputs"]) for t in trials)
    lines=["# 大剑训练场实测","",f"本机采样共 {len(sessions)} 个会话、{len(trials)} 个有开始标记的案例。"
           f"其中 {count} 次输入能与逐帧记录精确对齐。","", "## 采样覆盖","",
           "| 会话 | 训练条件 | UpdateBehavior 样本数 | 采样间隔中位数 / 最大值（毫秒） | 案例数 |",
           "| --- | --- | ---: | ---: | ---: |"]
    def condition(s):
        return {"dummy":"木桶靶","air":"对空"}.get(s.get("condition"),
            "观察到木桶命中" if s.get("comparison_group")=="dummy" else "未记录")
    for s in sessions:
        lines.append(f"| `{s['id']}` | {condition(s)} | {s['frames']} | {fmt(s.get('median_tick_ms'))} / {fmt(s.get('max_tick_ms'))} | {len(s['trials'])} |")
        if "error" in s: lines.append(f"\n该会话暂不可读。{s['error']}\n")
    confirmed_items=[(s,t["pouch_use"]) for s in sessions for t in s["trials"] if (t.get("pouch_use") or {}).get("verified_tick")]
    if confirmed_items:
        lines+=["","## 训练场粉尘",""]
        for s,p in confirmed_items:
            lines.append(f"- 会话 `{s['id']}` 的道具栏选中鬼人粉尘（{p['selected']}）。第 {p['sent_tick']} tick 按 E，第 {p['verified_tick']} tick 的持续时间从 {fmt(p['timer_before'],0)} 变为 {fmt(p['timer_after'],2)} 秒。实测间隔 {fmt(p['elapsed_s'],2)} 秒，药包计数为 {p['count_before']} → {p['count_after']}。这次证据验证了训练场内的增益生效。")
    valid_chains=[(s,t) for s in sessions for t in s["trials"] if t["label"]=="vertical-strong-true-charged"
                  and t.get("complete") and any(name(i.get("response",{}))=="cSpiritVerticalSlash" for i in t["inputs"])]
    if valid_chains:
        lines+=["","## 强蓄与真蓄三段",""]
        for s,t in valid_chains:
            releases=[i for i in t["inputs"] if i["input"]=="release" and i.get("response_ms") is not None]
            timing="、".join(f"{name(i['response'])}（{fmt(i['response_ms'],0)} ms）" for i in releases)
            lines.append(f"- 会话 `{s['id']}` 从纵斩接强蓄、真蓄，两段松键后分别观察到 {timing}。整段 HUD 增量为 {fmt(t['hud']['combo_hits'],0)} 中、{fmt(t['hud']['combo_damage'])} 伤害。")
    groups = defaultdict(lambda: defaultdict(list))
    for s in sessions:
        for t in s["trials"]:
            if not t["label"].startswith("vertical-to-"): continue
            for i in t["inputs"][1:]:
                if name(i["sample_before_send"])=="cVerticalSlash" and i["sample_before_send"].get("motion_frame") is not None:
                    groups[(condition(s),i["input"],i["hold_s"])][i["result"]].append((i["sample_before_send"]["motion_frame"],i.get("response_ms")))
    if groups:
        lines+=["","## 纵斩派生的已测范围","",
                "每格列出发送前最后观察到的纵斩帧。相同帧重复测试时保留次数。","",
                "| 后续输入（设定持键时长） | 回归中立前未响应的帧 | 已出现预期动作的帧 | 已接受样本的响应时间 |",
                "| --- | --- | --- | --- |"]
        def sample_frames(samples):
            return "、".join(fmt(f) for f,_ in sorted(samples)) or "—"
        for (target,action,hold),g in groups.items():
            latencies=[ms for _,ms in g["accepted"] if ms is not None]
            latency=f"{min(latencies):.0f}–{max(latencies):.0f} ms" if latencies else "—"
            lines.append(f"| {target} · {KEYS.get(action,action)}（{fmt(hold,2)} s） | {sample_frames(g['ignored_in_window'])} | {sample_frames(g['accepted'])} | {latency} |")
        lines+=["","同一源动作和按键时长的相邻成功、失败档见下表。两档之间的输入时机仍缺实测。","",
                "| 训练条件 / 后续输入 | 源动作 · bank/motion | 最晚已测失败 → 最早已测成功（源动作帧） | 最早成功那次的上一个源动作采样帧 |",
                "| --- | --- | --- | ---: |"]
        windows=defaultdict(list)
        for s in sessions:
            for t in s["trials"]:
                if not t["label"].startswith("vertical-to-"): continue
                for i in t["inputs"][1:]:
                    f=i["sample_before_send"]
                    if isinstance(f.get("motion_frame"),(int,float)):
                        windows[(condition(s),i["input"],i["hold_s"],part_key(f))].append(i)
        for (target,act,hold,source),items in windows.items():
            accepted=sorted((i for i in items if i["result"]=="accepted"),
                            key=lambda i:i["sample_before_send"]["motion_frame"])
            rejected=[i["sample_before_send"]["motion_frame"] for i in items if i["result"]=="ignored_in_window"]
            low=max(rejected) if rejected else None
            near=accepted[0] if accepted else {}
            high=near.get("sample_before_send",{}).get("motion_frame")
            bracket=f"{fmt(low)} → {fmt(high)}"
            if low is not None and high is not None and low>=high:
                bracket+="（成功与失败样本交叠）"
            lines.append(f"| {target} · {KEYS.get(act,act)} {fmt(hold,2)} s | {source[0]} · {source[1]}/{source[2]} | {bracket} | {fmt(near.get('preceding',{}).get('motion_frame'))} |")
    lines+=["","## 输入和派生",""]
    if not count:
        lines+=["当前可读会话只支持核对训练场和采样流，尚无可判定的动作试验。",""]
    else:
        lines+=["同一案例的第一行为起手，其余为派生。动作帧保留一位小数；时间从发送前最后一次游戏采样起算。","",
                "| 案例 / 输入 | 源动作 · bank/motion · 帧 | 首个新动作（毫秒） | 匹配到的响应（毫秒） | 判断 | HUD 命中 / 伤害增量 |",
                "| --- | --- | --- | --- | --- | ---: |"]
        translations={"accepted":"观察到匹配响应","ignored_in_window":"回到中立前未响应","no_evidence":"证据不足",
            "earlier_than_observed_passive_end":"早于无派生样本退出","at_passive_end_or_ambiguous":"接近自然结束",
            "after_neutral":"先回到中立","direct_transition_without_comparable_end":"已派生，缺可比自然末帧",
            "response_also_in_passive_trial":"无派生对照也出现此响应"}
        for s in sessions:
            for t in s["trials"]:
                for i in t["inputs"]:
                    f=i["sample_before_send"]; first=i.get("first_action_change"); resp=i.get("response")
                    first_txt=f"{name(first)} ({fmt(i['first_change_ms'],0)})" if first else "—"
                    response_txt=f"{name(resp)} ({fmt(i['response_ms'],0)})" if resp else "—"
                    decision=translations[i["result"]]
                    if i.get("cancel") in translations: decision+="，"+translations[i["cancel"]]
                    case_id = s["id"][-6:] + "/" + t["label"]
                    lines.append(f"| {case_id} · {i['keys']} {fmt(i['hold_s'],2)} s | {name(f)} · {f.get('motion_bank_id','?')}/{f.get('motion_id','?')} · {fmt(f.get('motion_frame'))} | {first_txt} | {response_txt} | {decision} | {fmt(i['hud']['combo_hits'],0)} / {fmt(i['hud']['combo_damage'])} |")
                if t["markers"]:
                    lines.append(f"| {t['label']} | 未观察到要求的源动作或阈值 | — | — | 未执行对应派生 | — |")
        lines+=["","## 案例时长与动作","","动作时长取该段第一次与最后一次观测的差值，区间两端各受一次采样间隔影响。"
                "同一动作可能切换 motion。","","| 案例 | 整段采样（秒） | 各动作及实际观测秒数 | 回到中立 |","| --- | ---: | --- | --- |"]
        for s in sessions:
            for t in s["trials"]:
                moves = [seg for seg in t.get("timeline",[]) if name(seg["first"]) not in NEUTRAL]
                observed = " → ".join(f"{name(seg['first'])}[{seg['first'].get('motion_id','?')}] {fmt(seg['observed_s'],2)}"
                                      for seg in moves)
                lines.append(f"| {s['id'][-6:]}/{t['label']} | {fmt(t.get('elapsed_s'),3)} | {observed or '—'} | {'是' if t.get('returned_idle') is True else '未确认'} |")
    lines+=["","## 如何解读","",
            "- 输入日志记在调用 Windows 发送之前。表中动作帧对应发送前可见的最后一样本。发送、游戏接收和下一次采样之间有异步误差，耗时包含输入轮询和观测延迟。持键时长取控制器设定值，后续松键或其他命令可能提前打断；JSON 保留相邻物理命令之间的实时时差。",
            "- 零输入派生的自然末帧来自同类动作、同一动作库与同一 motion 的实测对照。只有直接进入预期后续动作、且退出帧早于可比自然末帧时，才标为提前退出。预输入何时进缓冲仍需游戏命令队列证据。",
            "- HUD 数字使用当前连击槽相邻可读样本中的正向变化。跨清零或读数中断可能漏记；破折号表示没有相邻可读值。每次输入窗口止于下一次输入或案例结束，因此窗口内的伤害不一定来自该输入。",
            "- 一次采样的最早成功和最晚失败仅描述已测输入点。完整轨迹、已记录的动作时长、计数重置和缺帧情况见同目录 `measured.json`。",""]
    return "\n".join(lines)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs",type=Path,default=HERE/"runs")
    parser.add_argument("--output",type=Path,default=HERE)
    args=parser.parse_args()
    sessions=[]
    for folder in sorted(d for d in args.runs.glob("*") if d.is_dir()):
        try: sessions.append(process_session(folder))
        except (OSError, EOFError, KeyError, ValueError) as exc:
            sessions.append({"id":folder.name,"status":"unreadable","error":str(exc),"frames":0,"trials":[]})
    classify(sessions)
    args.output.mkdir(parents=True,exist_ok=True)
    measured={"schema":1,"time_unit":"seconds except *_ms","sessions":sessions}
    (args.output/"measured.json").write_text(json.dumps(measured,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    (args.output/"实测.md").write_text(render(sessions),encoding="utf-8")
    print(f"{len(sessions)} sessions, {sum(len(s['trials']) for s in sessions)} trial starts")


if __name__=="__main__":
    main()
