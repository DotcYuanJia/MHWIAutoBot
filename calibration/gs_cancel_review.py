"""Offline Great Sword input, motion-transition and incoming-contact audit."""
import argparse
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass, field
import gzip
import json
from pathlib import Path
from statistics import median

if __package__:
    from .native.build_policy_timing import native_windows
    from .rey_wings import number
    from .roll_review import ROLL, continuous, samples, short, valid
    from .volume_review import kind
else:
    from native.build_policy_timing import native_windows
    from rey_wings import number
    from roll_review import ROLL, continuous, samples, short, valid
    from volume_review import kind


HERE = Path(__file__).resolve().parent
RUNS = ("20261212-175854-0c9c62", "20261212-191203-727f67", "20261212-194209-eeec02",
        "20261212-202708-95fea6", "20261212-205758-096685")
TRAINING = ("20261212-002753-2f0ddc", "20261212-003050-3319f3",
            "20261212-003517-b91011", "20261212-212124-e8a7e9")
ROUTES = {"guard": "格挡", "tackle": "肩撞", "dodge": "回避", "roll_attack": "滚中左键"}
DIRECT, VIA, OLD, INTERRUPTED, REPLACED, TIMEOUT, GAP = (
    "相邻转入", "经中转", "已在动作中", "受击中断", "另发输入", "超时未见", "截断")
LIMIT = .65
EPS = 1e-8


@dataclass
class Frame:
    line: int
    t: float
    elapsed: float
    actor: str
    bank: int
    clip: int
    frame: float
    command: str = ""
    guard: bool = False
    just: bool = False
    damage: bool = False
    hp: float = None
    contacts: tuple = ()
    pre: bool = None

    @classmethod
    def hunt(cls, row):
        o = row["obs"]
        cmd = (row.get("intent") or {}).get("action") if row.get("dispatch") == "sent" else ""
        actor = short(o.get("hunter_action_name"))
        return cls(row["line"], row["observed_at"], row["elapsed"], actor,
                   o.get("hunter_motion_bank_id"), o.get("hunter_motion_id"), o.get("hunter_action_frame"),
                   cmd, o.get("guard_active") is True, o.get("just_guard_action") is True,
                   bool(o.get("damage_action") or o.get("prone") or actor.startswith(("cDie", "cDamage"))),
                   o.get("health"), tuple(o.get("body_contacts") or ()),
                   o.get("cancel_pre_"+cmd) if cmd in ("dodge", "guard") else None)

    @classmethod
    def arena(cls, n, o):
        return cls(n, o["t"], o["t"], short(o["base_action"]), o.get("motion_bank_id"),
                   o.get("motion_id"), o.get("motion_frame"), guard=o.get("guard_active") is True)

    @property
    def route(self):
        if self.command == "attack" and self.actor in ROLL:
            return "roll_attack"
        if self.command in ("guard", "dodge", "tackle"):
            return self.command

    def matches(self, route):
        if route == "guard":
            return self.guard and (self.actor in ("cGuard", "cGuardStart", "cWpSpOn")
                                   or self.actor.startswith("cGuardReaction"))
        if route == "dodge":
            return self.actor in ROLL
        return route in ("tackle", "roll_attack") and self.actor == "cTackle"

    @property
    def pose(self):
        f = f"{self.frame:.1f}" if number(self.frame) else "?"
        return f"{self.actor} {self.bank}/{self.clip} f{f}"


@dataclass
class Attempt:
    source: Frame
    status: str
    previous: Frame = None
    seen: Frame = None
    middle: tuple = ()
    trial: str = ""
    missing_source: bool = False

    @property
    def delay(self):
        if self.status in (DIRECT, VIA):
            return round(1000*(self.seen.t-self.source.t))


