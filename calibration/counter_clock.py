"""Measure the time from an observed wind-up to its own melee contact.

Use a single sample for each family, activation and time bucket. Hold out
entire hunts. No parry or damage is inferred for a counterfactual input.
"""
import argparse
from collections import defaultdict
from pathlib import Path
from statistics import median

if __package__:
    from .duel_windows import name, same_hunt, stream
else:
    from duel_windows import name, same_hunt, stream


def setup(o):
    m = name(o.get("action_name"))
    i = o.get("motion_id")
    if o.get("motion_bank_id") != 50:
        return
    if m == "cTurningBite" and i in (201, 202):
        return "bite", 12, 21, 50, 94
    if i in {"cHook": (261,262), "cHookLeftWing": (263,264),
              "cHookRightWing": (265,266)}.get(m, ()):
        return "hook", 6, 29, 44, 66


def first_contact(path):
    active = None
    seen = set()
    for r in stream(path):
        o = r.get("obs") or {}
        t = r.get("observed_at")
        if not t or not same_hunt(r) or o.get("mounted") is not False or o.get("weapon_type") != 0:
            active = None
            continue
        m = name(o.get("action_name"))
        key = (r.get("session"), r.get("boot"), o.get("target_unique_index"), o.get("target_object_address"), m)
        f = o.get("action_frame")
        if active and (active["key"] != key or t <= active["last"] or t-active["last"] > .36 or
                       t-active["at"] > 2.4 or f is None or
                       o.get("motion_bank_id") == 50 and f < active["frame"]-5):
            active = None
        s = setup(o)
        n = o.get("motion_leaf") or {}
        if s and f is not None and n.get("bank") == 2 and s[3] <= (n.get("tree_end") or 0) <= s[4]:
            if not active:
                active = dict(key=key, at=t, samples={}, sent=None, frame=f, family=s[0], request=s[1])
            if active["frame"] is not None and o.get("motion_bank_id") == 50:
                active["frame"] = f
            if not active["samples"] or f > 8:
                bucket = "first" if not active["samples"] else "early" if f < 18 else "late"
                active["samples"].setdefault(bucket, r)
            if (r.get("intent") or {}).get("action") == "offset" and r.get("dispatch") == "sent":
                active["sent"] = r
        if not active:
            continue
        active["last"] = t
        for hit in o.get("body_contacts") or ():
            stamp = hit.get("at")
            if (hit.get("resource") != 1 or hit.get("request") != active["request"] or not stamp or
                    stamp < active["at"] or not 0 <= t-stamp < .22 or key[:3]+(stamp,) in seen):
                continue
            seen.add(key[:3]+(stamp,))
            active.update(contact=stamp, actual=r, hit=hit)
            yield active
            active = None
            break


def compare(r, at, contact):
    o = r["obs"]
    s = setup(o)
    delta = o["motion_leaf"]["tree_end"] - o["action_frame"] + s[2]
    speed = max(.9, min(1.25, o.get("motion_speed") or 1))
    old = delta/(speed*63)
    angry = (o.get("enemy_state") or {}).get("angry") is True
    rate = (o.get("rey_tempo") or {}).get("rate")
    live = min(73., max(66., rate or 70.1)) if angry else 63.
    # The rate is the already-scaled animation clock, not a multiplier.
    new = delta/live if angry and speed == 1 else old
    return angry, 1000*(old - (contact-at)), 1000*(new - (contact-at))


def summarize(paths):
    cells = defaultdict(list)
    actual = []
    for path in paths:
        for move in first_contact(path):
            for k, r in move["samples"].items():
                rage, old, new = compare(r, r["observed_at"], move["contact"])
                cells[move["family"], rage, k].append((old, new, path.stem[-6:]))
            a = move["sent"]
            if a:
                o = move["actual"]["obs"]
                rage, old, new = compare(a, a["observed_at"], move["contact"])
                actual.append((path.stem[-6:], a["line"], move["family"], bool(rage),
                               name(a["obs"].get("hunter_action_name")),
                               round((move["contact"]-a["observed_at"])*1000),
                               round(old), round(new), name(o.get("hunter_action_name")),
                               round(o.get("hunter_action_frame") or 0, 1)))
    return cells, actual


def report(paths):
    cells, actual = summarize(paths)
    lines = ["# 转身咬与勾翼的接触时点", "",
             "每次动作按起手、前段、后段各取一个样本。仅比较保持前台、同一只怪物、同一动作、有物理接触回调的样本。"
             "估算误差为预计到达时间减回调时间，正值表示预估偏晚。数值为毫秒。", "",
             "| 动作 | 怒态 | 取样 | 局数 | 次数 | 固定时钟偏差中位 | 动态时钟偏差中位 | 固定绝对误差中位 | 动态绝对误差中位 |",
             "|---|---|---|---:|---:|---:|---:|---:|---:|"]
    for (family, rage, k), rows in sorted(cells.items()):
        a, b, sessions = zip(*rows)
        fields = ["转身咬" if family == "bite" else "勾翼", "是" if rage else "否",
                  {"first": "起手", "early": "前段", "late": "后段"}[k],
                  len(set(sessions)), len(a), round(median(a)), round(median(b)),
                  round(median(map(abs, a))), round(median(map(abs, b)))]
        lines.append("| " + " | ".join(map(str, fields)) + " |")
    lines.extend(["", "首次记录的怪物动作帧率可能来自怒态先验。动态估计只对怒态、正常动作倍率使用。"
                  "后段样本可以检验估计稳定性，不能追溯用于更早的决定。", "",
                  "## 已发出上捞且能核对物理接触的片段", "",
                  "| 会话 | 行 | 动作 | 怒态 | 发出时 | 接触耗时 | 固定偏差 | 动态偏差 | 接触时读到 | 动作帧 |",
                  "|---|---:|---|---|---|---:|---:|---:|---|---:|"])
    for row in actual:
        lines.append("| " + " | ".join(map(str, row)) + " |")
    lines.extend(["", "动作帧取首次读到该回调时的猎人动画。命中、上捞相杀和后续追击各需单独取证。"
                  "这里衡量预测时点，不以离线估计代替成功率。"])
    return "\n".join(lines)+"\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    text = report(args.logs)
    if args.out:
        args.out.write_text(text, encoding="utf-8")
    else:
        print(text, end="")
