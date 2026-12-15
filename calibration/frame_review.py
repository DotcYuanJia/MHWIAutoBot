"""Summarize the game-side UpdateBehavior intervals and IPC timings."""
from pathlib import Path
from statistics import median
import argparse
import json


def summarize(rows):
    periods = []
    commands = 0
    stale = 0
    for r in rows:
        if not r.get("foreground") or r.get("phase") != "hunt":
            continue
        if r.get("intent"):
            commands += 1
            stale += r.get("dispatch") == "stale"
        p = r.get("perf") or {}
        if p.get("updates", 0) and p.get("ticks", 0) and p.get("files", 0) and p.get("seconds", 0)>0:
            periods.append(p)
    return periods, commands, stale


def aggregate(periods):
    def total(field):
        return sum(x[field] for x in periods)
    def average(field, base):
        valid = [x for x in periods if x.get(field) is not None]
        return sum(x[field]*x[base] for x in valid)/sum(x[base] for x in valid) if valid else None
    if not periods:
        return None
    n = total("updates")
    renders=sum(p.get("renders",0) for p in periods)
    return dict(seconds=total("seconds"), n=n, interval=total("seconds")*1000/n,
                slow=total("slow"), high=max(q["high"] for q in periods),
                p95=median(q["p95"] for q in periods), tick=average("avg_tick","ticks"),
                writes=total("files"), cost=average("avg_write","files"),
                peak=max(q["peak_tick"] for q in periods),
                renders=renders,render_peak=max(q.get("render_peak",0) for q in periods),
                render_slow=sum(q.get("render_slow",0) for q in periods),
                render_ms=sum(q.get("render_span",0) for q in periods)/renders if renders else None,
                write_peak=max((q.get("peak_write") or 0 for q in periods),default=0),
                encode=average("encode","files"), size=average("bytes","files"))


def traces(path):
    with path.open("rb") as log:
        for data in log:
            if data.endswith(b"\n") and (b'"perf"' in data or b'"dispatch"' in data):
                yield json.loads(data)


def report(paths):
    lines=["# 历战王煌雷龙 · 游戏更新与脚本耗时", "",
           "只统计游戏前台交战时完整的约 3 秒窗口。切后台、加载和转区之间的间隔不计入。"
           "更新间隔来自游戏 UpdateBehavior 回调，不能换算为实际显示帧率。计时器分辨率约 1 毫秒。", "",
           "脚本耗时包含采样、决策及道具回读，状态发布单独计时。各自按实际调用次数加权。"
           "游戏侧物理回调、Python 端以及 GPU 耗时不包含在脚本一列。", "",
           "| 场次标识 | 区段 | 采样秒数 | 更新次数 | 平均间隔 ms | 超过 33.5 ms | 最长间隔 ms | 脚本均值 ms | 发布均值 ms |",
           "|---|---|---:|---:|---:|---:|---:|---:|---:|"]
    notes=[]
    for path in paths:
        periods, commands, stale = summarize(traces(path))
        if not periods:
            raise ValueError(f"{path.name} 没有完整性能窗口")
        i=len(periods)//2
        for label,group in (("前半",periods[:i]),("后半",periods[i:]),("全部",periods)):
            m=aggregate(group)
            if m:
                lines.append(f"| {path.stem[-6:]} | {label} | {m['seconds']:.1f} | {m['n']} | {m['interval']:.2f} |"
                             f" {m['slow']} | {m['high']:.0f} | {m['tick']:.2f} | {m['cost']:.2f} |")
        note=f"- {path.stem[-6:]} 共发布 {m['writes']} 次状态，脚本单次最长 {m['peak']:.0f} 毫秒。"
        if m["encode"] is not None:
            note+=(f"已拆分计时的发布中，平均编码 {m['encode']:.2f} 毫秒，平均长度 {m['size']:.0f} 字节。"
                   f"发布单次最长 {m['write_peak']:.0f} 毫秒。")
        if m["renders"]:
            note+=(f"REFramework 渲染回调间隔平均 {m['render_ms']:.2f} 毫秒，"
                   f"{m['renders']} 次间隔中超过 33.5 毫秒的有 {m['render_slow']} 次，"
                   f"最长 {m['render_peak']:.0f} 毫秒。")
        notes.append(note+f"交战记录中的 {commands} 次指令有 {stale} 次标为过期。")
    return "\n".join(lines+[""]+notes)+"\n"


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("traces", nargs="+",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    text=report(args.traces)
    if args.out:
        args.out.write_text(text,encoding="utf8")
    else:
        print(text,end="")
