"""Audit the railgun shots in the two solo Rey Dau events."""
import argparse
from bisect import bisect_left, bisect_right
from collections import Counter
from dataclasses import dataclass
import json
import math
from pathlib import Path
import sys
if not __package__:
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from autobot.quests import rey_mission


# Game-authored ShellCreate frames. Each group of tree candidates agrees on
# the release frame; a tree is still indirect evidence of a projectile.
# Format: short label, {bank: valid motion IDs}, separate shell releases.
PROFILES = {
    "cToRailgunAttack": ("地面大炮", {50: range(163, 167), 2: (37, 38, 39, 40, 44, 45)}, (111,)),
    "cToRailgunFly": ("空中大炮", {50: range(169, 173), 2: (58, 59, 68, 69, 70, 71)}, (107,)),
    "cToRailgunBackStepAttack": ("后跳雷炮", {50: range(274, 278), 2: range(238, 244)}, (78,)),
    "cRailgunMiddle": ("中型雷炮", {50: (246, 247), 2: range(206, 210)}, (101,)),
    "cToRailgunShortRangeTakeOff": ("近身起飞放电", {2: (365, 366)}, (11,)),
    "cRailgunPetitFly": ("空中小炮", {2: (136, 137)}, (75, 153)),
    "cRailgunPetitDouble": ("地面小炮", {50: (343, 344), 2: range(348, 354)}, (100, 177)),
}
CATEGORIES = [p[0] for p in PROFILES.values()]
STATUS = ("同期掉血", "应对已回读且未掉血", "未确认新应对且未掉血", "缺读")
DEFENSE = {"guard", "dodge", "tackle"}
ROLL = {"cDodge", "cDodgeFront", "cDodgeBack", "cDodgeLeft", "cDodgeRight",
        "cAimDodgeFront", "cAimDodgeBack", "cAimDodgeLeft", "cAimDodgeRight"}
MAX_GAP = 1.55


