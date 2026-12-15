"""Offline, same-target pressure audit for quest 600100. No game input."""
import argparse
from collections import Counter
from dataclasses import dataclass
from math import sqrt
from pathlib import Path
from statistics import median

if __package__:
    from .decision_review import INPUTS, val, valid
    from .roll_review import samples, short
else:
    from decision_review import INPUTS, val, valid
    from roll_review import samples, short


RUNS = ("0c9c62", "727f67", "eeec02", "95fea6", "096685", "f06b5a")
MOBILE = set(("cIdle cIdleTurn cRun cRunStop cMove cMoveStop cDash cDashStop "
              "cAttackToWalk cAttackToWalkLater cWalk cWalkStop cAimIdle cAimWalk "
              "cAimWalkStop cDodgeToRun cDodgeToDash").split())
TECH = "cGuardReaction_Tech"
COMMANDS = INPUTS | {"tackle"}
EPS = 1e-6
# Match the action as well as the bank and clip. The bounds select
# observations, not invulnerability frames or commitments to attack.
BANDS = (
    ("翼刃", "cBladeSwing cBladeSwingFly cBladeSwingFromGlide", 2, (96, 99), 125, 255),
    ("双扫二段", "cToSlashRightDoubleSecond cToSlashLeftDoubleSecond", 2, (86, 87), 207, 287),
    ("雷炮", "cToRailgunAttack", 50, (163, 164, 165, 166), 140, 330),
    ("飞雷炮", "cToRailgunFly", 2, (64, 65), 44, 208),
    ("后跳炮", "cToRailgunBackStepAttack", 2, (248, 249), 35, 210),
    ("尾砸", "cTailSlam", 2, (256, 257), 154, 200),
    ("翼钩", "cHook cHookLeftWing cHookRightWing", 2, (225, 226), 47, 82),
    ("转身咬", "cTurningBite", 2, (128, 129), 35, 95),
    ("翼砸前摇", "cBladeSlam", 50, (315, 316), 0, 75),
    ("翼砸后段", "cBladeSlam", 2, (301, 302), 32, 100),
    ("滑翔转向", "cToBladeGlideFromGroundToGroundAttack", 2, (153, 154), 20, 65),
    ("龙吼后段", "cRoar", 4, (1,), 123, 195),
    ("短吼", "cRoarShort", 4, (63, 64), 35, 150),
)


def band(key, frame):
    move, bank, clip = key
    for label, actions, b, ids, lo, hi in BANDS:
        if bank == b and clip in ids and move in actions.split() and lo <= frame <= hi:
            if label == "双扫二段" and (clip == 86) != ("Right" in move):
                continue
            return label


def distance(o):
    """Closest same-sample part within sword height. Facing is checked separately."""
    if (o.get("aim_candidate_uid") != o.get("target_unique_index")
            or not val(o.get("aim_age")) or not 0 <= o["aim_age"] <= .18):
        return None
    best = None
    for p in o.get("aim_candidates") or ():
        d, y, a = (p.get(k) for k in ("distance", "height", "age"))
        if (not all(map(val, (d, y, a, p.get("bearing_deg"))))
                or not 0 <= a <= .18 or not -1 <= y <= 3.7 or d < abs(y)):
            continue
        flat = sqrt(d*d - y*y)
        if flat <= 8 and (best is None or flat < best):
            best = flat
    return best


