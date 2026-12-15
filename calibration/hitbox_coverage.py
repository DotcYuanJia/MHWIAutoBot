"""Offline audit of the single nearest collider in Rey Dau hunt logs."""
import argparse
from collections import Counter, deque
from dataclasses import dataclass, field
import json
from pathlib import Path
from statistics import median

if __package__:
    from .rey_shots import PROFILES
    from .rey_wings import NATIVE, MAX_GAP, action, motion, number, read_tracks
    from .roll_review import continuous, samples, valid
else:
    from rey_shots import PROFILES
    from rey_wings import NATIVE, MAX_GAP, action, motion, number, read_tracks
    from roll_review import continuous, samples, valid


BODY, SPARK, SHOT, MIX, UNKNOWN = ("身体轨", "延迟雷", "雷炮", "重合", "未知")
GROUPS = (BODY, SPARK, SHOT, MIX, UNKNOWN)
EPS = 1e-8
WINDOWS = (.35, .60)


def body_tracks(path=NATIVE):
    """Pair each authored start with its own end, including two-phase clips."""
    result = {}
    for key, clip in json.loads(path.read_bytes())["motions"].items():
        for track in clip.get("timing", ()):
            if track["kind"] != "body_contact":
                continue
            keys = track["request_keys"]
            if len(keys) % 2 or [k[0] for k in keys] != track["range_keys"]:
                raise ValueError(f"{key}: inconsistent body request keys")
            for (start, req), (end, other) in zip(keys[::2], keys[1::2]):
                if req != other or start > end:
                    raise ValueError(f"{key}: inconsistent body request pair")
                result.setdefault(tuple(map(int, key.split("/"))), []).append((start, end, req))
    return result


def target(row):
    o = row.get("obs") or {}
    return (valid(row) and o.get("target_id") == 23
            and o.get("target_legendary") == 2 and number(row.get("observed_at"))
            and number(row.get("elapsed")) and number(o.get("health")))


def state(row):
    """Only a fresh, readable zero is an explicit empty read."""
    o = row["obs"]
    diag = o.get("body_attack_diag") or {}
    status = diag.get("state")
    if status in ("no_activation", "no_current_request"):
        return "idle"
    at, count = o.get("body_attack_at"), o.get("body_attack_shapes")
    if not (number(at) and -EPS <= row["observed_at"]-at <= .12+EPS and number(count)):
        return "unknown"
    if status == "disabled" and count == 0 and diag.get("readable", 0) > 0:
        return "empty"
    if (status == "enabled" and count > 0 and number(o.get("body_attack_distance"))
            and o.get("body_attack_shape") and all(number(o.get("body_attack_"+key))
            for key in ("index", "activation", "set", "resource"))):
        return "live"
    return "unknown"


def pair(before, after):
    """Adjacent observations that could give a slope, apart from a change of nearest index."""
    if state(before) != "live" or state(after) != "live":
        return
    a, b = before["obs"], after["obs"]
    if a.get("body_attack_ambiguous") is not False or b.get("body_attack_ambiguous") is not False:
        return
    if not 0 < b["body_attack_at"]-a["body_attack_at"] < .30-EPS:
        return
    if any(a[key] != b[key] for key in ("target_unique_index", "body_attack_resource",
                                       "body_attack_set", "body_attack_activation")):
        return
    if a["body_attack_index"] != b["body_attack_index"]:
        return "switch"
    if a["body_attack_shape"] == b["body_attack_shape"]:
        return "same"


def body_interval(previous, current, tracks):
    # Use only motion and frame, never the field whose coverage we are measuring.
    result = set()
    for row in (previous, current):
        o = row["obs"]
        f = o.get("action_frame")
        if number(f):
            result.update(req for a, b, req in tracks.get(motion(o), ()) if a <= f < b+1)
    a, b = previous["obs"], current["obs"]
    x, y = a.get("action_frame"), b.get("action_frame")
    if motion(a) == motion(b) and action(a) == action(b) and number(x) and number(y) and x <= y:
        result.update(req for lo, hi, req in tracks.get(motion(b), ()) if x < hi+1 and y >= lo)
    return result