def examine(frames, i):
    """The observation in a row predates its command, even if the command supersedes the last."""
    src = frames[i]
    route = src.route
    if (src.matches(route) or (route == "guard" and (src.guard or src.actor.startswith("cGuardReaction")
            or src.actor in ("cGuard", "cGuardStart", "cWpSpOn")))):
        return Attempt(src, OLD)
    middle = []
    prev = src
    for j in range(i+1, len(frames)):
        r = frames[j]
        if r.t-src.t > LIMIT+EPS:
            return Attempt(src, TIMEOUT, prev, middle=tuple(middle))
        if r.damage or r.hp == 0:
            return Attempt(src, INTERRUPTED, prev, r, tuple(middle))
        if r.matches(route):
            return Attempt(src, VIA if middle else DIRECT, prev, r, tuple(middle))
        if r.actor != prev.actor:
            middle.append(r.actor)
        if r.command:
            return Attempt(src, REPLACED, prev, r, tuple(middle))
        prev = r
    return Attempt(src, GAP, prev, middle=tuple(middle))


def segments(rows):
    """Never connect clocks across focus, quest, target, weapon or observed-time gaps."""
    part = []
    last = None
    for row in rows:
        now, wall = row.get("observed_at"), row.get("elapsed")
        o = row.get("obs") or {}
        timed = number(now) and number(wall)
        linked = timed and last and continuous(last, row)
        if linked:
            dt, dw = now-last["observed_at"], wall-last["elapsed"]
            linked = 0 < dt <= .45+EPS and 0 < dw <= .45+EPS and abs(dt-dw) <= .15+EPS
        terminal = (linked and o.get("health") == 0 and o.get("target_id") in (None, -1, 23)
                    and o.get("weapon_type") in (None, 0))
        active = (timed and valid(row) and row.get("phase") == "hunt" and o.get("weapon_type") == 0
                  and o.get("target_id") == 23 and o.get("target_legendary") == 2 and number(o.get("health"))
                  and bool(o.get("hunter_action_name")))
        if part and not (linked and (active or terminal)):
            yield part
            part = []
        if active or terminal:
            part.append(Frame.hunt(row))
        last = row if active and o["health"] > 0 else None
    if part:
        yield part


@dataclass
class Contact:
    line: int
    at: float
    elapsed: float
    labels: list
    before: Frame
    after: Frame
    response: str
    loss: float
    attempt: Attempt


def outcome(before, post):
    if not before or not post or not number(before.hp):
        return "缺读", None
    loss = max(0., before.hp-min(r.hp for r in post))
    first = post[0]
    reaction = next((r for r in post if r.actor.startswith("cGuardReaction")), None)
    if any(r.damage or r.hp == 0 for r in post):
        return "受击动作", loss
    if reaction and not before.actor.startswith("cGuardReaction"):
        if reaction.actor in ("cGuardReaction_Tech","cGuardReaction_TechMiddle") and reaction.just:
            return "新精防反应", loss
        return "新格挡反应", loss
    if (before.actor == first.actor == "cTackle" and before.bank == first.bank and before.clip == first.clip
            and number(before.frame) and number(first.frame)
            and first.frame >= before.frame):
        return "肩撞持续", loss
    return ("仅见掉血" if loss else "未定"), loss


def contacts(part, attempts):
    times = [f.t for f in part]
    seen = set()
    events = {}
    for r in part:
        for event in r.contacts:
            at = event.get("at")
            key = at, event.get("sequence"), event.get("id")
            if not number(at) or key in seen or not 0 <= r.t-at <= .55+EPS or at < times[0]:
                continue
            seen.add(key)
            # Concurrent shells may share one HP change. Preserve multiplicity, count once.
            if at in events:
                events[at].labels.append(kind(event))
                continue
            k = bisect_left(times, at)
            pre = part[k-1] if k and at-part[k-1].t <= .21+EPS else None
            post = part[k:bisect_right(times, at+.18+EPS)]
            state, loss = outcome(pre, post)
            latest = next((a for a in reversed(attempts) if 0 < at-a.source.t <= LIMIT+EPS), None)
            events[at] = Contact(r.line, at, r.elapsed+at-r.t, [kind(event)], pre, post[0] if post else None,
                                 state, loss, latest)
    return list(events.values())


@dataclass
class Review:
    attempts: list = field(default_factory=list)
    tackles: list = field(default_factory=list)
    contacts: list = field(default_factory=list)