@dataclass
class Frame:
    line: int
    t: float
    elapsed: float
    sequence: int
    identity: tuple
    monster: tuple
    frame: float
    hunter: str
    motion: tuple
    hf: float
    hp: float
    hits: int
    damage: float
    hit_at: float
    hit_move: str
    feedback: bool
    contacts: tuple
    cmd: str
    near: float
    ready: bool
    free: bool
    drawn: bool
    aim: str
    warning: bool

    @classmethod
    def get(cls, r):
        if (not valid(r) or r.get("phase") != "hunt" or not r.get("boot") or not r.get("session")
                or str((r.get("quest") or {}).get("asset_id")) not in ("600100","650002")
                or not all(val(r.get(k)) for k in ("sequence", "elapsed", "observed_at", "line"))):
            return None
        o = r["obs"]
        if (o.get("target_profile") != "rey_dau" or o.get("target_id") != 23
                or o.get("target_legendary") != 2 or o.get("weapon_type") != 0
                or not o.get("target_object_address") or not o.get("action_name")
                or not o.get("hunter_action_name") or not all(val(o.get(k)) for k in (
                    "action_frame", "motion_bank_id", "motion_id", "hunter_action_frame",
                    "hunter_motion_bank_id", "hunter_motion_id"))):
            return None
        who = (r["boot"], r["session"], o["target_unique_index"], o["target_object_address"])
        hunter = short(o["hunter_action_name"])
        key = (short(o["action_name"]), o["motion_bank_id"], o["motion_id"])
        di = o.get("body_attack_diag") or {}
        cmd = (r.get("intent") or {}).get("action") if r.get("dispatch") == "sent" else None
        near = distance(o)
        warning = bool((o.get("body_attack_shapes") or 0) > 0 or di.get("error")
                       or (o.get("hit_forecast") or {}).get("eta") is not None
                       or (o.get("threat_timeline") or {}).get("phase")
                       or (o.get("enemy_intent") or {}).get("change_requested")
                       or any(o.get(k) for k in ("ground_events", "ground_escape", "storm", "beam_risk",
                                                "rail_point", "rail_escape", "rey_spark_frame")))
        free = (near is not None and o.get("in_combat") is True and o.get("move_action_enabled") is True
                and hunter in MOBILE and (o.get("health_ratio") or 0) >= .45
                and (o.get("stamina_ratio") or 0) >= .20 and not any(o.get(k) for k in (
                    "mounted", "damage_action", "prone", "item_pending", "wakeup", "guard_active")))
        return cls(r["line"], r["observed_at"], r["elapsed"], r["sequence"], who, key, o["action_frame"],
                   hunter, (o["hunter_motion_bank_id"], o["hunter_motion_id"]), o["hunter_action_frame"],
                   o["health"], o["hit_count"], o["hit_damage"], o.get("last_hit_time"),
                   short(o.get("last_hit_action")), di.get("feedback") is True and not di.get("feedback_error"),
                   tuple(e["at"] for e in o.get("body_contacts") or () if val(e.get("at"))),
                   cmd, near, (o.get("aim_decision") or {}).get("ready"), free,
                   o.get("drawn"), o.get("aim_kind"), warning)


def continuous(a, b):
    dt, de = b.t - a.t, b.elapsed - a.elapsed
    dn, dd = b.hits - a.hits, b.damage - a.damage
    return (a.identity == b.identity and b.line == a.line+1 and b.sequence > a.sequence
            and 0 < dt <= .25+EPS and 0 < de <= .25+EPS and abs(dt-de) <= .085+EPS
            and ((dn == 0 and dd == 0) or (dn > 0 and dd > 0)))


def segments(rows):
    block = []
    for row in rows:
        f = Frame.get(row)
        if block and (not f or not continuous(block[-1], f)):
            yield block
            block = []
        if f:
            block.append(f)
    if block:
        yield block


def changed(a, b):
    return a.monster != b.monster or b.frame + 6 < a.frame


def waiting_end(block, start, seen):
    """Measure continuous, noncommitted positioning, never a promise of safety."""
    a = block[start]
    if a.t-block[0].t < .25-EPS:
        return None
    for j in range(start-1, -1, -1):
        if a.t-block[j].t > .25+EPS:
            break
        if block[j].cmd in COMMANDS:
            return None
    last = a
    for b in seen:
        if (changed(last, b) or not b.free or b.warning or b.hits != a.hits
                or b.cmd not in (None, "approach", "turn", "strafe", "sprint")):
            break
        last = b
    return last if last.t-a.t >= .25-EPS else None