def finite(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


@dataclass
class Sample:
    time: float
    valid: bool
    terminal: bool
    enemy: str
    bank: object
    motion: object
    frame: object
    distance: object
    hp: object
    max_hp: object
    actor: str
    actor_frame: object
    guarding: bool
    action: str
    dispatch: str

    @classmethod
    def from_row(cls, row):
        o = row.get("obs") or {}
        quest = row.get("quest") or {}
        asset = quest.get("asset_id") if isinstance(quest, dict) else None
        pilot = rey_mission(o,quest)
        name = o.get("action_name") or ""
        actor = (o.get("hunter_action_name") or "").rsplit(".", 1)[-1]
        valid = bool(row.get("foreground") is True and pilot and o.get("playing") is True
                     and o.get("target_found") is True and name.startswith("app.Em0156_00Action."))
        # At the final faint, MissionManager may drop BOTH the active mission
        # ID and the monster before reporting HP=0. Accept only this explicit
        # death, adjacent to an observed live pilot hunter; never bridge loads.
        same_or_gone = pilot or (asset in (None,"600100","650002") and o.get("quest_id") in (None,-1))
        terminal = (row.get("foreground") is True and same_or_gone and o.get("health") == 0
                    and not o.get("loading") and (o.get("failed") is True or actor.startswith("cDie")))
        return cls(row["elapsed"], valid, terminal, name.rsplit(".", 1)[-1], o.get("motion_bank_id"),
                   o.get("motion_id"), o.get("action_frame"), o.get("distance"), o.get("health"),
                   o.get("max_health"), actor, o.get("hunter_action_frame"), o.get("guard_active") is True,
                   (row.get("intent") or {}).get("action") or "", row.get("dispatch") or "")


def load(path):
    samples = []
    with path.open(encoding="utf-8-sig") as stream:
        for line_no, line in enumerate(stream, 1):
            if not line.strip():
                continue
            try:
                row = json.loads(line)
            except json.JSONDecodeError as error:
                if not line.endswith("\n"):  # the active writer may be halfway through the last row
                    break
                raise ValueError(f"{path.name} 第 {line_no} 行 JSON 损坏") from error
            if not finite(row.get("elapsed")):
                continue
            sample = Sample.from_row(row)
            if samples and sample.time < samples[-1].time:
                raise ValueError(f"{path.name} 第 {line_no} 行 elapsed 倒退")
            samples.append(sample)
    return samples


@dataclass
class Shot:
    name: str
    sample: Sample
    release: int
    time: float
    estimated: bool
    loss: float = 0
    loss_at: float | None = None
    final_hp: bool = False
    uncertain_loss: bool = False
    response: Sample | None = None
    ack: Sample | None = None
    covered: bool = False

    @property
    def status(self):
        if self.loss:
            return STATUS[0]
        if not self.covered:
            return STATUS[3]
        return STATUS[1] if self.ack else STATUS[2]


def clip_shots(part, releases, kind):
    for release in releases:
        first, last = part[0], part[-1]
        if first.frame > release + 17 or last.frame < release - 16:
            continue
        nearest = min(part, key=lambda s: abs(s.frame - release))
        lower = next((s for s in reversed(part) if s.frame <= release), None)
        upper = next((s for s in part if s.frame >= release), None)
        estimated = lower is None or upper is None
        if estimated:
            time = nearest.time + (release - nearest.frame) / 60
        elif upper.frame > lower.frame:
            time = lower.time + (upper.time - lower.time) * (release - lower.frame) / (upper.frame - lower.frame)
            estimated = upper.time - lower.time > 0.48
        else:
            time = nearest.time
        yield Shot(kind, nearest, release, time, estimated)


def releases(samples):
    shots, incomplete = [], []
    i = 0
    while i < len(samples):
        first = samples[i]
        spec = PROFILES.get(first.enemy)
        if not (first.valid and spec):
            i += 1
            continue
        kind, banks, frames = spec
        j = i + 1
        while (j < len(samples) and samples[j].valid and samples[j].enemy == first.enemy
               and samples[j].time - samples[j-1].time <= MAX_GAP):
            j += 1
        episode = []
        pos = i
        while pos < j:
            s = samples[pos]
            if s.motion not in banks.get(s.bank, ()) or not finite(s.frame):
                pos += 1
                continue
            end = pos + 1
            while (end < j and (samples[end].bank, samples[end].motion) == (s.bank, s.motion)
                   and finite(samples[end].frame) and samples[end].frame + 8 >= samples[end-1].frame):
                end += 1
            for shot in clip_shots(samples[pos:end], frames, kind):
                # A sampler can switch from a tree to its own leaf. Do not
                # count both observations of the same release.
                duplicate = next((v for v in episode if v.release == shot.release
                                  and v.sample.bank != shot.sample.bank and abs(v.time-shot.time) <= .25), None)
                if duplicate is None:
                    episode.append(shot)
                elif shot.sample.bank == 2:
                    episode[episode.index(duplicate)] = shot
            pos = end
        if len(episode) < len(frames):
            incomplete.append((first.time, kind, len(episode), len(frames)))
        shots.extend(episode)
        i = j
    return sorted(shots, key=lambda s: s.time), incomplete


def acknowledged(action, before, after):
    if action == "guard":
        return (after.guarding and not before.guarding) or (after.actor.startswith("cGuardReaction")
                and after.actor != before.actor) or (after.actor=="cGuard" and not before.actor.startswith("cGuard"))
    if action == "tackle":
        return after.actor == "cTackle" and before.actor != "cTackle"
    return after.actor in ROLL and (after.actor != before.actor or
            (finite(before.actor_frame) and finite(after.actor_frame) and after.actor_frame + 4 < before.actor_frame))


def audit(samples):
    shots, incomplete = releases(samples)
    times = [s.time for s in samples]
    shot_times = [s.time for s in shots]
    for prior, after in zip(samples, samples[1:]):
        delta = after.time - prior.time
        if not (prior.valid and (after.valid or after.terminal) and 0 <= delta <= MAX_GAP
                and finite(prior.hp) and finite(after.hp) and prior.hp > after.hp):
            continue
        if finite(prior.max_hp) and finite(after.max_hp) and prior.max_hp != after.max_hp:
            continue
        loss = prior.hp - after.hp
        if loss < .01 and not (after.hp == 0 and after.terminal):
            continue
        window = shots[bisect_left(shot_times, after.time - 1.45):bisect_right(shot_times, after.time + .08)]
        matches = [e for e in window if prior.time < e.time + .65 and
                   (after.enemy == e.sample.enemy or (not after.valid and after.terminal and prior.enemy == e.sample.enemy)
                    or (after.valid and 0 < after.time - e.time < .45))]
        if matches:
            shot = min(matches, key=lambda e: (after.enemy != e.sample.enemy and prior.enemy != e.sample.enemy,
                                               abs(after.time - e.time)))
            shot.loss += loss
            shot.loss_at = after.time
            shot.final_hp |= not after.valid and after.terminal
            shot.uncertain_loss |= delta > .48 or (after.valid and after.enemy != shot.sample.enemy)
    for shot in shots:
        t = shot.time
        nearby = samples[bisect_left(times,t-.60):bisect_right(times,t+.85)]
        options = [s for s in nearby if s.valid and s.time <= t+.55 and s.action in DEFENSE and s.dispatch == "sent"]
        for req in sorted(options, key=lambda s: abs(s.time-(t-.12))):
            if shot.response is None:
                shot.response = req
            for s in samples[bisect_right(times, req.time):bisect_right(times, req.time+.60)]:
                if not s.valid:
                    break
                if acknowledged(req.action, req, s):
                    shot.response, shot.ack = req, s
                    break
                if s.dispatch == "sent" and s.action in DEFENSE:
                    break
            if shot.ack is not None:
                break
        readings = [s for s in nearby if s.valid and finite(s.hp)]
        shot.covered = bool(readings and readings[0].time < t+.03 and readings[-1].time > t+.48
                            and all(s.valid and finite(s.hp) for s in nearby)
                            and all(b.time-a.time <= .48 for a,b in zip(readings, readings[1:])))
    return shots, incomplete


def report(path, summary=False):
    shots, incomplete = audit(load(path))
    lines = ["## " + path.name, "", "| 雷炮 | 发射估计 | " + " | ".join(STATUS) + " |",
             "| --- | ---: | ---: | ---: | ---: | ---: |"]
    for category in CATEGORIES + ["合计"]:
        counts = Counter(s.status for s in shots if category == "合计" or s.name == category)
        lines.append("| " + category + " | " + " | ".join(str(x) for x in
                     [sum(counts.values()), *(counts[k] for k in STATUS)]) + " |")
    if not summary and shots:
        lines += ["", "| 推定发射秒 | 雷炮／怪物动作 | 银行/动作@帧 | 距离 | 发射附近猎人动作 | 派发与猎人回读 | 结果 |",
                  "| ---: | --- | --- | ---: | --- | --- | --- |"]
        for s in shots:
            sample = s.sample
            req = s.response
            response = f"{req.action} {req.time:.2f}s（相对发射 {req.time-s.time:+.2f}s）" if req else "无已确认派发"
            if s.ack:
                response += f" → {s.ack.actor}（派发后 {s.ack.time-req.time:.2f}s）"
            elif req:
                response += "，未确认动作"
            result = s.status
            if s.loss:
                result += f" {s.loss:.1f} HP（{s.loss_at:.2f}s）"
                if s.loss < 12:
                    result += "，小额降血"
                if s.final_hp:
                    result += "，终局目标字段已消失"
                if s.uncertain_loss:
                    result += "，跨动作或采样较疏"
            distance = f"{sample.distance:.1f}m" if finite(sample.distance) else "未知"
            lines.append(f"| {s.time:.2f}{'≈' if s.estimated else ''} | {s.name} {sample.enemy} | "
                         f"{sample.bank}/{sample.motion}@{s.release} | {distance} | {sample.actor or '未知'} | {response} | {result} |")
    if incomplete:
        lines += ["", "只见部分预备或收招、无法补全的动作段（不另计发射）：" +
                  "、".join(f"{t:.1f}s {name}（覆盖 {n}/{total}）" for t,name,n,total in incomplete) + "。"]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    parser.add_argument("--summary", action="store_true", help="仅输出各类数量和不完整动作段")
    args = parser.parse_args()
    print("# 历战王煌雷龙 · 雷炮逐发复盘\n")
    print("仅使用前台、已确认目标的试点记录。按原生发射关键帧对齐时间（≈ 表示近帧外推或较疏插值）。"
          "同一帧的互斥变体只算一次。命令须有 sent；相邻 0.60 秒内实际进入翻滚、举盾或肩撞才记动作回读。\n")
    print("掉血取发射前 0.08 秒至后 0.65 秒区间内相邻采样所覆盖的生命下降，忽略小于 0.01 HP 的浮点抖动，另标不足 12 的小额降血。"
          "稀疏回读最迟放宽至发射后 1.45 秒，并标注。终局目标数据消失时仅接纳与前一条有效记录紧邻的明确死亡。"
          "无掉血的判断要求观测跨至发射后 0.48 秒且间隔不超过 0.48 秒。成功回读不等于证明无敌帧躲炮，"
          "同期扣血也可能来自残留放电或其他攻击。\n")
    for path in args.logs:
        try:
            print(report(path, args.summary) + "\n")
        except (OSError, ValueError) as error:
            sys.exit(f"{path}: {error}")


if __name__ == "__main__":
    main()
