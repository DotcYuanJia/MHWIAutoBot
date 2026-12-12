"""Offline translation audit. Never creates a virtual controller."""
import argparse
from collections import Counter
import json
from pathlib import Path
import sys

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from gamepad_input import NEUTRAL, Profile, plan, residual


def records(path):
    with path.open("rb") as source:
        for index, row in enumerate(source, 1):
            if b'"intent"' not in row and b'"xinput_receipts"' not in row and b'"foreground":false' not in row:
                continue
            try:
                yield index, json.loads(row)
            except json.JSONDecodeError:
                if row.endswith(b"\n"):
                    raise
                break


def review(rows, profile):
    actions = Counter()
    rejected = []
    changed = Counter()
    actual = Counter()
    expected, observed = set(), set()
    state, last, order = None, None, ()
    for index, r in rows:
        session = (r.get("session"), r.get("boot"))
        if session != state or not r.get("foreground"):
            state, last, order = session, None, ()
        for receipt in r.get("xinput_receipts", ()):
            key = (session, receipt["order"], receipt["step"])
            if key in expected:
                observed.add(key)
        if not r.get("foreground") or not r.get("intent") or r.get("dispatch")!="sent":
            continue
        t = r.get("dispatch_elapsed", r.get("elapsed"))
        held = NEUTRAL
        tail = ()
        if last is not None and t >= last:
            tail = residual(order, t-last)
            held = tail[0].report if tail else NEUTRAL
        last = t
        name = r["intent"]["action"]
        actions[name] += 1
        order = plan(r["intent"], held=held, obs=r.get("obs"), phase=r.get("phase"), profile=profile, pending=tail)
        if order is None:
            rejected.append((index, name))
            order = ()
        pad = r.get("gamepad")
        if not pad:
            continue
        actual[name] += 1
        steps = pad["sequence"]
        if steps != [dict(until_ms=round(p.until*1000), **p.report.summary()) for p in order]:
            changed[name] += 1
        if "order" in pad:
            expected.update((session,pad["order"],k) for k in range(len(steps)))
    return dict(sent=sum(actions.values()), mapped=sum(actions.values())-len(rejected),
                actions=dict(actions), rejected=rejected, logged_orders=sum(actual.values()),
                changed=dict(changed), scheduled_steps=len(expected), observed_steps=len(observed))


def report(paths):
    profile = Profile.load()
    yield "# 历史指令的手柄转换检查"
    yield ""
    yield "按本次配置与原始派发时刻重算，切出游戏或更换会话即清空按住状态。旧键鼠记录只检查能否转换。Windows 回读按手柄指令号与子步骤去重，缺少逐步回读时留空。转换成功和设备回读都不能证明游戏已执行动作。"
    yield ""
    yield "| 原始记录 | 已派发 | 可转换 | 原手柄记录 | 与原计划不同 | Windows 回读 / 子步骤 |"
    yield "|---|---:|---:|---:|---|---|"
    sent = total = 0
    failures = []
    for path in paths:
        info = review(records(path), profile)
        sent += info["sent"]
        total += info["mapped"]
        failures.extend((path.name, i, name) for i,name in info["rejected"])
        changed = "、".join(f"{a} × {n}" for a,n in sorted(info["changed"].items()))
        checked = f'{info["observed_steps"]}/{info["scheduled_steps"]}' if info["scheduled_steps"] else "—"
        yield (f'| {path.stem} | {info["sent"]} | {info["mapped"]} | {info["logged_orders"]} | '
               f'{changed or "—"} | {checked} |')
    yield ""
    yield f"共 {sent} 条前台指令，可转换 {total} 条。计划差异包含按键持续时间、方向和按键组合变化。"
    for filename, line, name in failures:
        yield f"- {filename} 第 {line} 行无法转换 {name}"


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    parser.add_argument("--out", type=Path)
    args=parser.parse_args()
    document="\n".join(report(args.logs))+"\n"
    if args.out:
        args.out.write_text(document, encoding="utf-8")
    else:
        print(document, end="")
