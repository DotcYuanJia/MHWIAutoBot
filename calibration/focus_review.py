"""Audit actual Focus Strike inputs, animation starts, and independent damage receipts."""
import argparse
from collections import Counter
from pathlib import Path
from statistics import median

if __package__:
    from .duel_windows import name, same_hunt, stream
    from .series import independent
else:
    from duel_windows import name, same_hunt, stream
    from series import independent

FOCUS = "cPenetrateSlash"
WEAK = {"open_wound", "active_head", "active_weak_point"}
GROUND = {"approach", "turn", "strafe", "dodge", "sheathe", "sprint", "charge", "offset", "guard"}


def ready(o):
    tr = o.get("gs_tracks") or {}
    bit = tr.get("focus_strike_bits") or tr.get("focus_strike") or {}
    age = o.get("aim_age")
    return (o.get("aim_kind") in WEAK and o.get("aim_candidate_uid") == o.get("target_unique_index")
            and age is not None and 0 <= age <= .18 and o.get("aim_reachable") and o.get("focus_active")
            and tr.get("slot") == 0 and tr.get("slots") == 3 and bit.get("source") == "bits"
            and bit.get("index") == 54 and (bit.get("open") or bit.get("pre")))


def measure(rows):
    counts = Counter()
    events, seen, conflicts, rides = [], set(), [], []
    identity = previous = last = pending = None
    for r in rows:
        o = r.get("obs") or {}
        t = r.get("observed_at")
        if r.get("phase") != "hunt" or t is None or not same_hunt(r):
            identity = previous = last = pending = None
            continue
        uid = o["target_unique_index"]
        actor = r.get("session"), r.get("boot"), uid, o.get("target_object_address")
        if identity != actor or last is None or not 0 < t-last <= .42:
            previous = pending = None
        identity, last = actor, t
        h = name(o.get("hunter_action_name"))
        if pending is not None and t-pending["at"] > 1.30:
            pending = None
        if h.startswith(FOCUS) and previous is not None and not previous.startswith(FOCUS):
            counts["starts"] += 1
            if pending is not None:
                pending["delay"] = t-pending["at"]
                pending["clip"] = o.get("hunter_motion_id")
                counts["paired"] += 1
                pending = None
        if h.startswith(FOCUS) and "HitWeak" in h and previous != h:
            counts["weak_segments"] += 1
        for e in o.get("hit_parts") or ():
            if (e.get("uid") != uid or not e.get("direct_hunter") or e.get("index") is None
                    or e.get("at") is None or not name(e.get("action")).startswith(FOCUS)):
                continue
            key = actor, e["index"], e["at"]
            if key not in seen:
                seen.add(key)
                counts["hits"] += 1
                counts["damage"] += e.get("damage", 0)
        intent = (r.get("intent") or {}) if r.get("dispatch") == "sent" else {}
        a = intent.get("action")
        if h.startswith("cBattleRide"):
            rides.append(r["line"])
            counts["ground"] += a in GROUND
        if a == "focus_strike":
            if intent.get("wound_finish"):
                counts["finish"] += 1
            else:
                counts["requests"] += 1
                pending = dict(line=r["line"], at=t, hunter=h, source=o.get("hunter_motion_id"),
                               frame=o.get("hunter_action_frame"), kind=o.get("aim_kind"), delay=None)
                events.append(pending)
        if a == "secondary" and intent.get("leap"):
            counts["sweep"] += 1
            if ready(o):
                conflicts.append(r["line"])
        previous = h
    return dict(count=counts, conflicts=conflicts, events=events, rides=rides)


def report(paths, policy=None, reader=None):
    independent(paths)
    out = ["# 集中贯穿斩与输入核对", "",
           "按前台同一目标的连续实战样本统计。集中贯穿斩只计首次派发，追加另列。"
           "在 1.30 秒内进入 cPenetrateSlash 系列才配对，超过 420 毫秒的采样间隔或更换目标时断开。"
           "直接伤害按目标、回调编号、时间去重，包含多段。弱点分支不等于确认处决或硬直。", "",
           "| 日志 | 输入 | 配对起手 | 起手延迟中位 | 追加 | 弱点动作段 | 直接回调 | 伤害 | 旧横扫输入 | 同时有贯穿窗口 |",
           "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    samples = []
    for p in paths:
        audit = measure(stream(p))
        c = audit["count"]
        key = p.stem[-6:]
        delays = [e["delay"] for e in audit["events"] if e["delay"] is not None]
        timing = f"{median(delays)*1000:.0f} ms" if delays else "—"
        out.append(f"| {key} | {c['requests']} | {c['paired']} | {timing} | {c['finish']} | "
                   f"{c['weak_segments']} | {c['hits']} | {c['damage']:.1f} | {c['sweep']} | {len(audit['conflicts'])} |")
        samples.append((p, audit))
    out += ["", "## 需要回看的原始日志行", "",
            "冲突指已派发肩撞等动作后的飞身横扫，同时有同一目标、未过期、可达的弱点或伤口，"
            "集中模式开启且基础层第 54 列允许预输入或切换。这里只筛候选，仍要核对防御与朝向。", ""]
    for p, audit in samples:
        lost = [str(e["line"]) for e in audit["events"] if e["delay"] is None]
        conflict = [str(i) for i in audit["conflicts"]]
        if conflict or lost or audit["rides"]:
            msg = []
            if conflict: msg.append("冲突行 " + "、".join(conflict))
            if lost: msg.append("未配对输入行 " + "、".join(lost))
            if audit["rides"]: msg.append(f"骑怪期间地面移动或防守输入 {audit['count']['ground']} 次")
            out.append(f"- {p.stem[-6:]}　" + "，".join(msg))
    if not any(a["conflicts"] or a["rides"] or a["count"]["requests"]!=a["count"]["paired"] for _, a in samples):
        out.append("所列日志中没有上述特殊片段。")
    if policy is not None:
        if __package__:
            from .compare_policy import measure as simulate, fingerprint
        else:
            from compare_policy import measure as simulate, fingerprint
        out += ["", "## 固定观测下的当前策略", "",
                f"模块校验值 `{fingerprint(policy)}`。原游戏状态保持不变，以下只说明重新选择的指令。"
                "触发新输入后无法在旧日志中验证未来命中与耗时。", "",
                "| 日志 | 观测 | 主动飞身横扫 | 集中贯穿斩输入 | 原冲突改发贯穿斩 | 骑怪时地面移动或防守 |",
                "|---|---:|---:|---:|---:|---:|"]
        for p, a in samples:
            actions = reader(p,policy) if reader else simulate(p,policy)[0]
            swept = sum(bool(dict(x[3] or ()).get("leap")) for x in actions.values())
            focus = sum(x[0]=="focus_strike" and not dict(x[3] or ()).get("wound_finish") for x in actions.values())
            fixed = sum(actions[k][0]=="focus_strike" for k in a["conflicts"])
            ground = sum(actions[k][0] in GROUND for k in a["rides"])
            out.append(f"| {p.stem[-6:]} | {len(actions)} | {swept} | {focus} | {fixed}/{len(a['conflicts'])} | {ground} |")
    return "\n".join(out)+"\n"


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    parser.add_argument("--policy", type=Path, help="包含 orange 的目录。启用时另做离线回放。")
    parser.add_argument("--out", type=Path)
    args=parser.parse_args()
    md=report(args.logs, args.policy)
    if args.out: args.out.write_text(md,encoding="utf8")
    else: print(md,end="")


if __name__=="__main__":
    main()