def measure(block, start, horizon):
    """One observation per eligible clip. No padding incomplete follow-up."""
    a = block[start]
    end = start
    while end < len(block) and block[end].t-a.t < horizon-EPS:
        end += 1
    if end == len(block):
        return None
    ahead = block[start:end+1]
    past = next((block[i-1].monster for i in range(start, 0, -1)
                 if changed(block[i-1], block[i])), None)
    seen = [x for x in ahead if x.t-a.t <= horizon+EPS]
    after = next((y for x, y in zip(seen, seen[1:]) if changed(x, y)), None)
    dropped = sum(max(0, x.hp-y.hp) for x, y in zip(seen, seen[1:]))
    contact = {t for x in ahead for t in x.contacts if a.t < t <= a.t+horizon+EPS}
    first = next((x for x in ahead if x.hits > a.hits), None)
    # Multiple callbacks between samples have only one last_hit_time.
    # Their earliest time and first damage cannot be identified.
    delay = None
    if (first and first.hits == a.hits+1 and val(first.hit_at)
            and a.t < first.hit_at <= min(a.t+horizon, first.t+.05)+EPS):
        delay = first.hit_at-a.t
    return dict(at=a, prior=past, after=after.monster if after else None, wait=waiting_end(block, start, seen),
                branch=after.t-a.t if after else None,
                send=next((x.t-a.t for x in seen if x.cmd in COMMANDS), None),
                drop=dropped, feedback=all(x.feedback for x in ahead), contact=len(contact),
                hit=delay, move=first.hit_move if delay else None,
                amount=first.damage-a.damage if delay else None,
                total=seen[-1].damage-a.damage)

def source(a):
    if a.hunter == TECH and a.motion == (20, 129):
        return "精防"
    if a.hunter == "cAttackToWalk":
        return "收招"
    if a.hunter in ("cRun", "cDash") and a.drawn is False:
        return "收刀跑"
    if a.hunter in ("cMove", "cMoveStop") and a.drawn is True:
        return "拔刀步行"
    if (a.drawn is True and a.motion[0] == 20 and a.motion[1] in (60, 61, 62)
            and a.hunter in ("cDodge", "cDodgeFront", "cDodgeLeft", "cDodgeRight")):
        return "前侧滚"


def turn_stalls(block):
    """Keep consecutive turns on a looping knockdown together."""
    turns = []
    for f in block + [None]:
        if turns and (not f or not f.free or f.ready is not False or f.monster != turns[0].monster
                      or f.cmd not in (None, "turn") or f.t-turns[-1].t > .32+EPS):
            if len(turns) >= 3 and turns[-1].t-turns[0].t >= .30-EPS:
                yield turns
            turns = []
        if f and f.free and f.ready is False and f.cmd == "turn":
            turns.append(f)


def audit(rows):
    windows, inputs, turns = [], [], []
    excluded = Counter()
    for block in segments(rows):
        turns.extend(turn_stalls(block))
        taken = sent = False
        for i, a in enumerate(block):
            prev = block[i-1] if i else None
            if not prev or changed(prev, a):
                taken = False
            if not prev or prev.hunter != a.hunter or prev.motion != a.motion or a.hf+6 < prev.hf:
                sent = False
            if a.free and not taken:
                label = band(a.monster, a.frame)
                if label:
                    taken = True
                    event = measure(block, i, 2.)
                    if event:
                        windows.append(dict(event, label=label))
                    else:
                        excluded["window"] += 1
            label = source(a)
            if not sent and a.cmd == "attack" and label:
                sent = True
                if a.near is None or a.ready is not True:
                    continue
                event = measure(block, i, 2.5)
                if not event:
                    excluded["input"] += 1
                    continue
                retries, nxt = [], None
                prev_action = next((block[j].hunter for j in range(i-1, -1, -1)
                                    if block[j].hunter != a.hunter), "?")
                for j in range(i+1, len(block)):
                    b = block[j]
                    if b.t-a.t > 2.5+EPS:
                        break
                    if b.hunter != a.hunter or b.motion != a.motion or b.hf+6 < block[j-1].hf:
                        nxt = b
                        break
                    if b.cmd == "attack":
                        retries.append(b)
                inputs.append(dict(event, label=label, retries=retries, nxt=nxt, prev_action=prev_action))
    return windows, inputs, turns, excluded