def audit(rows):
    result = Review()
    for part in segments(rows):
        attempts = [examine(part, i) for i, r in enumerate(part) if r.route and r.hp > 0]
        result.attempts.extend(attempts)
        result.contacts.extend(contacts(part, attempts))
        for i in range(1, len(part)):
            if part[i].actor == "cTackle" and part[i-1].actor != "cTackle":
                last = next((part[k] for k in range(i-1, -1, -1) if part[k].command), None)
                result.tackles.append((part[i-1], part[i], last if last and part[i].t-last.t <= LIMIT else None))
    return result


def training(root, names=None):
    """Only use trial-bounded, tick- and time-aligned input records."""
    paths = [root/name/"inputs.json" for name in names] if names else sorted(root.glob("*/inputs.json"))
    for path in paths:
        events = json.loads(path.read_bytes())
        selected = []
        for i, e in enumerate(events):
            actor = short((e.get("before") or {}).get("base_action"))
            cmd = e.get("action")
            if e.get("event") == "input" and (
                    cmd in ("dodge", "guard", "tackle") or (cmd == "attack" and actor in ROLL)
                    or (cmd == "secondary" and actor in ("cSideSlash", "cStrongVerticalSlash", "cTackle"))):
                selected.append((i, e))
        if not selected:
            continue
        with gzip.open(path.parent/"frames.jsonl.gz", "rb") as stream:
            raw = [json.loads(b) for b in stream]
        ticks = {o["tick"]: i for i, o in enumerate(raw)}
        for i, e in selected:
            bound = events[i+1]
            a, b = e["before"], bound["before"]
            lo, hi = ticks[a["tick"]], ticks[b["tick"]]
            if not (lo < hi and bound["trial"] == e["trial"]
                    and bound["event"] in ("input", "end", "source_frame_not_observed")
                    and raw[lo]["t"] == a["t"] and raw[hi]["t"] == b["t"]
                    and raw[lo]["base_action"] == a["base_action"] and raw[lo]["motion_id"] == a["motion_id"]
                    and raw[lo].get("motion_frame") == a.get("motion_frame")):
                raise ValueError(f"{path} input {i+1}: unmatched training marker")
            rows = []
            for k in range(lo, hi+1):
                o = raw[k]
                if (o.get("foreground") is False or not o.get("player_ready") or not o.get("in_training")
                        or o.get("loading") or o.get("weapon_type") != 0
                        or (k > lo and (o["tick"] != raw[k-1]["tick"]+1 or not 0 < o["t"]-raw[k-1]["t"] <= .05))):
                    raise ValueError(f"{path} line {k+1}: discontinuous training interval")
                rows.append(Frame.arena(k+1, o))
            rows[0].command = e["action"]
            attempt = examine(rows, 0)
            if e["action"] == "secondary":
                # A right-click may branch to either a slash or a tackle. Preserve what actually happened.
                for j, r in enumerate(rows[1:], 1):
                    if r.t-rows[0].t > LIMIT+EPS:
                        break
                    if r.actor != rows[0].actor:
                        attempt = Attempt(rows[0], DIRECT, rows[j-1], r)
                        break
            attempt.trial = e["trial"]
            attempt.missing_source = bound["event"] == "source_frame_not_observed"
            yield path.parent.name, i+1, e.get("duration"), attempt


def details(a):
    if a.delay is None:
        if a.status == REPLACED:
            return f"L{a.seen.line} {a.seen.command}"
        if a.status == INTERRUPTED:
            return f"L{a.seen.line} {a.seen.pose}"
        return ("另见 "+" → ".join(a.middle) if a.middle else "—")+("（未触发后续输入）" if a.missing_source else "")
    path = " → ".join(a.middle[:-1])
    path = path+" → " if path else ""
    return f"{path}L{a.previous.line} {a.previous.pose} → L{a.seen.line} {a.seen.pose}（{a.delay}ms）"


def interval(values, digits=1):
    v = [x for x in values if number(x)]
    if not v:
        return "—"
    if min(v) == max(v):
        return f"{min(v):.{digits}f}"
    return f"{min(v):.{digits}f}–{max(v):.{digits}f}"