def effects(previous, current, tracks):
    """Yield timing candidates only. A shell creation does not prove a hit."""
    now, o = current["observed_at"], current["obs"]
    beam = (o.get("rail_events") or {}).get("beam") or {}
    if beam.get("id") == 18 and beam.get("collision") == 13 and number(beam.get("at")):
        yield SHOT, beam["at"], beam["at"]+.4, "实测发射"
    for g in o.get("ground_events") or ():
        if number(g.get("at")) and g.get("id") in (14, 16, 29):
            yield SPARK, g["at"], g["at"]+.30, "地面预告"
    if not previous:
        return
    old = previous["obs"]
    x, y = old.get("action_frame"), o.get("action_frame")
    if not (action(old) == action(o) and motion(old) == motion(o)
            and number(x) and number(y) and x < y):
        return
    bank, clip = motion(o)
    keys = [(SPARK, f, start, stop) for f, start, stop in tracks.get((bank, clip), ((), ()))[1]]
    profile = PROFILES.get(action(o))
    if profile and clip in profile[1].get(bank, ()):
        keys.extend((SHOT, f, 0, .40) for f in profile[2])
    if bank == 2 and clip in (78, 79):
        keys.append(("近身放电", 33, 0, .30))
    for kind, f, start, stop in keys:
        if x < f <= y:
            t = previous["observed_at"]+(now-previous["observed_at"])*(f-x)/(y-x)
            yield kind, t+start, t+stop, f"{bank}/{clip} f{f:g}"


@dataclass
class Loss:
    row: dict
    prior: list
    requests: set
    evidence: dict
    complete: float

    @property
    def group(self):
        kinds = set(self.evidence)
        if self.requests:
            kinds.add(BODY)
        if not kinds:
            return UNKNOWN
        if len(kinds) == 1 and kinds <= {BODY, SPARK, SHOT}:
            return next(iter(kinds))
        return MIX if len(kinds) > 1 else UNKNOWN

    def matches(self, row):
        return state(row) == "live" and row["obs"]["body_attack_set"] in self.requests

    def lead(self):
        t = self.row["observed_at"]
        for r in self.prior:
            if self.matches(r) and t-r["obs"]["body_attack_at"] <= max(WINDOWS)+EPS:
                return t-r["observed_at"]

    def window(self, seconds):
        now = self.row["observed_at"]
        rows = [r for r in self.prior if 0 < now-r["observed_at"] <= seconds+EPS]
        # An old physics read re-exported in this window is not a new sample.
        def inside(r):
            return now-r["obs"]["body_attack_at"] <= seconds+EPS
        live = [r for r in rows if state(r) == "live" and inside(r)]
        matched = [r for r in live if self.matches(r)]
        pairs = {pair(a, b) for a, b in zip(rows, rows[1:])
                 if self.matches(a) and self.matches(b) and inside(a) and inside(b)}
        return dict(complete=self.complete+EPS >= seconds, live=bool(live), matched=bool(matched),
                    near=any(r["obs"]["body_attack_distance"] <= 2.5 for r in matched),
                    empty=any(state(r) == "empty" and inside(r) for r in rows),
                    idle=bool(rows) and all(state(r) == "idle" for r in rows),
                    unknown=not rows or any(state(r) == "unknown" for r in rows),
                    same="same" in pairs, switch="switch" in pairs,
                    first=not matched and self.matches(self.row))


@dataclass
class Review:
    states: Counter = field(default_factory=Counter)
    pairs: Counter = field(default_factory=Counter)
    track_rows: Counter = field(default_factory=Counter)
    losses: list = field(default_factory=list)


def audit(rows, body, shells):
    result = Review()
    history = deque()
    pending = {}
    start = None
    for row in rows:
        now = row.get("observed_at")
        prev = history[-1] if history else None
        o = row.get("obs") or {}
        terminal = (number(now) and number(row.get("elapsed")) and o.get("health") == 0
                    and continuous(prev, row))
        good = target(row) and (row.get("phase") == "hunt" or terminal)
        if not (good or terminal):
            history.clear()
            pending.clear()
            continue
        if not (prev and continuous(prev, row) and 0 < now-prev["observed_at"] <= MAX_GAP+EPS
                and (terminal or prev["obs"].get("max_health") == o.get("max_health"))):
            history.clear()
            pending.clear()
            start = now
            prev = None
        while history and now-history[0]["observed_at"] > max(WINDOWS)+EPS:
            history.popleft()
        if good:
            status = state(row)
            result.states[status] += 1
            if status == "live" and o["body_attack_shapes"] > 1:
                result.states["multi"] += 1
            # sensors.lua samples physical attacks only inside the 40 m gate.
            if row["phase"] == "hunt" and number(o.get("distance")) and 0 <= o["distance"] <= 40:
                req = body_interval(row, row, body)
                if req:
                    other = status == "live" and o["body_attack_set"] not in req
                    result.track_rows["other" if other else status] += 1
            if prev:
                key = pair(prev, row)
                if key:
                    result.pairs[key] += 1
            for effect in effects(prev, row, shells):
                pending.setdefault(effect, row["line"])
        if prev:
            pending = {k: line for k, line in pending.items() if k[2]+.10 >= prev["observed_at"]}
            drop = prev["obs"]["health"] - o["health"]
            if drop >= 10 or (o["health"] == 0 and drop > 0):
                evidence = {}
                for (kind, lo, _, source), line in pending.items():
                    if lo-.10 <= now:
                        evidence.setdefault(kind, f"{source} L{line}")
                        if source in ("地面预告", "实测发射"):
                            evidence[kind] = f"{source} L{line}"
                requests = body_interval(prev, row, body) if good else body_interval(prev, prev, body)
                result.losses.append(Loss(row, list(history), requests, evidence, now-start))
        if good:
            history.append(row)
        else:
            history.clear()
            pending.clear()
    return result