def mid(numbers):
    xs = [n for n in numbers if n is not None]
    return f"{median(xs):.2f}" if xs else "—"


def clip(key):
    return f"{key[1]}/{key[2]}" if key else "?"


def branches(events, field):
    counts = Counter(clip(e[field]) for e in events)
    return "、".join(f"{k}×{n}" for k, n in counts.most_common(3)) or "—"


def table(windows, inputs, stalls, excluded, names):
    report = ["# 历战王煌雷龙 · 近身反击机会", "",
        "样本按任务 600100 或 650002、煌雷龙历战王、大剑、前台、同一会话和目标实例筛选。"
        "日志顺序为 " + "、".join(names) + "。离线复盘不改写策略。",
        "",
        "## 普通攻击从哪里发出", "",
        "只记每段猎人动作与片段内第一条已派发的普通攻击，要求决策记录标记为可达，且 8 米内有新鲜部位。"
        "补发归入同一段。观察 2.5 秒，首中是派发后首次能单独定位的己方伤害回调。"
        "每列只描述时间先后，不能把下一招的伤害算作本次输入造成的伤害。",
        "",
        "| 猎人状态 | 段数 | 首个后继动作，最多三种 | 1.25 秒内首中 | 2.5 秒内首中 | 首中中位秒 | 首中伤害中位 | 掉血段 |",
        "| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |"]
    for label in ("收刀跑", "拔刀步行", "收招", "精防", "前侧滚"):
        g = [e for e in inputs if e["label"] == label]
        starts = Counter(e["nxt"].hunter if e["nxt"] else "?" for e in g)
        moves = "、".join(f"{k}×{n}" for k, n in starts.most_common(3))
        hits = [e["hit"] for e in g if e["hit"] is not None]
        report.append(f"| {label} | {len(g)} | {moves} | {sum(t <= 1.25 for t in hits)} | {len(hits)} | "
                      f"{mid(hits)} | {mid(e['amount'] for e in g)} | {sum(e['drop'] >= 1 for e in g)} |")
    report += ["", "### 收招时的连段分支", "",
        "同为 `cAttackToWalk`，用上一个不同的猎人动作区分普通攻击的后继。"
        "若前招是强蓄力斩，先核对是否有完成真蓄力的时间。", "",
        "| 片段 | 猎人前招 | 例 | 首个后继动作 | 首中中位秒 | 1.25 秒内首中 | 2.5 秒内首中 |",
        "| --- | --- | ---: | --- | ---: | ---: | ---: |"]
    exits = [e for e in inputs if e["label"] == "收招"]
    for key, prior in sorted({(e["at"].motion, e["prev_action"]) for e in exits}):
        g = [e for e in exits if e["at"].motion == key and e["prev_action"] == prior]
        starts = Counter(e["nxt"].hunter if e["nxt"] else "?" for e in g)
        moves = "、".join(f"{k}×{n}" for k, n in starts.most_common())
        hits = [e["hit"] for e in g if e["hit"] is not None]
        report.append(f"| {key[0]}/{key[1]} | {prior} | {len(g)} | {moves} | "
                      f"{mid(hits)} | {sum(t <= 1.25 for t in hits)} | {len(hits)} |")
    rolls = [e for e in inputs if e["label"] == "前侧滚"]
    report += ["", "### 翻滚时按普通攻击", "",
        "只统计已拔刀的 20/60、61、62，按肩撞预输入 f15 分组，不套用到后滚或收刀状态。"
        "优先看肩撞实际动作与命中，随后两秒多是否掉血还受下一招和地形影响。", "",
        "| 发令条件 | 例 | 无补发转肩撞 | 首中是肩撞 | 肩撞首中中位秒 | 2.5 秒内 HP 降低 ≥1 |",
        "| --- | ---: | ---: | ---: | ---: | ---: |"]
    early = [e for e in rolls if e["at"].hf < 15]
    late = [e for e in rolls if e["at"].hf >= 15]
    for label, g in (("f<15", early), ("f≥15", late), ("其中翼刃 2/96、99", [
            e for e in late if e["at"].monster[1:] in ((2, 96), (2, 99))]),
            ("其中翼钩 2/225、226", [e for e in late if e["at"].monster[1:] in ((2, 225), (2, 226))])):
        direct = [e for e in g if not e["retries"] and e["nxt"] and e["nxt"].hunter == "cTackle"]
        hits = [e["hit"] for e in direct if e["move"] == "cTackle"]
        report.append(f"| {label} | {len(g)} | {len(direct)} | {len(hits)} | {mid(hits)} | "
                      f"{sum(e['drop'] >= 1 for e in g)} |")
    tech = [e for e in inputs if e["label"] == "精防"]
    report += ["", "### 精防后的预输入", "",
        "原始动作表 `calibration/native/motion.json` 的 20/129 `Wp00Cancel` 在 f10 开启 "
        "`_Pre_CHARGE`，f24 开启 `_CHARGE`，均至 f90。20/131 的对应值为 f16、f48、f109，"
        "下表仅取 20/129 的 `cGuardReaction_Tech`。日志的动作帧来自发令前采样，不能据此把 f9 当成固定开放帧。", "",
        "| 发令帧 | 首发段 | 同动作补发段 | 无补发且 0.6 秒内进入 cCharge | 入蓄力中位秒，含补发 | 首中中位秒 |",
        "| --- | ---: | ---: | ---: | ---: | ---: |"]
    for lo, hi, text in ((0, 8.8, "<8.8"), (8.8, 11, "8.8–<11"), (11, 90, "11–<90")):
        g = [e for e in tech if lo <= e["at"].hf < hi]
        starts = [(e["nxt"].t-e["at"].t, e["retries"]) for e in g if e["nxt"] and e["nxt"].hunter == "cCharge"]
        report.append(f"| {text} | {len(g)} | {sum(bool(e['retries']) for e in g)} | "
                      f"{sum(not retries and dt <= .6 for dt, retries in starts)} | {mid(d for d, _ in starts)} | "
                      f"{mid(e['hit'] for e in g)} |")
    report += ["", "优先等 20/129 的 f10 再派发普通攻击，下一拍回读是否转入蓄力。"
        "遇到翼钩再接翼钩或翼砸时保留格挡与肩撞，避免按一次跑动拔刀的耗时估计精防后的反击。",
        "", "| 怪物片段 | 精防后发令 | 首中 | HP 降低 ≥1 | 2.5 秒内后继片段 |",
        "| --- | ---: | ---: | ---: | --- |"]
    for title, bank, ids in (("龙吼", 4, (1,)), ("空中吼", 4, (101,)),
                             ("翼刃", 2, (96, 99)), ("翼钩", 2, (225, 226))):
        g = [e for e in tech if e["at"].monster[2] in ids and e["at"].monster[1] == bank]
        report.append(f"| {title} | {len(g)} | {sum(e['hit'] is not None for e in g)} | "
                      f"{sum(e['drop'] >= 1 for e in g)} | {branches(g, 'after')} |")
    report += ["", "## 中近距离分支", "",
        "每个连续怪物动作片段只取帧段内首次合格记录。猎人须可移动，处于步行、停步、待机、跑动、"
        "滚后转跑或收招走路状态，无骑乘、受击、倒地、举盾、待用物品或眠爆，生命至少 45%，耐力至少 20%。"
        "同一目标部位样本不超过 180 毫秒，至少一点水平距离 ≤8 米，高度 −1 至 3.7 米。"
        "可达列另看 `aim_decision.ready`。这里只要求有近身部位，未假定朝向可打或没有雷暴。",
        "", "| 动作与帧段 | 例 | 起点可达 | 0.6 秒内发攻 | 2 秒内有伤害 | 2 秒内 HP 降低 ≥1 | 接触段 / 有回调覆盖 | 后继等待中位秒 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for label, _, b, ids, lo, hi in BANDS:
        g = [e for e in windows if e["label"] == label]
        sensed = [e for e in g if e["feedback"]]
        sent = sum(e["send"] is not None and e["send"] <= .60+EPS for e in g)
        report.append(f"| {label} {b}/{'、'.join(map(str, ids))} f{lo}–{hi} | {len(g)} | "
                      f"{sum(e['at'].ready is True for e in g)} | {sent} | {sum(e['total'] > 0 for e in g)} | "
                      f"{sum(e['drop'] >= 1 for e in g)} | {sum(e['contact'] > 0 for e in sensed)}/{len(sensed)} | "
                      f"{mid(e['branch'] for e in g)} |")
    report += ["", "| 动作 | 上一片段 | 下一片段 | 0.6 秒内未发攻时常见的猎人状态 | 其中 2 秒内无伤害 / 未发攻 |",
               "| --- | --- | --- | --- | ---: |"]
    for label, *_ in BANDS:
        g = [e for e in windows if e["label"] == label]
        waiting = [e for e in g if e["send"] is None or e["send"] > .60+EPS]
        states = Counter(e["at"].hunter for e in waiting)
        hunters = "、".join(f"{k}×{n}" for k, n in states.most_common(3)) or "—"
        late = f"{sum(e['total'] == 0 for e in waiting)}/{len(waiting)}" if waiting else "—"
        report.append(f"| {label} | {branches(g, 'prior')} | {branches(g, 'after')} | {hunters} | {late} |")

    report += ["", "前后片段至多列三种，问号表示连续记录不足或观察期内尚未切换。"
        "后继等待只统计两秒内已观测的切换，含同片段回卷。"
        "发攻含普通攻击、蓄力、肩撞、相杀、横斩、偷袭和集中攻击。未发攻也可能是合理预留。",
        "", "### 优先复盘的走位片段", "",
        "从翼刃、双扫二段、雷炮收招、尾砸、滑翔转向和短吼中选最长的连续走位。"
        "前 0.25 秒无进攻指令，起点之后至少 0.25 秒仅有移动、转镜头或无指令，同片段且没有己方新增命中。"
        "逐帧排除已记录的攻击体、预测接触、地面事件、雷炮逃避、连招预警和即将切招。"
        "传感器缺失仍会漏报。若起点不可达，优先缩短转向与追位，不能据时长直接追加攻击。"
        "末三列覆盖起点后两秒。", "",
        "| 日志与行 | 上一 → 当前 → 下一 | 怪物帧 | 猎人首末状态 | 距最近部位 m | 起点可达 | 走位秒 | 己方伤害 | HP 降低 | 接触 |",
        "| --- | --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: |"]
    candidates = [e for e in windows if e["wait"] and e["label"] in
                  ("翼刃", "双扫二段", "雷炮", "飞雷炮", "后跳炮", "尾砸", "滑翔转向", "短吼")]
    for e in sorted(candidates, key=lambda e: e["at"].t-e["wait"].t)[:12]:
        a, z = e["at"], e["wait"]
        contacts = str(e["contact"]) if e["feedback"] else "?"
        ready = {True: "是", False: "否"}.get(a.ready, "?")
        report.append(f"| {a.identity[1][:6]} L{a.line}–{z.line} | {clip(e['prior'])} → {e['label']} "
                      f"{clip(a.monster)} → {clip(e['after'])} | {a.frame:.0f}–{z.frame:.0f} | "
                      f"{a.hunter} → {z.hunter} | {a.near:.1f} → {z.near:.1f} | {ready} | "
                      f"{z.t-a.t:.2f} | {e['total']:.1f} | {e['drop']:.1f} | {contacts} |")
    report += [
        "", "## 重复转向", "",
        "同一怪物动作片段下，可移动、近身、有部位、判为不可达，至少三次连续发出转向且相邻转向间隔 ≤0.32 秒。"
        "只计首尾转向时间，遇到其他输入、记录断点或可达立即结束。倒地循环按一段处理。"
        "若镜头转动后部位仍在侧后方，建议用短步调整实际朝向，重新比较附近部位。", "",
        "| 日志与行 | 动作片段 | 猎人首末状态 | 初始目标 | 转向 | 秒 | 距最近部位 | 己方伤害 |",
        "| --- | --- | --- | --- | ---: | ---: | ---: | ---: |"]
    for turns in sorted(stalls, key=lambda s: s[-1].t-s[0].t, reverse=True)[:10]:
        a, z = turns[0], turns[-1]
        report.append(f"| {a.identity[1][:6]} L{a.line}–{z.line} | {a.monster[0]} {clip(a.monster)} | "
                      f"{a.hunter} → {z.hunter} | {a.aim} | {len(turns)} | {z.t-a.t:.2f} | "
                      f"{a.near:.1f} → {z.near:.1f} m | {z.damage-a.damage:.1f} |")
    report += ["", "## 可复核的反击片段", "",
        "| 日志与行 | 上一 → 本段 → 下一 | 怪物帧 / 猎人帧 | 重发位置 | 入下一猎人动作 | 首中秒 / 伤害 | HP 降低 | 接触次数 |",
        "| --- | --- | --- | --- | --- | ---: | ---: | ---: |"]
    for e in tech:
        a, b = e["at"], e["nxt"]
        retry = "、".join(f"L{x.line} f{x.hf:.1f}" for x in e["retries"]) or "—"
        response = f"{b.hunter} {b.t-a.t:.2f}s" if b else "—"
        first = f"{e['hit']:.2f} / {e['amount']:.1f}" if e["hit"] else "—"
        contacts = str(e["contact"]) if e["feedback"] else "?"
        report.append(f"| {a.identity[1][:6]} L{a.line} | {clip(e['prior'])} → {clip(a.monster)} → "
                      f"{clip(e['after'])} | {a.frame:.1f} / {a.hf:.1f} | {retry} | {response} | "
                      f"{first} | {e['drop']:.1f} | {contacts} |")
    report += ["", "## 统计边界", "",
        "- 以前台连续记录和 REFramework 采样时钟为准。两个时钟均需递增，单步 ≤0.25 秒且步长差 ≤0.085 秒，"
        "序号递增，日志行连续，目标 UID 和对象地址不变，伤害与命中计数同步增加或均不变。",
        f"- 未来记录不完整的近身段 {excluded['window']} 个、普通攻击段 {excluded['input']} 个均排除，"
        "包括可能的任务结束、死亡与失焦，未作零受击处理。",
        "- HP 降低取观察期内相邻样本的下降之和。接触取同目标与猎人的 `body_contacts` 事件时间，去掉旧回调和重发。"
        "接触可包含格挡，回调缺失不代表无危险。第 5 至 7 场不提供该回调。",
        "- 己方伤害取 `hit_damage` 的增量，首中时间取 `last_hit_time`。首次计数跳过多次、时间不明或越界时不归因。"
        "表内的生命与累计伤害变化只使用截止时间内已采到的样本。历史零掉血无法证明改成攻击后仍安全。", ""]
    return "\n".join(report)


def summarize(paths):
    windows, inputs, turns, excluded, names = [], [], [], Counter(), []
    for path in paths:
        a, b, c, d = audit(samples(path))
        windows.extend(a)
        inputs.extend(b)
        turns.extend(c)
        excluded.update(d)
        names.append(path.stem.rsplit("-", 1)[-1])
    return table(windows, inputs, turns, excluded, names)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="*")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    paths = args.paths
    if not paths:
        for name in RUNS:
            found = list(Path("runs").glob(f"*-{name}.jsonl"))
            if len(found) != 1:
                parser.error(f"Expected one run ending in {name}.jsonl, found {len(found)}")
            paths.append(found[0])
    text = summarize(paths)
    if args.output:
        args.output.write_text(text, encoding="utf-8")
    else:
        print(text)


if __name__ == "__main__":
    main()