def latency(attempts):
    values = sorted(a.delay for a in attempts if a.status == DIRECT)
    if not values:
        return "—"
    return f"{median(values):g} / {values[(9*len(values)-1)//10]}"


def candidate_table(attempts, path=HERE/"native"/"motion.json"):
    """Compare pre-input and execution phases without inferring unavailable routes."""
    if not attempts:
        return []
    bank = next(b for b in json.loads(path.read_bytes())["banks"] if b["id"] == 20)
    motions = {m["id"]: native_windows(m) for m in bank["motions"]}
    grouped = defaultdict(list)
    for _, a in attempts:
        src = a.source
        if src.bank == 20 and src.clip in (60, 61, 62, 213, 214, 217, 218, 237, 248, 319, 540):
            grouped[(src.clip, src.route)].append(a)
    lines = ["## 输入时机与原生帧窗", "",
             "从 calibration/native/motion.json 读取武器库 20 的 Wp00Cancel 轨道。"
             "仅比较表中这些片段和输入，滚中左键对照肩撞轨。格内为相邻转入数 / 派发数，"
             "不计派发时已在同一类动作中的样本。候选预输入起点、动作起点和末帧来自 native_windows，"
             "遇到覆盖轨、无匹配或顺序不明时留空。起点相同表示没有单独的预输入段。"
             "长按可跨过起点，预输入段内的派发也可能在后续帧才执行。", "",
             "| 片段 | 输入 | 预输入 / 动作 / 末帧 | 预输入前 | 预输入段 | 动作段 | 段后 |",
             "| --- | --- | --- | ---: | ---: | ---: | ---: |"]
    for (clip, route), cases in sorted(grouped.items()):
        candidate = motions.get(clip, {}).get("tackle" if route == "roll_attack" else route)
        if not candidate:
            lines.append(f"| 20/{clip} | {ROUTES[route]} | 未知 | — | — | — | — |")
            continue
        pre, first, last = candidate
        samples_by_phase = [[], [], [], []]
        for a in cases:
            f = a.source.frame
            if a.status != OLD and number(f):
                phase = 0 if f < pre else 1 if f < first else 2 if f <= last else 3
                samples_by_phase[phase].append(a.status == DIRECT)
        if any(samples_by_phase):
            cells = [f"{sum(items)}/{len(items)}" if items else "—" for items in samples_by_phase]
            lines.append(f"| 20/{clip} | {ROUTES[route]} | {pre:g} / {first:g} / {last:g} | "
                         +" | ".join(cells)+" |")
    return lines


def contact_command(c):
    """Show temporal proximity without allocating a receipt to a later response."""
    a = c.attempt
    if not a:
        return "—"
    text = f"L{a.source.line} {ROUTES[a.source.route]} 前{(c.at-a.source.t)*1000:.0f}ms"
    if a.status == OLD:
        return text+"（旧动作）"
    if not a.seen or a.seen.t >= c.at:
        return text+"（未先见响应）"
    if a.delay is not None:
        return text+f"（L{a.seen.line} {a.seen.actor}）"
    return text+f"（{a.status}）"