def clip_name(row):
    o = row["obs"]
    f = o.get("action_frame")
    if not number(f):
        return "—"
    return f"{o.get('motion_bank_id')}/{o.get('motion_id')} f{f:.1f}"


def readout(r):
    o = r["obs"]
    if state(r) == "live":
        flag = "?" if o.get("body_attack_ambiguous") else ""
        return f"{o['body_attack_set']}#{o['body_attack_index']}{flag} {o['body_attack_distance']:.2f}m"
    return {"idle": "无请求", "unknown": "缺读", "empty": "明确空读"}[state(r)]


def examples(reviews):
    """One earliest example of each observable timing problem, in input order."""
    examples = {}
    for name, z in reviews:
        last = None
        for loss in z.losses:
            r = loss.row
            line = f"{name} L{r['line']}（{r['elapsed']:.3f} 秒）"
            if loss.group == BODY:
                for a, b in zip(loss.prior, loss.prior[1:]):
                    if (loss.matches(a) and loss.matches(b) and pair(a, b) == "switch"
                            and r["observed_at"]-a["obs"]["body_attack_at"] <= .35+EPS):
                        examples.setdefault("switch",
                            f"- {line}掉血前，同一激活序号的最近形状从 L{a['line']} 的 "
                            f"{readout(a)} 切到 L{b['line']} 的 {readout(b)}。"
                            "两行距离不能直接当成同一碰撞体的移动轨迹。")
                if loss.requests == {5} and loss.window(.60)["first"]:
                    prev = loss.prior[-1]
                    examples.setdefault("late",
                        f"- {line}的 {clip_name(r)} 到掉血行才见请求 5。"
                        f"前一行 L{prev['line']} 为 {clip_name(prev)}，读数为{readout(prev)}。"
                        "只看已启用形状无法从这段日志得到更早的起手信号。")
            if (loss.group == SPARK and last and last.group == BODY
                    and .8 < r["observed_at"]-last.row["observed_at"] < 1.6
                    and motion(r["obs"]) == motion(last.row["obs"])
                    and loss.evidence[SPARK].startswith("地面预告")):
                examples.setdefault("ground",
                    f"- {name} L{last.row['line']}（{last.row['elapsed']:.3f} 秒）与身体轨重合，"
                    f"L{r['line']}（{r['elapsed']:.3f} 秒）又掉血，后者与{loss.evidence[SPARK]} 的时窗重合。"
                    "即使动作名未变，也应单独核对地面效果。")
            last = loss
    return ["", "## 复核入口", "", *examples.values()] if examples else []


