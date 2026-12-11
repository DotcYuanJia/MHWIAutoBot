"""Generate a short combat trace review. Uses only Python's standard library."""
import argparse
import collections
import json
import math
import statistics
from pathlib import Path


MAX_GAP = 1.5  # heartbeat data is logged approximately once per second
ATTACKS = ("cVerticalSlash", "cStrongVerticalSlash", "cSpiritVerticalSlash", "cSideSlash",
           "cStrongSideSlash", "cSpiritSideSlash", "cUpSlash", "cParrySlash", "cPenetrateSlash",
           "cCloseSlash", "cTackle", "cStrike", "cKick")
MOVE = ("cWalk", "cRun", "cDash", "cMove", "cPorterRide")
ITEM_NAMES = {"max_potion":"秘药", "mega_potion":"回复药 G", "potion":"回复药", "well_done_steak":"烤熟的肉",
              "might_seed":"怪力种子", "demon_powder":"鬼人粉尘", "demondrug":"鬼人药", "mega_demondrug":"鬼人药 G"}


def obs(row):
    return row.get("obs") or {}


def numeric(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def sighting(row):
    o = obs(row)
    mission_id = (row.get("quest") or {}).get("mission_id", o.get("selected_mission_id", 450))
    return (o.get("playing") is True and o.get("target_found") is True
            and numeric(o.get("target_hp")) and o.get("quest_id") == mission_id)


def actor(row):
    o = obs(row)
    name = (o.get("hunter_action_name") or "").rsplit(".", 1)[-1]
    if not name:
        return "无回读"
    if name.startswith("cDie") or "Respawn" in name:
        return "猫车/复归"
    if o.get("damage_action") or name.startswith(("cDamage", "cSmash", "cDownFace")) or ("Slip" in name and "StandUp" in name):
        return "受击硬直"
    if name.startswith(ATTACKS):
        return "攻击动作"
    if "Charge" in name:
        return "蓄力过渡"
    if name.startswith(("cDodge", "cGuard")) or o.get("guard_active"):
        return "格挡/回避"
    if name in {"cIdle", "cAimIdle", "cDashStop", "cRunStop", "cWalkStop"}:
        return "停步/待机"
    if name.startswith("cAttackToWalk"):
        return "收招转步"
    if "Item" in name or "Drink" in name:
        return "道具动作"
    if name.startswith(MOVE) and not name.endswith("Stop"):
        return "移动/骑乘"
    return "其他动作"


def decision(row):
    cmd = (row.get("intent") or {}).get("action", "")
    detail = row.get("detail") or ""
    if cmd == "turn" or detail == "align hunter with strike point":
        return "转向"
    if cmd in {"approach", "mount", "dismount", "sprint"} or detail in {
        "riding to target", "waiting for Seikret", "move to a reachable flank"}:
        return "接近/寻路"
    if cmd in {"guard", "dodge", "tackle", "strafe"} and detail != "make space to heal":
        return "防守"
    if cmd in {"attack", "charge", "secondary", "offset", "focus_strike"}:
        return "出招请求"
    if detail in {"holding great sword guard", "defending", "waiting for guard stance", "waiting for defensive cancel window"}:
        return "防守"
    return "其他/等待"


def progress_windows(rows, begin, end):
    """Use target HP feedback independent of aim parts and controller phase."""
    windows = []
    current = None
    previous = None
    for row in rows:
        t, o = row["elapsed"], obs(row)
        if not begin <= t <= end:
            continue
        uid = o.get("target_unique_index")
        if not sighting(row) or o.get("loading"):
            current = previous = None
            continue
        hp = o["target_hp"]
        comparable = previous and t - previous["elapsed"] <= MAX_GAP
        if comparable:
            prev_uid = obs(previous).get("target_unique_index")
            comparable = uid is None or prev_uid is None or uid == prev_uid
        if not comparable or abs(hp - obs(previous)["target_hp"]) > 0.01:
            current = {"first": t, "last": t, "mix": collections.Counter(), "sent": 0}
            windows.append(current)
        else:
            dt = t - previous["elapsed"]
            current["last"] = t
            current["mix"][decision(previous)] += dt
            current["sent"] += previous.get("dispatch") == "sent"
        previous = row
    return sorted((w for w in windows if w["last"] > w["first"]),
                  key=lambda w: w["last"]-w["first"], reverse=True)[:3]


def move_samples(rows):
    """Pair close-range HP changes with the monster motion visible at that sample."""
    attacks = collections.defaultdict(lambda: {"runs": 0, "frames": [], "loss": 0, "hits": 0, "damage": 0})
    previous = None
    for row in rows:
        sample = obs(row)
        if not sighting(row) or (sample.get("distance") or 0) > 40 or not sample.get("action_name"):
            previous = None
            continue
        move = (sample["action_name"].rsplit(".", 1)[-1], sample.get("motion_bank_id"), sample.get("motion_id"))
        record = attacks[move]
        frame = sample.get("action_frame")
        if not previous:
            record["runs"] += 1
        else:
            prior_move, before, at = previous
            fresh = row["elapsed"] - at <= .35 and before.get("target_unique_index") == sample.get("target_unique_index")
            restart = numeric(frame) and numeric(before.get("action_frame")) and frame+3 < before["action_frame"]
            if prior_move != move or restart or not fresh:
                record["runs"] += 1
            if fresh and numeric(before.get("health")) and numeric(sample.get("health")):
                loss = before["health"] - sample["health"]
                if loss > 1:
                    record["loss"] += loss
                    record["frames"].append(str(round(frame)) if numeric(frame) else "?")
            if fresh and all(numeric(s.get(k)) for k in ("hit_damage", "hit_count") for s in (before, sample)):
                record["hits"] += max(0, sample["hit_count"]-before["hit_count"])
                record["damage"] += max(0, sample["hit_damage"]-before["hit_damage"])
        previous = move, sample, row["elapsed"]
    return attacks


def flash_samples(rows):
    for i, row in enumerate(rows):
        if (row.get("intent") or {}).get("action") != "slinger_shot" or row.get("dispatch") != "sent":
            continue
        t = row["elapsed"]
        before = obs(row)
        old = (before.get("flash") or {}).get("verified", 0)
        count, landing, damage = False, None, 0
        for j in range(i+1, len(rows)):
            dt = rows[j]["elapsed"] - t
            sample = obs(rows[j])
            if dt > 10 or sample.get("target_unique_index") != before.get("target_unique_index"):
                break
            count |= (sample.get("flash") or {}).get("verified", 0) > old
            if landing is None and sample.get("target_airborne") is False:
                landing = dt
            damage = max(damage, (sample.get("hit_damage") or 0) - (before.get("hit_damage") or 0))
        yield t, count, landing, damage


def reaction_samples(rows):
    """Check response animations after an input, stopping at any loss of control."""
    actions = {
        "time guard against roar": "吼叫格挡",
        "buffer roar guard through swing recovery": "后摇预输入格挡",
        "shoulder through roar": "吼叫肩撞",
        "roll through off-axis roar": "吼叫回避",
        "roll through unguardable roar window": "吼叫回避",
        "roll out of true slash recovery": "真蓄力后翻滚",
        "roll after missed slash": "挥空后翻滚",
        "sheathe and chase after swing": "收刀追击",
    }
    for index, row in enumerate(rows):
        detail = row.get("detail")
        if detail not in actions or row.get("dispatch") != "sent":
            continue
        first = obs(row)
        seq = []
        for later in rows[index+1:index+30]:
            sample = obs(later)
            if (later["elapsed"] - row["elapsed"] > 1.35 or not later.get("foreground")
                    or sample.get("target_unique_index") != first.get("target_unique_index")):
                break
            seq.append(sample)
        move = (first.get("action_name") or "").split(".")[-1]
        actor_moves = [(s.get("hunter_action_name") or "").split(".")[-1] for s in seq]
        requested = (row.get("intent") or {}).get("action")
        if "roar" in detail and any(a.startswith("cDamageEar") for a in actor_moves):
            result = "捂耳"
        elif requested == "guard" and any(s.get("just_guard_action") and a == "cGuardReaction_Tech" for s, a in zip(seq, actor_moves)):
            result = "精防成功"
        elif requested == "tackle" and "cTackle" in actor_moves:
            covered = [s["roar_frames_left"] for s, a in zip(seq, actor_moves)
                       if a == "cTackle" and numeric(s.get("roar_frames_left"))]
            result = "肩撞覆盖发声帧" if covered and min(covered) <= 0 <= max(covered) else "已肩撞"
        elif requested == "dodge" and any(a.startswith("cDodge") for a in actor_moves):
            result = "已翻滚"
        elif requested == "approach" and any(a in {"cWpMoveOff", "cWpOff", "cWpDodgeOff"} for a in actor_moves):
            result = "已收刀"
        elif requested == "guard" and any(a.startswith("cGuardReaction") for a in actor_moves):
            result = "普通格挡"
        else:
            result = "未确认"
        delay = None
        if requested == "dodge":
            delay = next((rows[index+1+i]["elapsed"]-row["elapsed"]
                          for i,a in enumerate(actor_moves) if a.startswith("cDodge")), None)
        yield row["elapsed"], actions[detail], move, first.get("action_frame"), first.get("hunter_action_frame"), result, delay


def forecast_results(rows):
    """Score only the first prediction in a continuous foreground motion."""
    def key(s):
        return ((s.get("action_name") or "").replace("+", ".").split(".")[-1],
                s.get("motion_bank_id"), s.get("motion_id"))

    attempted = collections.Counter()
    matched = collections.Counter()
    lead = []
    pending = previous = None
    for row in rows:
        sample = obs(row)
        if not sighting(row) or row.get("foreground") is not True or row.get("phase") != "hunt":
            previous = pending = None
            continue
        t = row["elapsed"]
        motion = key(sample)
        uid = sample.get("target_unique_index")
        if previous and pending:
            last = obs(previous)
            if t-previous["elapsed"] > .35 or uid is None or uid != last.get("target_unique_index"):
                pending = None
            elif key(last) != motion:
                at, plan = pending
                kind = plan["kind"]
                attempted[kind] += 1
                if (motion[0] == plan["next"] and motion[1] == plan["bank"]
                        and (plan["motion"] == motion[2] or plan["motion"] == -1 and motion[2] in (64, 65))):
                    matched[kind] += 1
                    lead.append(t-at)
                pending = None
            elif sample.get("action_frame",0)+5 < last.get("action_frame",0):
                pending = None
        plan = sample.get("combat_plan") or {}
        if not pending and plan.get("source") in {"route", "queue_and_route"} and plan.get("transition_frames",0) >= 6:
            pending = t, plan
        previous = row
    return attempted, matched, lead


def opening_and_wakes(rows):
    """Associate a callback with one stable sleep, using game-clock times."""
    opening = None
    rounds = {}
    active = None
    for row in rows:
        o = obs(row)
        s = o.get("sneak_report")
        if isinstance(s, dict):
            if opening is None:
                opening = {"attempts": 0, "sent": False, "executed": False, "hit": False}
            if numeric(s.get("attempts")):
                opening["attempts"] = max(opening["attempts"], s["attempts"])
            if (row.get("intent") or {}).get("action") == "sneak_attack" and row.get("dispatch") == "sent":
                opening["sent"] = True
            opening["executed"] |= s.get("executed") is True
            if s.get("hit_confirmed") is True:
                opening["hit"] = True
                if numeric(s.get("damage")):
                    opening["damage"] = s["damage"]
            if s.get("state"):
                opening["state"] = s["state"]
        scope = (row.get("session"), row.get("boot"), o.get("quest_id"), o.get("target_unique_index"))
        if row.get("foreground") is False or o.get("loading") is True:
            active = None
            continue
        w = o.get("wakeup")
        if isinstance(w, dict) and numeric(w.get("uid")) and w["uid"] == scope[-1] and numeric(w.get("at")):
            key = (*scope, w["at"])
            active = rounds.setdefault(key, {
                "scope": scope, "elapsed": row["elapsed"], "uids": set(), "consumed": 0,
                "requests": 0, "heavy": False, "first": None,
            })
            for field in ("stable", "baseline", "started", "result", "skip"):
                if w.get(field) is not None:
                    active[field] = w[field]
            requests = w.get("requests") or []
            active["requests"] = max(active["requests"], len(requests))
            flags = 0
            for req in requests:
                if isinstance(req, dict):
                    if numeric(req.get("uid")) and req["uid"] >= 0:
                        active["uids"].add(req["uid"])
                    flags += req.get("consumed") is True
            # The reported count is cumulative within this wake plan.
            n = w.get("consumed")
            active["consumed"] = max(active["consumed"], flags, n if numeric(n) else 0)
            if numeric(active.get("started")) and (w.get("stage") == "heavy" or
                    o.get("hunter_action_name") == "app.Wp00Action.cSpiritVerticalSlash2"):
                active["heavy"] = True
        elif active is not None and (active["scope"] != scope or o.get("loading") or
                                     row.get("foreground") is False or isinstance(w, dict)):
            active = None
        if active is None:
            continue
        hit = o.get("sleep_first_hit")
        baseline, stable = active.get("baseline"), active.get("stable")
        if active["first"] is None and isinstance(hit, dict) and numeric(baseline) and numeric(stable):
            idx, at, damage = hit.get("index"), hit.get("at"), hit.get("damage")
            if (numeric(idx) and idx == baseline+1 and numeric(at) and at >= stable and numeric(damage)
                    and damage > 0 and numeric(o.get("hit_count")) and idx <= o["hit_count"]
                    and (not numeric(row.get("observed_at")) or at <= row["observed_at"])):
                active["first"] = hit
                if (numeric(active.get("started")) and at >= active["started"] and
                        hit.get("action") == "app.Wp00Action.cSpiritVerticalSlash2"):
                    active["heavy"] = True
        if not isinstance(w, dict):
            # Permit same-target feedback on the first row after the wake
            # plan closes. A retained callback on later rows is not a new hit.
            active = None
    return opening, list(rounds.values())


def opening_wake_lines(name, opening, rounds):
    lines = []
    if opening:
        text = f"开局潜袭请求 {opening['attempts']} 次"
        if opening["attempts"]:
            text += "，按键已派发" if opening["sent"] else "，按键派发未确认"
        text += "，游戏已回读潜袭动作" if opening["executed"] else "，未回读潜袭动作"
        if opening["hit"]:
            amount = opening.get("damage")
            text += "，潜袭动作期间观察到主猎人对目标的伤害回调"
            if numeric(amount):
                text += f"（{amount:g} 伤害）"
        else:
            text += "，未确认潜袭动作期间的目标伤害回调"
        if opening["attempts"] == 0 and opening.get("state") == "monster_engaged":
            text += "，目标已进入交战"
        lines += ["", f"### 开局潜袭 · {name[-6:]}", "", text+"。"]
    if rounds:
        lines += ["", f"### 睡眠与眠爆 · {name[-6:]}", "",
                  "| 起点 | 睡稳 | 放桶请求 / 扣包 / 已核对实体 UID | 真蓄重击动作 | 睡稳后的首个主猎人目标伤害回调 | 阶段结果 |",
                  "| ---: | --- | --- | --- | --- | --- |"]
        outcomes = {"hunter contact":"出现主猎人接触", "sleep disturbed":"睡眠受扰", "woke early":"提前醒来",
                    "no sleep loop":"未进入睡稳循环", "target changed":"目标变更",
                    "combo interrupted":"连段中断", "finisher missed":"终段未确认命中",
                    "combo timeout":"连段超时", "position timeout":"站位超时", "sleep budget":"等待超时",
                    "no reliable head":"头部位置未确认", "uncertain head axis":"头部轴向未确认",
                    "no barrel in pouch":"包内无桶", "no placement feedback":"无放置回读",
                    "placement unavailable":"游戏未允许放置", "unsafe barrel line":"预计桶位挡刀",
                    "steep approach":"进刀方向坡度过大", "item selection timeout":"道具选择超时",
                    "Placement conditions changed":"放置条件改变","Barrel cursor timed out":"选择爆桶超时"}
        for w in rounds:
            hit = w["first"]
            entities = "、".join(str(uid) for uid in sorted(w["uids"])) or "无"
            feedback = "未确认"
            if hit:
                heavy = hit.get("action") == "app.Wp00Action.cSpiritVerticalSlash2"
                label = "真蓄重击动作期间" if heavy else (hit.get("action") or "动作未知").rsplit(".",1)[-1]
                if hit.get("attack_type") == "app.cAttackParamGimmick":
                    label = "机关伤害（" + label + "）"
                elif hit.get("direct_hunter") is True:
                    label = "猎人直接命中（" + label + "）"
                head = "受击关节匹配 Head" if hit.get("head_joint") is True else "头部关节未核实"
                if hit.get("head_part") is True:
                    head = "受击部位为头部（索引 0）"
                feedback = f"#{hit['index']}，{hit['damage']:g} 伤害，{label}，{head}"
            stable = "是" if numeric(w.get("stable")) else "未确认"
            heavy = "已回读" if w["heavy"] else "未回读"
            status = "，".join(outcomes.get(w[k],w[k]) for k in ("skip","result") if w.get(k)) or "尚无终态"
            lines.append(f"| {w['elapsed']:.2f} 秒 | {stable} | {w['requests']} / {w['consumed']} / {entities} | {heavy} | {feedback} | {status} |")
        lines += ["", "扣包与本猎人的新桶实体分别核对。首个回调要求序号紧接本轮睡稳基线。"
                  "它能确认主猎人对目标产生伤害，动作名本身无法区分剑击与爆炸。"
                  "头部判断依据实际受击关节，或火龙和煌雷龙的普通部位类别及索引。"]
    return lines


def summarize(path, seconds):
    rows = []
    with path.open(encoding="utf-8-sig") as stream:
        for line in stream:
            if line.strip():
                row = json.loads(line)
                if numeric(row.get("elapsed")):
                    rows.append(row)
    start = next((i for i, r in enumerate(rows) if sighting(r) and obs(r).get("in_combat") is True
                  and numeric(obs(r).get("distance")) and obs(r)["distance"] <= 35), None)
    opening, wakes = opening_and_wakes(rows)
    if start is None:
        if opening or wakes:
            return {"name":path.stem,"opening_only":True,"opening":opening,"wakes":wakes}
        return None
    begin = rows[start]["elapsed"]
    terminal = next((r["elapsed"] for r in rows[start:] if r.get("phase") in {"complete", "failed"}
                     or (sighting(r) and obs(r)["target_hp"] <= 0)), rows[-1]["elapsed"])
    end = min(begin + seconds, terminal)
    selected = [r for r in rows[start:] if r["elapsed"] <= end]
    states, decisions, dispatch, near = (collections.Counter() for _ in range(4))
    damage, longest = 0.0, (0.0, begin, begin)
    prior = rows[start-1] if start else None
    last_hp = obs(prior).get("target_hp") if prior and sighting(prior) and begin-prior["elapsed"] <= MAX_GAP else None
    last_time, stable_from = begin, None
    for index, row in enumerate(selected):
        t = row["elapsed"]
        following = selected[index + 1]["elapsed"] if index + 1 < len(selected) else end
        dt = max(0.0, following - t)
        cost = min(MAX_GAP, dt)
        body, intent = actor(row), decision(row)
        states[body] += cost
        if row.get("foreground") is False:
            decisions["非前台"] += cost
        else:
            decisions[intent] += cost
        o = obs(row)
        if (sighting(row) and o.get("in_combat") is True and o.get("mounted") is False
                and numeric(o.get("distance")) and o["distance"] <= 8 and row.get("foreground") is True
                and body in {"停步/待机", "收招转步", "移动/骑乘"}):
            near[intent] += cost
        states["无回读"] += dt - cost
        decisions["采样间隙"] += dt - cost
        if row.get("intent"):
            dispatch[row.get("dispatch") or "unknown"] += 1
        if not sighting(row):
            last_hp, stable_from, last_time = None, None, t
            continue
        hp = obs(row)["target_hp"]
        contiguous = last_hp is not None and t - last_time <= MAX_GAP
        if contiguous and hp < last_hp:
            damage += last_hp - hp
        if not contiguous or stable_from is None or abs(hp - last_hp) > 0.01:
            stable_from = t
        span = t - stable_from
        if span > longest[0]:
            longest = (span, stable_from, t)
        last_hp, last_time = hp, t
    window = [r for r in selected if longest[1] <= r["elapsed"] <= longest[2]]
    mix = collections.Counter()
    idle_orders = 0.0
    for left, right in zip(window, window[1:]):
        dt = right["elapsed"] - left["elapsed"]
        mix[actor(left)] += dt
        if actor(left) == "停步/待机" and decision(left) in {"接近/寻路", "转向", "防守"}:
            idle_orders += dt
    dist = [obs(r)["distance"] for r in window if numeric(obs(r).get("distance"))]
    arrival = next((i for i, r in enumerate(rows) if sighting(r) and obs(r).get("mounted") is False
                    and numeric(obs(r).get("distance")) and obs(r)["distance"] <= 16), start)
    first_input = next((r for r in rows[arrival:] if decision(r) == "出招请求"), None)
    first_attack = next((r for r in rows[arrival:] if actor(r) == "攻击动作"), None)
    first_drop = next((r for p, r in zip(rows[arrival:], rows[arrival+1:])
                       if sighting(p) and sighting(r) and r["elapsed"] - p["elapsed"] <= MAX_GAP
                       and obs(r)["target_hp"] < obs(p)["target_hp"] - 0.01), None)
    intents = sum(dispatch.values())
    wheel = sum((r.get("intent") or {}).get("action") == "next_item" and r.get("dispatch") == "sent"
                for r in rows)
    requests = {r["item_request"]["at"]: r["item_request"] for r in rows
                if (r.get("item_request") or {}).get("at") is not None}
    receipts = {r["last_item"]["at"]: r["last_item"] for r in rows
                if (r.get("last_item") or {}).get("at") in requests}
    final_obs = [obs(row) for row in rows if sighting(row)]
    return dict(name=path.stem, opening=opening, wakes=wakes, quest=rows[start].get("quest"), moves=move_samples(rows), flashes=list(flash_samples(rows)),
                reactions=list(reaction_samples(rows)), forecasts=forecast_results(rows),
                target_start=final_obs[0]["target_hp"], target_last=final_obs[-1]["target_hp"],
                hit_count=max((o.get("hit_count") or 0 for o in final_obs), default=0),
                hunter_damage=max((o.get("hit_damage") or 0 for o in final_obs), default=0),
                result=rows[-1].get("result_info"), loot=rows[-1].get("loot"),
                begin=begin, duration=end-begin, decisions=decisions,
                states=states, dispatch=dispatch, intents=intents, damage=damage, longest=longest, mix=mix,
                near=near, idle_orders=idle_orders,
                distance=(min(dist), max(dist)) if dist else None, initial_hp=obs(rows[start])["target_hp"],
                windows=progress_windows(rows, begin, terminal),
                arrival=rows[arrival]["elapsed"], first_input=first_input, first_attack=first_attack, first_drop=first_drop,
                wheel=wheel, item_requests=requests, item_receipts=receipts,
                final_phase=rows[-1].get("phase"), resumed=start == 0)


def report(paths, seconds):
    summaries = [(p, summarize(p, seconds)) for p in paths]
    usable = [s for _, s in summaries if s is not None and not s.get("opening_only")]
    lines = ["# 狩猎复盘", ""]
    if usable:
        latest = usable[-1]
        goal = latest["quest"] or {}
        result = latest["result"] or {}
        loot = latest["loot"] or {}
        outcome = {"complete":"已通关并完成结算", "failed":"任务失败",
                   "unconfirmed":"未确认通关", "blocked":"运行中止"}.get(latest["final_phase"], "未记录终局")
        lines += [f"**{goal.get('title', '无言的闪光')}** · {latest['name']} · {outcome}", "",
                  f"目标血量从 {latest['target_start']:.1f} 到最后读数 {latest['target_last']:.1f}。"
                  f"主猎人命中回调累计 {latest['hit_count']} 次，共 {latest['hunter_damage']:.1f} 伤害。"]
        if result:
            lines += ["", f"结算记录显示 {result.get('members', '未知')} 名猎人，"
                      f"任务用时 {(result.get('clear_time_ms') or 0)/1000:.2f} 秒，"
                      f"脚本发起剥取 {loot.get('carve_requests', 0)} 次，观察到剥取动作 {loot.get('carve_animations', 0)} 段。"]
            for mode, claim in (loot.get("claims") or {}).items():
                label = "鉴定" if mode == "JUDGE" else "任务奖励"
                lines.append(f"{label}共 {claim.get('initial', '未知')} 栏，待领取 {claim.get('remaining', '未知')} 栏。")
        attempted, matched, leads = latest["forecasts"]
        if attempted:
            lines += ["", "### 动作衔接预测", "",
                      "每段动作取第一条距预计切换至少 6 帧的预测，按实际下一段的动作名、动作库和编号核对。中断改招计入失配，失去前台、换目标或采样不连续时放弃该段。",
                      "", "| 预计阶段 | 符合预期 | 可核对 |", "| --- | ---: | ---: |"]
            names = {"melee":"近身攻击", "projectile":"远程攻击", "topple":"倒地",
                     "recover":"恢复", "follow_melee":"近身连段", "follow_shot":"远程连段", "roar":"吼叫"}
            for name, count in attempted.items():
                lines.append(f"| {names.get(name, name)} | {matched[name]} | {count} |")
            if leads:
                lines += ["", f"预测符合预期 {sum(matched.values())}/{sum(attempted.values())} 段。"
                          f"对应样本提前量中位数 {statistics.median(leads):.2f} 秒。提前量以游戏切到下一段动作的时刻计算。"]
        if latest["reactions"]:
            lines += ["", "### 吼叫应对与攻击取消", "",
                      "帧号取派发时的动作读数。后续 1.35 秒内同时读到精防动作和精防标志才记为精防成功。肩撞、翻滚、收刀按实际进入的动作记录。",
                      "", "| 时刻 | 决策 | 怪物动作 | 怪物帧 | 猎人帧 | 游戏回读 |", "| ---: | --- | --- | ---: | ---: | --- |"]
            for t, action, move, frame, hunter, result, delay in latest["reactions"]:
                enemy_frame = round(frame, 1) if numeric(frame) else "—"
                player_frame = round(hunter, 1) if numeric(hunter) else "—"
                if result == "已翻滚" and numeric(delay):
                    result += f"（{delay:.2f} 秒）"
                lines.append(f"| {t:.2f} 秒 | {action} | {move} | {enemy_frame} | {player_frame} | {result} |")
        if latest["flashes"]:
            lines += ["", "### 闪光弹与落地时机", "",
                      "以下数值按发射后 10 秒内的同一目标计算，落地时间以首次地面状态回读为准。",
                      "", "| 发射时刻 | 弹量减少 | 距落地 | 主猎人后续伤害 |", "| ---: | --- | ---: | ---: |"]
            for t, count, landing, damage in latest["flashes"]:
                elapsed = f"{landing:.2f} 秒" if numeric(landing) else "未观测"
                lines.append(f"| {t:.2f} 秒 | {'已确认' if count else '未确认'} | {elapsed} | {damage:.1f} |")
        lines.append("")
    for _, sample in summaries:
        if sample and (sample["opening"] or sample["wakes"]):
            lines.extend(opening_wake_lines(sample["name"],sample["opening"],sample["wakes"]))
            lines.append("")
    lines += [f"## 首次接敌后 {seconds:g} 秒", "",
             f"取指定任务中首次同时满足目标已确认、游戏标记交战及距离不超过 35 米的记录。"
             f"每份日志各取随后 {seconds:g} 秒，控制器在任务中途重启的窗口单独列出。", "",
             "## 决策与角色动作", "",
              "时间单位为秒。接近、转向与防守取自决策记录，受击硬直、攻击动作与蓄力取自猎人实际动作类，两组可以重叠。", "",
             "| 运行 | 起点 / 覆盖 | 接近/寻路 | 转向 | 防守 | 受击硬直 | 攻击动作 | 蓄力过渡 | 目标掉血 |",
             "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for s in usable:
        d, a = s["decisions"], s["states"]
        lines.append(f"| {s['name'][-6:]}{'（中途）' if s['resumed'] else ''} | {s['begin']:.1f} / {s['duration']:.1f} "
                     f"| {d['接近/寻路']:.1f} | {d['转向']:.1f} | {d['防守']:.1f} | {a['受击硬直']:.1f} "
                     f"| {a['攻击动作']:.1f} | {a['蓄力过渡']:.1f} | {s['damage']:.1f} |")
    lines += ["", "## 近身时的走位与出手", "",
              "筛出猎人仍在交战、已下坐骑、距目标根节点 8 米以内且正在步行、停步、待机或收招转步的前台样本。"
              "这是可能发生取舍的时间，实际命中仍取决于武器朝向、怪物部位高度与所在动作阶段。", "",
              "| 运行 | 符合条件 | 接近/转向 | 防守 | 出招请求 | 其他/等待 |",
              "| --- | ---: | ---: | ---: | ---: | ---: |"]
    for s in usable:
        n = s["near"]
        lines.append(f"| {s['name'][-6:]} | {sum(n.values()):.1f} | {n['接近/寻路'] + n['转向']:.1f} "
                     f"| {n['防守']:.1f} | {n['出招请求']:.1f} | {n['其他/等待']:.1f} |")
    if usable:
        s = max(usable, key=lambda v: v["near"]["接近/寻路"] + v["near"]["转向"])
        spend = s["near"]["接近/寻路"] + s["near"]["转向"]
        if spend > 0:
            lines += ["", f"近身筛选中，{s['name'][-6:]} 的接近和转向最多，占符合条件的 "
                      f"{sum(s['near'].values()):.1f} 秒中的 {spend:.1f} 秒。该运行的 {s['duration']:.1f} 秒窗口内，受击硬直占 "
                      f"{s['states']['受击硬直']:.1f} 秒。近身后继续走位确实占去了一部分时间，"
                      "单凭这部分记录无法判定当时是否能安全命中。"]
    lines += ["", "## 目标血量持续不变的最长片段", ""]
    for s in usable:
        duration, first, last = s["longest"]
        main = "、".join(f"{k} {v:.1f} 秒" for k, v in s["mix"].most_common(3))
        distance = ("，敌距 %.1f–%.1f 米" % s["distance"]) if s["distance"] else ""
        lines.append(f"- {s['name'][-6:]} 的 {first:.1f}–{last:.1f} 秒，连续 {duration:.1f} 秒目标血量未变"
                     + (f"。猎人回读以{main}为主" if main else "") + distance
                     + f"。其中 {s['idle_orders']:.1f} 秒同时记录了走位或防守决策与猎人停步/待机。")
    lines += ["", "## 输入派发", ""]
    for s in usable:
        c = s["dispatch"]
        lines.append(f"- {s['name'][-6:]} 出现 {s['intents']} 条物理输入意图，"
                     f"执行器确认 {c['sent']} 条，拒绝 {c['rejected']} 条，非前台跳过 {c['no_focus']} 条，"
                     f"异常 {c['error']} 条，缺少派发回读 {c['unknown']} 条。")
    if usable:
        s = usable[-1]
        goal = s["quest"] or {}
        lines += ["", f"## {goal.get('title', '无言的闪光')} · {goal.get('enemy_name', '煌雷龙')} · 整场动作记录", "",
                  "按猎人掉血或命中时记录到的怪物动作归组。掉血帧是观察值，可能包含雷击延迟和场地伤害。只计算相邻间隔不超过 0.35 秒的样本。",
                  "", "| 怪物动作 | 动作库 / 编号 | 猎人掉血帧 | 猎人掉血 | 猎人命中 | 猎人伤害 |",
                  "| --- | --- | --- | ---: | ---: | ---: |"]
        for (name, bank, motion), data in sorted(s["moves"].items(), key=lambda pair: -pair[1]["loss"]):
            if data["frames"] or data["hits"]:
                frames = "、".join(data["frames"]) or "—"
                lines.append(f"| {name} | {bank} / {motion} | {frames} | {data['loss']:.1f} | "
                             f"{data['hits']} | {data['damage']:.1f} |")
        lines += ["", "## 最近一场的用药与移动", "",
                  f"整份日志记录到 {s['wheel']} 次滚轮选药。"]
        if s["item_requests"]:
            lines += ["", "| 道具 | 主动作 | 请求 | 游戏回读 | 前后净位移 |",
                      "| --- | --- | --- | --- | ---: |"]
            for t, req in s["item_requests"].items():
                receipt = s["item_receipts"].get(t, {})
                distance = receipt.get("distance_m")
                result = "已生效" if receipt.get("verified") else "未确认"
                primary = {"strafe":"侧移或撤离", "approach":"接近", "use_item":"使用道具"}.get(req["primary"],req["primary"])
                if req.get("mounted"):
                    primary = "骑乘"
                lines.append(f"| {ITEM_NAMES.get(req['name'],req['name'])} | {primary} | "
                             f"{'已派发' if req.get('accepted') else '已拒绝'} | {result} | "
                             f"{f'{distance:.1f} 米' if numeric(distance) else '—'} |")
        lines += ["", f"## 最近记录 {s['name'][-6:]} 的到场与第一次出手", "",
                  f"首次在地面进入目标根节点 16 米内为 {s['arrival']:.3f} 秒。"
                  "这是几何到场点。游戏的交战标志可能更晚。", ""]
        for label, key in (("首个出招意图", "first_input"), ("首个实际攻击动作", "first_attack"),
                           ("首次目标掉血", "first_drop")):
            row = s[key]
            suffix = "未观测到"
            if row:
                suffix = f"{row['elapsed']:.3f} 秒"
                if key == "first_input":
                    suffix += f"，派发={row.get('dispatch', '未知')}"
                if key == "first_attack":
                    suffix += "，" + obs(row)["hunter_action_name"].rsplit(".", 1)[-1]
            lines.append(f"- {label}为{suffix}。")
        lines += ["", f"## 最近记录 {s['name'][-6:]} 全交战段最长三段血量不变", "",
                  "以目标血量连续可读为边界，切换部位与程序内部阶段不会拆分同一段。"
                  "这些区间可以包含正常追击、补给与伏地等待。", ""]
        for w in s["windows"]:
            mix = "、".join(f"{k} {v:.1f} 秒" for k, v in w["mix"].most_common(3))
            lines.append(f"- {w['first']:.1f}–{w['last']:.1f} 秒（{w['last']-w['first']:.1f} 秒）。"
                         f"{mix}。确认已派发 {w['sent']} 条输入。")
    lines += ["", "逻辑层处理的物品请求另走游戏内接口。执行器返回成功仅表示已提交输入；猎人是否采用输入由实际动作类判断。",
              "", "同一读数最多外推 1.5 秒，较长采样间隙单列为未知。血量缺失或间隙过长时重开统计，"
              "掉血合计采用相邻有效样本中的下降量，可包含随从或环境伤害。攻击动作占用整段动作，包括前后摇。"]
    skipped = [p.stem[-6:] for p, s in summaries if s is None or s.get("opening_only")]
    if skipped:
        lines += ["", "未记录符合接敌条件的日志：" + "、".join(skipped) + "。"]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="*", default=[Path(__file__).resolve().parent / "runs"])
    parser.add_argument("--seconds", type=float, default=90)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if not math.isfinite(args.seconds) or args.seconds <= 0:
        parser.error("--seconds must be positive and finite")
    paths = sorted({f for p in args.paths for f in (p.glob("*.jsonl") if p.is_dir() else [p])})
    result = report(paths, args.seconds)
    if args.output:
        args.output.write_text(result, encoding="utf-8")
    else:
        print(result, end="")


if __name__ == "__main__":
    main()