def summary(attempts, data):
    lines = [
        "## 狩猎输入与动作回读", "",
        "每次只从 dispatch=sent 那一行向后找 650 毫秒。派发行的动作属于输入前，"
        "后续行先检查动作再读新输入。遇到任何新派发（含移动）、受击、力尽、时钟或前台中断即停止。"
        "旧格挡、旧回避和旧肩撞均不当成新响应。滚中左键是翻滚期间派发 attack 的独立样本，"
        "只核对是否转入肩撞，无法据此确定控制器当初是否希望肩撞。", "",
        "相邻转入表示采样中没看到其他动作名。经中转表示先出现其他动作。两者均不能排除采样间隙的短暂动作。"
        "格挡须有 guard_active 且动作为 cGuard、cGuardStart、cWpSpOn 或格挡反应，"
        "回避限实际翻滚或飞扑动作，肩撞限 cTackle。未见响应和另发输入都不能证明游戏拒绝了原输入。", "",
        "| 输入 | 已派发 | 相邻转入 | 经中转 | 已在动作中 | 受击中断 | 另发输入 | 超时未见 | 截断 | 相邻延迟中位 / P90 ms |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for route, label in ROUTES.items():
        group = [a for _, a in attempts if a.source.route == route]
        counts = Counter(a.status for a in group)
        cols = (DIRECT, VIA, OLD, INTERRUPTED, REPLACED, TIMEOUT, GAP)
        lines.append(f"| {label} | {len(group)} | "+" | ".join(str(counts[k]) for k in cols)+f" | {latency(group)} |")
    lines += [
        "", "## 肩撞从哪里来", "",
        "另从实际动作逆查每个新 cTackle 的上一条采样，包含输入链被其他指令打断的情况。"
        "末次派发只列 650 毫秒内最近一条指令。观察到某条转换不能证明所有其他转换不可用。", "",
        "| 先前动作 | 肩撞片段 | 相邻转换 | 上一采样帧范围 | 末次派发 |",
        "| --- | --- | ---: | --- | --- |",
    ]
    groups = defaultdict(list)
    for _, z in data:
        for prior, current, last in z.tackles:
            groups[(prior.actor, current.bank, current.clip)].append((prior, last))
    for (actor, bank, clip), cases in sorted(groups.items()):
        commands = Counter(last.command if last else "无" for _, last in cases)
        text = "、".join(f"{k} ×{n}" for k, n in commands.items())
        lines.append(f"| {actor} | {bank}/{clip} | {len(cases)} | {interval(x.frame for x,_ in cases)} | {text} |")
    lines += [
        "", "## 分动作和片段复核", "",
        "各行按输入前的动作名和动作片段分开。帧范围只列相邻转入样本的最小值和最大值，"
        "两端之间可能有失败或未测试的帧。末帧为首次回读前的上一条采样。"
        "预取消一栏按真 / 假 / 未导出统计输入前的 cancel_pre_guard 或 cancel_pre_dodge。"
        "这两个标志不直接表示格挡已生效或翻滚已经开始。", "",
        "| 输入 | 源动作和片段 | 总数 | 相邻转入 | 预取消 真/假/缺 | 派发帧 | 转入前末帧 | 中位 / P90 ms | 例证（日志尾码 行） |",
        "| --- | --- | ---: | ---: | --- | --- | --- | ---: | --- |",
    ]
    sources = defaultdict(list)
    for name, a in attempts:
        f = a.source
        sources[(f.route, f.actor, f.bank, f.clip)].append((name, a))
    for (route, actor, bank, clip), cases in sorted(sources.items(), key=lambda item: str(item[0])):
        flags = Counter(a.source.pre for _, a in cases)
        accepted = [a for _, a in cases if a.status == DIRECT]
        name, example = min(cases, key=lambda pair: (pair[1].status != DIRECT, pair[1].source.frame or 0))
        ref = f"{name[-6:]} L{example.source.line}"
        if accepted:
            ref += f" → L{example.seen.line} {example.seen.actor}"
        else:
            ref += " "+example.status
        lines.append(f"| {ROUTES[route]} | {actor} {bank}/{clip} | {len(cases)} | {len(accepted)} | "
                     f"{flags[True]}/{flags[False]}/{flags[None]} | {interval(a.source.frame for a in accepted)} | "
                     f"{interval(a.previous.frame for a in accepted)} | {latency(accepted)} | {ref} |")
    return lines


def report(data, trials, verbose=False):
    trials = list(trials)
    attempts = [(name, a) for name, z in data for a in z.attempts]
    events = [c for _, z in data for c in z.contacts]
    counts = Counter(c.response for c in events)
    roll = [c for c in events if c.before and c.before.actor in ROLL]
    starts = [before for _, z in data for before, _, _ in z.tackles]
    charge_count = sum(f.actor in ("cCharge", "cStrongCharge", "cSpiritCharge") for f in starts)
    roll_count = sum(f.actor in ROLL for f in starts)
    lines = [
        "# 大剑取消与接触实战核对", "",
        f"狩猎中共观察到 {len(starts)} 次新肩撞，上一拍有 {charge_count} 次在蓄力、"
        f"{roll_count} 次在回避、{len(starts)-charge_count-roll_count} 次在其他动作。"
        "这只说明实际记录的相邻动作，不能据此排除游戏中其他合法派生。",
        "",
        "## 训练场逐帧记录", "",
        "读取 calibration/runs 下的 inputs.json 与 frames.jsonl.gz。输入序号、解压后的原始行号从 1 开始。"
        "按训练会话、试验名、tick、游戏时间、动作和片段校对，要求同一试验内逐 tick 连续、"
        "间隔不超过 50 毫秒、训练中且角色可操作。训练帧没有前台字段，无法单独验证窗口焦点。"
        "下表为 650 毫秒内或后续输入及试验边界前的回读。右键派生直接列出首个新动作，"
        "不会把其他斩击当成肩撞。未等到源动作的结束标记仅用作边界，不计做一次输入。"
        "试验名描述预期，方向和动作都按实际回读判定。", "",
        "| 会话 / 输入序号 / 试验名 | 按键动作和持键秒数 | 派发前采样 | 结果 | 转入前末帧 → 新动作及延迟 |",
        "| --- | --- | --- | --- | --- |",
    ]
    for name, i, held, a in trials:
        label = ROUTES.get(a.source.route, "右键派生")
        lines.append(f"| {name} / {i} / {a.trial} | {label} {held:g}s | L{a.source.line} {a.source.pose} | "
                     f"{a.status} | {details(a)} |")
    lines += [
        "", "## 狩猎样本口径", "",
        "只用前台、未加载、单怪活动 600100 或 650002、目标 23、历战王标记 2、武器编号 0 的 hunt 样本。"
        "前后 boot、session 和目标唯一编号须一致，相邻 elapsed 与 observed_at 都要递增且不超过 450 毫秒，"
        "二者的增量差不超过 150 毫秒。目标消失时仅保留 roll_review.continuous 接受的紧邻明确力尽。"
        "时间列为 elapsed，延迟从派发行的 observed_at 算到首次回读。"
        "训练场使用相同的游戏时钟 t。这些时间包含轮询和采样等待，无法还原按键到实际生效的精确帧。", "",
    ]
    lines += summary(attempts, data)
    lines += [""]+candidate_table(attempts)
    lines += [
        "", "## 接触时动作和保护结果", "",
        "按会话内目标、回调时间、序号与 ID 去重。同一时刻多颗碰撞体合并为一次观察，"
        "不同回调仍可能共用一次血量变化。回调前 210 毫秒以内取最后一条，回调后 180 毫秒以内取动作与最低 HP。"
        "精防要求新出现 cGuardReaction_Tech 或 cGuardReaction_TechMiddle 且 just_guard_action 为真。"
        "肩撞持续要求前后 cTackle 为同片段、帧未回退且短窗内未见受击动作。"
        "这能证明动作延续，无法量出减伤倍率。球体名称根据 volume_review.kind 的半径归类，属于候选。", "",
        f"{sum(len(c.labels) for c in events)} 个回调合并为 {len(events)} 组。新精防反应 {counts['新精防反应']} 组，"
        f"其他新格挡反应 {counts['新格挡反应']} 组，肩撞持续 {counts['肩撞持续']} 组。"
        f"接触前末条为回避的 {len(roll)} 组中，{sum(c.response=='受击动作' for c in roll)} 组见受击动作。"
        "避开碰撞的翻滚可能完全没有回调，不能用这个子集估计总体闪避成功率。", "",
        "| 日志 | 格挡输入 | 肩撞输入 | 回避输入 | 滚中左键 | 新肩撞 | 回调 / 时刻 | 新精防 | 其他格挡 | 肩撞持续 | 受击动作 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for name, z in data:
        actions = Counter(a.source.route for a in z.attempts)
        results = Counter(c.response for c in z.contacts)
        detail = " | ".join(str(results[k]) if z.contacts else "—" for k in ("新精防反应", "新格挡反应", "肩撞持续", "受击动作"))
        n = f"{sum(len(c.labels) for c in z.contacts)} / {len(z.contacts)}" if z.contacts else "未见回调"
        lines.append(f"| {name} | "+" | ".join(str(actions[k]) for k in ROUTES)+f" | {len(z.tackles)} | {n} | {detail} |")
    lines += ["", "### 格挡反应与接触时间", "",
              "仅列回调前最近一次相关输入为格挡、已在回调前读到新格挡动作且上一采样仍处于格挡的组。"
              "提前量从派发前采样算起。这是已出现格挡反应的时间分布，不能用作精防的硬边界。", "",
              "| 新反应 | 组数 | 提前毫秒范围 | 提前毫秒中位数 | 接触前末帧 | HP 下降范围 |",
              "| --- | ---: | --- | ---: | --- | --- |"]
    for status in ("新精防反应", "新格挡反应"):
        cases = [c for c in events if c.response == status and c.attempt and c.attempt.source.route == "guard"
                 and c.attempt.delay is not None and c.attempt.seen.t < c.at
                 and c.before and c.before.matches("guard")]
        if cases:
            lead = [round((c.at-c.attempt.source.t)*1000) for c in cases]
            lines.append(f"| {status} | {len(cases)} | {interval(lead,0)} | {median(lead):g} | "
                         f"{interval(c.before.frame for c in cases)} | {interval(c.loss for c in cases)} |")
    for name, z in data:
        if not z.contacts:
            continue
        lines += [
            "", f"### {name} 接触明细", "",
            "输入列只列前 650 毫秒内最近的一条相关派发。相邻关系不表示指令造成或阻止了伤害。"
            "动作列分别列回调前末帧和回调后首帧，结果列核对整个短窗。", "",
            "| 回调秒 / 导出行 | 类别 | 近端输入 | 接触前 → 接触后 | 短窗结果 | HP 下降 |",
            "| --- | --- | --- | --- | --- | ---: |",
        ]
        for c in z.contacts:
            loss = f"{c.loss:.1f}" if number(c.loss) else "—"
            poses = " → ".join(f"L{f.line} {f.pose}" if f else "缺读" for f in (c.before, c.after))
            lines.append(f"| {c.elapsed:.3f} / L{c.line} | {'、'.join(c.labels)} | {contact_command(c)} | "
                         f"{poses} | {c.response} | {loss} |")
    lines += ["", "## 输入明细", ""]
    if not verbose:
        lines += ["默认展开攻击、蓄力和肩撞中的输入、所有滚中左键、格挡输入与经中转样本。"
                  "其他移动和回避输入已纳入上方统计，使用 --all 展开。", ""]
    for name, z in data:
        lines += [f"### {name}", "",
                  "| 秒 / 行 | 输入 | 源动作 | 判断 | 前后动作或中断位置 |", "| --- | --- | --- | --- | --- |"]
        for a in z.attempts:
            f = a.source
            if (not verbose and f.route == "dodge" and a.status != VIA and
                    not any(k in f.actor for k in ("Slash", "Tackle", "Charge"))):
                continue
            lines.append(f"| {f.elapsed:.3f} / L{f.line} | {ROUTES[f.route]} | {f.pose} | {a.status} | {details(a)} |")
    sessions = sorted({t[0] for t in trials})
    logs = " ".join(f"runs/{name}.jsonl" for name, _ in data)
    flags = (" --sessions "+" ".join(sessions) if sessions else "")+(" --all" if verbose else "")
    lines += ["", "## 复算", "", "在项目根目录运行以下命令。", "",
              f"    python -B -X utf8 calibration/gs_cancel_review.py {logs}{flags}", ""]
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="*", type=Path, default=[HERE.parent/"runs"/f"{s}.jsonl" for s in RUNS])
    parser.add_argument("--training", type=Path, default=HERE/"runs")
    parser.add_argument("--sessions", nargs="+", default=TRAINING,
                        help="Training folder names to replay in the report")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.output and (args.output.suffix.lower() != ".md" or args.output.resolve() in {p.resolve() for p in args.logs}):
        parser.error("output must be a separate Markdown file")
    result = report([(p.stem, audit(samples(p))) for p in args.logs], training(args.training, args.sessions), args.all)
    if args.output:
        args.output.write_text(result, encoding="utf-8")
    else:
        print(result, end="")