def report(reviews):
    all_losses = [x for _, z in reviews for x in z.losses]
    physical = [x for x in all_losses if x.group == BODY]
    pre = {s: Counter() for s in WINDOWS}
    for loss in physical:
        for s in WINDOWS:
            pre[s].update(loss.window(s))
    pairs = sum((z.pairs for _, z in reviews), Counter())
    first = pre[.60]["first"]
    lines = [
        "# 历战王煌雷龙 · 碰撞观测覆盖",
        "",
        f"{len(all_losses)} 笔可连续核对的掉血中，{len(physical)} 笔只与身体攻击轨道的帧窗重叠。"
        f"其中 {pre[.35]['matched']} 笔在掉血前 0.35 秒读到了对应请求的形状，"
        f"{first} 笔在前 0.60 秒未读到、到掉血行才读到。"
        f"前 0.35 秒有 {pre[.35]['same']} 笔具备至少一对可比较的同索引读数。"
        "这些是日志覆盖数，无法直接换算成命中率、预测漏判率或可防住的次数。",
        "",
        "## 分组依据",
        "",
        "只使用前台、单怪活动 600100 或 650002、目标 23、历战王标记 2 的 hunt 记录。"
        "相邻两行必须是同一启动、会话和目标，观测时差在 (0, 0.45] 秒内，"
        "并通过 roll_review.continuous 校验。跨段、失焦或上限变化时清空历史。"
        "净降至少 10 HP 或降到 0 才登记，允许相邻的力尽行切到 travel 或 quest_end。"
        "时刻列为 JSONL 的 elapsed，窗口和物理样本的时间使用 observed_at 与 body_attack_at。",
        "",
        "- 身体轨只看原生 body_contact 请求帧段。相邻两次血量读数的任一端落在该段整数帧内，"
        "或同动作同片段前向跨过该段，就算时间相交。分组不使用最近形状，避免把缺读预先剔除。",
        "- 延迟雷取 ground_events 中 14、16、29 的预告时间及其后 0.30 秒，"
        "并取 rey_wings 从原生帧插值的 SparkReady 子效果时段。雷炮取编号 18、碰撞 13 的发射读数，"
        "或 rey_shots.PROFILES 发射帧插值，向后保留 0.40 秒。近身放电单列 2/78、79 的 f33 后 0.30 秒。"
        "这些时段两端各放宽 0.10 秒，匹配掉血观测区间，未要求落点覆盖猎人。",
        "- 身体轨与其他时段或多种效果同时相交归为重合。单独的近身放电、未匹配和证据不足归为未知。"
        "未跨过发射帧、未导出轨迹或遗漏场地残留时可能低估重合。所有分组只说明时间关系。",
        "",
        "| 日志 | 身体轨 | 延迟雷 | 雷炮 | 重合 | 未知 | 合计 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for name, losses in [(key, z.losses) for key, z in reviews]+[("合计", all_losses)]:
        counts = Counter(x.group for x in losses)
        lines.append(f"| {name} | "+" | ".join(str(counts[g]) for g in GROUPS)+f" | {len(losses)} |")
    lines += examples(reviews)
    lines += [
        "", "## 掉血前的观测", "",
        "下表仅统计单独身体轨。每列按事件计数，各列可以重叠。窗口左闭右开，排除掉血行及窗口前采集的旧形状。"
        "有形状须为 enabled、有有效距离及完整身份、物理样本年龄不超过 0.12 秒。"
        "同请求要求匹配原生请求编号。2.5 米沿用 rey_wings 的近接观察值，"
        "距离来自猎人根节点上方一点到最近形状，不能代表完整受击体的距离。",
        "",
        "明确空读仅指 disabled、readable 大于零且启用数量为零。全无请求指窗口内所有行都是 "
        "no_activation 或 no_current_request。缺读包括过期、未观测、身份不全或窗口内无行。"
        "无请求和缺读都不能保证安全。历史 recent_distance 不作为当前形状。",
        "",
        "| 日志 | 秒 | 总笔数 | 连续覆盖 | 有形状 | 同请求 | ≤2.5m | 明确空读 | 全无请求 | 含缺读 | 同索引对 | 换索引对 | 掉血行才见 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for name, losses in [(key, z.losses) for key, z in reviews]+[("合计", all_losses)]:
        body = [x for x in losses if x.group == BODY]
        for s in WINDOWS:
            c = Counter()
            for loss in body:
                c.update(loss.window(s))
            keys = "complete live matched near empty idle unknown same switch first".split()
            lines.append(f"| {name} | {s:.2f} | {len(body)} | "+" | ".join(str(c[k]) for k in keys)+" |")
    lines += [
        "", "同索引对、换索引对要求连续两行各有一个非歧义样本，目标、资源、请求和激活序号相同，"
        "物理时差大于 0 且小于 0.30 秒。同索引还要求几何类型一致。换索引时不能直接拿两个距离相减求同一形状的速度。"
        "同索引对只表示输入满足差分条件，日志无法证明控制器实际计算了速度。",
        "",
        "| 请求 | 身体轨 | 前 0.60s 可见 | 首次读到距掉血的中位毫秒 | 掉血行才见 | 前 0.35s 同索引对 | 前 0.35s 换索引对 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for request in sorted({tuple(sorted(x.requests)) for x in physical}):
        group = [x for x in physical if tuple(sorted(x.requests)) == request]
        leads = [x.lead() for x in group if x.lead() is not None]
        ms = f"{median(leads)*1000:.0f}" if leads else "—"
        lines.append(f"| {','.join(map(str, request))} | {len(group)} | {len(leads)} | {ms} | "
                     f"{sum(x.window(.60)['first'] for x in group)} | "
                     f"{sum(x.window(.35)['same'] for x in group)} | {sum(x.window(.35)['switch'] for x in group)} |")
    lines += [
        "", "中位数只计此前已见同请求的事件。首见时间取 0.60 秒内第一条导出记录，"
        "受窗口截断和采样频率影响，不能视为真实可反应时长。", "",
        "## 原生身体轨道帧窗内的覆盖", "",
        "这里逐行核对，不要求发生掉血。限 hunt 阶段、目标距离 0 至 40 米，沿用 sensors.lua 的读取范围。"
        "仅计当前动作整数帧落入身体轨道区间的行，不计相邻行之间推断的跨越。"
        "同请求比例描述这些导出行的覆盖情况，无法反映两次导出之间的短暂碰撞，也不能解释实际防御是否及时。",
        "",
        "| 日志 | 轨内行 | 同请求形状 | 其他请求 | 明确空读 | 无请求 | 缺读 | 同请求比例 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    tracks = [(key, z.track_rows) for key, z in reviews]
    for name, counts in tracks+[("合计", sum((c for _, c in tracks), Counter()))]:
        n = sum(counts.values())
        ratio = f"{counts['live']/n:.1%}" if n else "—"
        values = [counts[k] for k in ("live", "other", "empty", "idle", "unknown")]
        lines.append(f"| {name} | {n} | "+" | ".join(map(str, values))+f" | {ratio} |")
    lines += [
        "",
        "## 全段可见形状", "",
        f"连续样本中共 {sum(pairs.values())} 对符合上述同索引或换索引的条件，其中 {pairs['switch']} 对换了最近索引。"
        "每行只导出最近一个形状的身份和距离，多形状表示这一行的启用总数大于 1。"
        "缺少其余形状的坐标、运动和真实命中对象，无法事后重算完整三维相交。此表包括 40 米以外的行，"
        "缺读可能来自距离门限。",
        "",
        "| 日志 | 有形状行 | 多形状行 | 明确空读行 | 无请求行 | 缺读行 | 同索引对 | 换索引对 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for name, z in reviews:
        values = [z.states[k] for k in ("live", "multi", "empty", "idle", "unknown")]
        lines.append(f"| {name} | "+" | ".join(map(str, values))+f" | {z.pairs['same']} | {z.pairs['switch']} |")
    for name, z in reviews:
        lines += [
            "", f"## {name}", "",
            "第一行号为前 0.60 秒内首条记录，末行号为掉血行。观测列使用 请求#索引 距离，问号表示歧义。"
            "前窗按时间排列同请求读数，毫秒相对掉血行，末列单列掉血行。效果列仅列每类一种时间证据。", "",
            "| 秒 / 行 | HP 净降 | 分组 | 动作与帧 | 请求和效果 | 前窗形状 | 掉血行 |",
            "| --- | ---: | --- | --- | --- | --- | --- |",
        ]
        for loss in z.losses:
            r = loss.row
            old = loss.prior[-1]
            t = r["observed_at"]
            drop = old["obs"]["health"]-r["obs"]["health"]
            note = [f"请求{i}" for i in sorted(loss.requests)]+[f"{k} {v}" for k,v in loss.evidence.items()]
            trajectory = [f"{(a['observed_at']-t)*1000:.0f} {readout(a)}" for a in loss.prior
                          if loss.matches(a) and t-a["obs"]["body_attack_at"] <= .60+EPS]
            if not trajectory and loss.requests:
                trajectory = ["全无请求" if loss.window(.60)["idle"] else "未见同请求"]
            lines.append(f"| {r['elapsed']:.3f} / L{loss.prior[0]['line']}–{r['line']} | {drop:.1f} | "
                         f"{loss.group} | {action(r['obs'])} {clip_name(r)} | {'、'.join(note) or '—'} | "
                         f"{' → '.join(trajectory) or '—'} | {readout(r)} |")
    lines += ["", "## 复算", "", "在项目根目录运行以下命令。输入日志应保留原始行号。", "",
              "    python -B -X utf8 calibration/hitbox_coverage.py "
              +" ".join(f"runs/{key}.jsonl" for key, _ in reviews), ""]
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", type=Path, nargs="+")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.output and args.output.resolve() in {p.resolve() for p in args.logs}:
        parser.error("output must differ from input logs")
    body, shells = body_tracks(), read_tracks()
    markdown = report([(p.stem, audit(samples(p), body, shells)) for p in args.logs])
    if args.output:
        args.output.write_text(markdown, encoding="utf-8")
    else:
        print(markdown, end="")
