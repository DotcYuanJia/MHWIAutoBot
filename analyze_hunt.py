"""Generate a short combat trace review. Uses only Python's standard library."""
import argparse
import collections
import json
import math
import statistics
from pathlib import Path
from autobot.quests import rey_mission
from autobot.review import action_lines, english_report, outcome_key


MAX_GAP = 1.5  # heartbeat data is logged approximately once per second
ATTACKS = ("cVerticalSlash", "cStrongVerticalSlash", "cSpiritVerticalSlash", "cSideSlash",
           "cStrongSideSlash", "cSpiritSideSlash", "cUpSlash", "cParrySlash", "cPenetrateSlash",
           "cCloseSlash", "cStealthAttack", "cStealthJumpAttack", "cStrike", "cKick")
MOVE = ("cWalk", "cRun", "cDash", "cMove", "cPorterRide")
ITEM_NAMES = {"max_potion":"秘药", "mega_potion":"回复药 G", "potion":"回复药", "well_done_steak":"烤熟的肉",
              "might_seed":"怪力种子", "demon_powder":"鬼人粉尘", "demondrug":"鬼人药", "mega_demondrug":"鬼人药 G",
              "whetstone":"砥石","ancient_potion":"远古秘药","dust_of_life":"生命大粉尘","lifepowder":"生命粉尘"}


def obs(row):
    return row.get("obs") or {}


def numeric(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def sighting(row):
    o = obs(row)
    mission_id = (row.get("quest") or {}).get("mission_id", o.get("selected_mission_id", 450))
    return (row.get("foreground") is not False and not o.get("loading") and
            o.get("playing") is True and o.get("target_found") is True
            and numeric(o.get("target_hp")) and o.get("quest_id") == mission_id)


def linked(left,right,gap=MAX_GAP):
    def identity(r):
        o=obs(r)
        return (r.get("boot"),r.get("session"),o.get("quest_id"),o.get("target_unique_index"))
    return (sighting(left) and sighting(right) and identity(left)==identity(right)
            and 0<right["elapsed"]-left["elapsed"]<=gap+1e-9)


def actor(row):
    o = obs(row)
    name = (o.get("hunter_action_name") or "").rsplit(".", 1)[-1]
    if not name:
        return "无回读"
    if name.startswith("cDie") or "Respawn" in name:
        return "猫车/复归"
    if o.get("damage_action") or name.startswith(("cDamage", "cSmash", "cDownFace")) or ("Slip" in name and "StandUp" in name):
        return "受击硬直"
    if name.startswith(("cGuard","cDodge","cAimDodge","cEscapeDodge","cParrySlashHit","cTackle")) or o.get("guard_active"):
        return "格挡/回避"
    if name in {"cWpDodgeOff","cWpMoveOff","cWpOff"}:
        return "收刀"
    if name.startswith(ATTACKS):
        return "攻击动作"
    if "Charge" in name:
        return "蓄力过渡"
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
    if cmd in {"radial_page","radial_use"}:
        return "手柄轮盘"
    if cmd == "turn" or detail == "align hunter with strike point":
        return "转向"
    if cmd in {"approach", "mount", "dismount", "sprint"} or detail in {
        "riding to target", "waiting for Seikret", "move to a reachable flank"}:
        return "接近/寻路"
    if cmd=="strafe" and ("heal" in detail or "drink" in detail):
        return "撤离恢复"
    if cmd=="strafe" and (obs(row).get("decision_owner")=="movement" or "reposition" in detail
            or detail=="move to a reachable flank"):
        return "接近/寻路"
    if cmd in {"guard", "dodge", "tackle", "strafe"}:
        return "防守"
    if cmd in {"attack", "charge", "secondary", "offset", "focus_strike","sneak_attack"}:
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
        if not sighting(row) or o.get("loading"):
            current = previous = None
            continue
        hp = o["target_hp"]
        comparable = previous and linked(previous,row)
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
            prior_move, before, earlier = previous
            fresh = linked(earlier,row,.35)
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
        previous = move, sample, row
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
        if detail not in actions or row.get("dispatch") != "sent" or not sighting(row):
            continue
        first = obs(row)
        seq = []
        for later in rows[index+1:index+30]:
            sample = obs(later)
            if (later["elapsed"] - row["elapsed"] > 1.35 or not later.get("foreground")
                    or not linked(rows[index+len(seq)],later,.65)):
                break
            seq.append(sample)
        move = (first.get("action_name") or "").split(".")[-1]
        actor_moves = [(s.get("hunter_action_name") or "").split(".")[-1] for s in seq]
        requested = (row.get("intent") or {}).get("action")
        if "roar" in detail and any(a.startswith("cDamageEar") for a in actor_moves):
            result = "捂耳"
        elif requested == "guard" and any(s.get("just_guard_action") and a in ("cGuardReaction_Tech","cGuardReaction_TechMiddle") for s, a in zip(seq, actor_moves)):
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
            status = "，".join(outcomes.get(w[k],w[k]) for k in ("skip","result") if w.get(k))
            if not status:
                status = "已确认首次命中" if hit else "尚无终态"
            lines.append(f"| {w['elapsed']:.2f} 秒 | {stable} | {w['requests']} / {w['consumed']} / {entities} | {heavy} | {feedback} | {status} |")
        lines += ["", "扣包与本猎人的新桶实体分别核对。首个回调要求序号紧接本轮睡稳基线。"
                  "它能确认主猎人对目标产生伤害，动作名本身无法区分剑击与爆炸。"
                  "头部判断依据实际受击关节，或火龙和煌雷龙的普通部位类别及索引。"]
    return lines


def king_hunt_metrics(rows):
    """Foreground evidence for a single Rey Dau event. Never bridge a data gap."""
    def pilot(row):
        return rey_mission(obs(row),row.get("quest"))

    def playing(row):
        o = obs(row)
        return pilot(row) and o.get("playing") is True and not o.get("loading")

    def valid(row):
        o = obs(row)
        return (playing(row) and row.get("foreground") is True and row.get("phase") not in
                {"idle", "loading", "loot", "rewards", "quest_end", "failed", "complete"}
                and o.get("target_found") is True and numeric(o.get("target_hp")))

    def identity(row):
        o = obs(row)
        uid = o.get("target_unique_index")
        target = ("uid",uid) if numeric(uid) and uid >= 0 else ("object",o.get("target_object_address"))
        return row.get("session"),row.get("boot"),o.get("quest_id"),target

    def counters(o):
        n, d = o.get("hit_count"), o.get("hit_damage")
        if (o.get("hit_tracking") is True and o.get("hit_hook_ready") is not False and not o.get("hit_hook_error") and
                numeric(n) and n >= 0 and numeric(d) and d >= 0):
            return n,d

    started = next((i for i,r in enumerate(rows) if playing(r)), None)
    if started is None:
        return None
    # Use the last live hunter/monster sample or the observed quest end; a
    # long rewards screen must not reduce a combat rate.
    stop = next((i for i in range(started,len(rows)) if
                 (pilot(rows[i]) and (obs(rows[i]).get("ending") or obs(rows[i]).get("success")
                                      or obs(rows[i]).get("failed") or obs(rows[i]).get("result")
                                      or (valid(rows[i]) and obs(rows[i])["target_hp"] <= 0)))
                 or rows[i].get("phase") in {"quest_end","rewards","failed","complete"}), None)
    if stop is None:
        stop = max(i for i in range(started,len(rows)) if playing(rows[i]))
    data = rows[started:stop+1]
    if not any(valid(r) for r in data):
        return None
    contact = next((r["elapsed"] for r in data if valid(r) and obs(r).get("in_combat") is True
                    and numeric(obs(r).get("distance")) and obs(r)["distance"] <= 35), None)

    def window(start, end):
        s = {"start":start,"end":end,"span":max(0,end-start),"coverage":0.0,"callback_time":0.0,
             "health_time":0.0,"stun_time":0.0,"ear_time":0.0,"stun_coverage":0.0,
             "hits":0,"damage":0.0,"drops":0,"hp_lost":0.0,"largest":None,
             "baseline":None,"callback_segments":0,"counter_resets":0}
        previous_counter_pair = False
        for a,b in zip(data,data[1:]):
            t0,t1=a["elapsed"],b["elapsed"]
            dt=t1-t0
            if (t0 < start or t1 > end or not 0 < dt <= .65+1e-9
                    or not valid(a) or not valid(b) or identity(a) != identity(b)
                    or identity(a)[-1][1] is None):
                previous_counter_pair=False
                continue
            x,y=obs(a),obs(b)
            s["coverage"] += dt
            ac,bc=counters(x),counters(y)
            if ac and bc:
                dn,dd=bc[0]-ac[0],bc[1]-ac[1]
                if (dn==0 and dd==0) or (dn>0 and dd>0):
                    if not previous_counter_pair:
                        s["callback_segments"] += 1
                        if s["baseline"] is None:
                            s["baseline"] = {"at":t0,"count":ac[0],"damage":ac[1]}
                    previous_counter_pair=True
                    s["hits"]+=dn
                    s["damage"]+=dd
                    s["callback_time"]+=dt
                else:
                    s["counter_resets"] += int(dn<0 or dd<0)
                    previous_counter_pair=False
            else:
                previous_counter_pair=False
            if numeric(x.get("health")) and numeric(y.get("health")) and min(x["health"],y["health"])>=0:
                s["health_time"] += dt
                lost=x["health"]-y["health"]
                if lost >= 10:
                    s["drops"]+=1
                    s["hp_lost"]+=lost
                    if not s["largest"] or lost>s["largest"]["lost"]:
                        s["largest"] = {"at":t1,"lost":lost,"before":x["health"],"after":y["health"],
                            "action_before":x.get("action_name"),"action_after":y.get("action_name"),
                            "cap_fell":numeric(x.get("max_health")) and numeric(y.get("max_health"))
                                       and y["max_health"]<x["max_health"]}
            if x.get("hunter_action_name") or isinstance(x.get("damage_action"),bool):
                s["stun_coverage"]+=dt
                action=(x.get("hunter_action_name") or "").rsplit(".",1)[-1]
                if actor(a)=="受击硬直" or (x.get("damage_action") is True and not action.startswith(("cDie","cRespawn"))):
                    s["stun_time"]+=dt
                    if action.startswith("cDamageEar"):
                        s["ear_time"]+=dt
        return s

    end=data[-1]["elapsed"]
    key=obs(data[0]).get("quest_asset_id") or (data[0].get("quest") or {}).get("asset_id","600100")
    asset = str(key or "600100")
    return {"asset_id":asset, "title":"沙之古城的睥睨者" if asset=="650002" else "无言的闪光",
            "full":window(data[0]["elapsed"],end),
            "first90":window(contact,min(end,contact+90)) if contact is not None else None}


def king_hunt_lines(name, summary):
    lines=["",f"### {summary.get('title','无言的闪光')} · 前台实战 {name[-6:]}","",
           "| 区间（控制器秒） | 有效相邻样本覆盖 | 主猎人回调增量 | 回调覆盖 / 每分钟伤害 | 明显掉血（次数 / 合计） | 受击硬直（含捂耳） |",
           "| --- | ---: | ---: | ---: | ---: | ---: |"]
    notes=[]
    for title,s in (("接敌首 90 秒",summary["first90"]),("本场记录",summary["full"])):
        if s is None: continue
        frac=100*s["coverage"]/s["span"] if s["span"]>0 else 0
        output=(f"{s['hits']:.0f} 中 / {s['damage']:.1f}" if s["callback_time"]>0 else "无可比回调")
        rate=(f"{s['callback_time']:.1f} s / {s['damage']*60/s['callback_time']:.1f}" if s["callback_time"]>0 else "—")
        hp=f"{s['drops']} / {s['hp_lost']:.1f} HP" if s["health_time"]>0 else "体力不可比"
        stun=f"{s['stun_time']:.1f} s（捂耳 {s['ear_time']:.1f} s）" if s["stun_coverage"]>0 else "无动作读数"
        lines.append(f"| {title} {s['start']:.2f}–{s['end']:.2f} | {s['coverage']:.1f}/{s['span']:.1f} s（{frac:.1f}%） | {output} | {rate} | {hp} | {stun} |")
        drop=s["largest"]
        if drop:
            before=(drop["action_before"] or "未知").rsplit(".",1)[-1]
            after=(drop["action_after"] or "未知").rsplit(".",1)[-1]
            action=before if before==after else before+" → "+after
            notes.append(f"- {title}最大一次掉血在 {drop['at']:.2f} 秒，从 {drop['before']:.1f} 降至 {drop['after']:.1f} HP（−{drop['lost']:.1f}）。同期怪物动作 {action}。"
                         +("此时体力上限也下降。" if drop["cap_fell"] else ""))
        b=s["baseline"]
        if b:
            notes.append(f"- {title}首段回调基线在 {b['at']:.2f} 秒，为 {b['count']:.0f} 中 / {b['damage']:.1f} 伤害。共 {s['callback_segments']} 段连续回调，体力可比 {s['health_time']:.1f} 秒，动作可读 {s['stun_coverage']:.1f} 秒。")
        elif s["health_time"]>0 or s["stun_coverage"]>0:
            notes.append(f"- {title}体力可比 {s['health_time']:.1f} 秒，动作可读 {s['stun_coverage']:.1f} 秒。")
    lines.extend(["",*notes,"",
        "整场从日志首次观察到任务进行时起，止于任务结束信号或最后一次进行中读数。首 90 秒从前台首次确认目标、交战且距离不超过 35 米时起。"
        "只比较前台同目标、同会话且相邻不超过 0.65 秒的两条记录。缺读、切后台、回调回零后重新取基线，首条累计值不计作新伤害。",
        "主猎人伤害取对该目标的回调差值，每分钟伤害按回调可比时长计算。明显掉血统计相邻体力净下降至少 10 点，每段观测的硬直按前一条动作累计。怪物动作仅供定位，无法单凭同时出现确认伤害来源。"])
    return lines


def execution_review(rows, lang="zh-CN"):
    """Summarize emitted controls separately from physical readback."""
    count=collections.Counter()
    shots={}
    sharp={}
    for r in rows:
        if r.get("foreground") is not True:continue
        o=obs(r)
        mission=o.get("quest_id")
        goal=r.get("quest") or {}
        asset=o.get("quest_asset_id",goal.get("asset_id"))
        if not rey_mission(o,goal) or o.get("loading"):continue
        if asset=="650002" and (o.get("target_id")!=23 or o.get("target_legendary")!=2):continue
        identity=(r.get("boot"),r.get("session"),mission,o.get("target_unique_index"),o.get("target_object_address"))
        count["skips"]+=r.get("skipped_statuses",0)
        if o.get("target_found"):count["frames"]+=1
        roll=o.get("roll_sheathe")
        cmd=r.get("intent") or {}
        a=cmd.get("action")
        if r.get("dispatch")=="sent":
            if a=="guard" and cmd.get("storm_guard"):count["storm_sent"]+=1
            if a=="secondary" and cmd.get("leap"):count["leap"]+=1
            if a=="focus_strike":count["finish" if cmd.get("wound_finish") else "pierce"]+=1
            if o.get("early_chain"):count["early_chain"]+=1
            if o.get("early_draw"):count["early_draw"]+=1
            if o.get("approach_prediction"):count["steered"]+=1
            if (o.get("ride_orbit") or {}).get("mode")=="land":count["land"]+=1
            if roll:count["allow" if roll.get("allowed") else "protect"]+=1
            if a=="offset":count["offset"]+=1
            if a=="attack" and cmd.get("offset_follow"):count["follow_sent"]+=1
            if a in ("attack","charge","focus_strike","secondary"):
                point=o.get("aim_decision") or {}
                if point.get("prediction"):count["lead"]+=1
                if point.get("reranked") and point.get("applied"):count["rerank"]+=1
                if point.get("draw_lead") is not None:count["direction"]+=1
            if o.get("glide_path") and a in ("dodge","strafe"):count["glide"]+=1
            if o.get("ground_escape") and a in ("dodge","strafe","guard"):count["current"]+=1
            if o.get("offline_notice") and a=="confirm":count["notices"]+=1
        storm=o.get("storm_result")
        if storm and storm.get("result") and numeric(storm.get("request")):
            key=("storm",identity,storm["request"])
            if not count[key]:
                count[key]=1
                count["storm_"+storm["result"]]+=1
                if storm.get("after_offset") and storm["result"]=="perfect":count["post_perfect"]+=1
        special=o.get("finisher_result") or {}
        if special.get("kind")=="leap" and numeric(special.get("at")):
            for confirmed in (["contact","reaction"] if special["state"]=="reaction" else [special["state"]]):
                key=("finisher",identity,special["at"],confirmed)
                if not count[key]:
                    count[key]=1
                    count[special["kind"]+"_"+confirmed]+=1
        response=o.get("offset_response") or {}
        at=response.get("at")
        if not numeric(at) and numeric(response.get("age")) and numeric(r.get("observed_at")):
            at=round(r["observed_at"]-response["age"],3)
        if numeric(at):
            if response.get("started") or response.get("state")=="startup" or response.get("proof"):
                count[("started",identity,at)]=1
            if response.get("proof"):
                count[("counter",identity,at)]=1
                if response.get("state")=="follow_observed":count[("follow_seen",identity,at)]=1
        if o.get("rail_sensor_error") or o.get("ground_sensor_error"):count["error"]+=1
        ev=o.get("rail_events") or {}
        beam=ev.get("beam") or {}
        if numeric(beam.get("at")):
            key=identity,beam["at"]
            s=shots.setdefault(key,{})
            if beam.get("contact"):s["contact"]=True
            if numeric(o.get("rail_warning_error")):s["error"]=o["rail_warning_error"]
        if (r.get("item_request") or {}).get("name")=="whetstone":
            req=r["item_request"]
            req["accepted"]=req.get("accepted") is True or (a=="use_selected" and r.get("dispatch")=="sent")
            if req["accepted"]:count["stone"]+=1
        job=o.get("sharpening") or {}
        if job.get("state") in ("confirmed","unconfirmed") and numeric(job.get("elapsed")) and numeric(r.get("observed_at")):
            at=round(r["observed_at"]-job["elapsed"],3)
            sharp[at]=dict(verified=job["state"]=="confirmed",**job)
    for event in ("started","counter","follow_seen"):
        count[event]=sum(1 for key in count if isinstance(key,tuple) and key[0]==event)
    fc = None
    if count["pierce"] or count["finish"]:
        from calibration.focus_review import measure as focus_measure
        fc = focus_measure(rows)["count"]
    if lang == "en":
        return action_lines(count, sharp, fc), sharp
    offsets=count["counter"]
    errors=[s["error"] for s in shots.values() if "error" in s]
    lines=[]
    if any(count[k] for k in ("lead","glide","allow","protect","offset","stone","current","notices",
                              "storm_sent","leap","pierce","steered","early_draw","early_chain")) or shots:
        lines=["### 选点、收刀与近身雷炮","",
               f"- 有历史轨迹可查的进攻派发 {count['lead']} 次，其中改选部位 {count['rerank']} 次，修正拔刀方向 {count['direction']} 次。"
               f"俯冲路径参与 {count['glide']} 次走位或翻滚。次数按按键派发计。",
               f"- 滚中允许收刀 {count['allow']} 次，保留防御取消 {count['protect']} 次。"
               f"地面放电影响 {count['current']} 次走位或防御。",
               f"- 抵消上捞派发 {count['offset']} 次，观察到起手 {count['started']} 次，有成功证据 {offsets} 次。追击派发 {count['follow_sent']} 次，"
               f"追击动作回读 {count['follow_seen']} 次。"]
        if count["steered"] or count["early_draw"] or count["early_chain"]:
            lines.append(f"- 接近阶段预先修正转向 {count['steered']} 次，提前拔刀 {count['early_draw']} 次，"
                         f"提前衔接连段 {count['early_chain']} 次，绕行后主动下鸟 {count['land']} 次。")
        if count["storm_sent"]:
            lines.append(f"- 为延迟放电派发格挡 {count['storm_sent']} 次。精防动作与标志同时出现 {count['storm_perfect']} 次，"
                         f"普通格挡反应 {count['storm_guarded']} 次，仅举剑 {count['storm_stance_only']} 次，"
                         f"受击中断 {count['storm_interrupted']} 次。上捞后精防 {count['post_perfect']} 次。"
                         "只描述窗口内的反应，无法排除同时接触的其他伤害。")
        if count["leap"]:
            lines.append(f"- 历史飞身横扫请求 {count['leap']} 次，确认命中 {count['leap_contact']} 段，随后硬直 {count['leap_reaction']} 段。")
        if fc is not None:
            lines.append(f"- 集中贯穿斩输入 {count['pierce']} 次，追加 {count['finish']} 次。连续样本内配对起手 {fc['paired']} 次，"
                         f"确认命中 {fc['contact']} 段，弱点分支内新出现暴击硬直 {fc['critical']} 次。"
                         "一次连段可能有多个伤害回调。")
        if shots:
            text=(f"- 近身雷炮发射事件 {len(shots)} 次，读到地形接触坐标 {sum(bool(s.get('contact')) for s in shots.values())} 次。")
            if errors:text+=f"预警与发射均有坐标 {len(errors)} 次，差距中位数 {statistics.median(errors):.2f} 米。"
            lines.append(text)
        lines.extend([f"- 骑乘磨刀请求 {count['stone']} 次，斩味恢复 {sum(j['verified'] for j in sharp.values())} 次。"
                      f"识别并派发离线提示关闭 {count['notices']} 次。",
                      f"- 序号跳过 {count['skips']} 帧，传感器报错 {count['error']} 条。缺帧可能来自状态发布或采样间隔，不能据此推算漏按键数。"])
    return lines,sharp


def decision_counts(rows):
    """Attribute a chosen hold separately from a later adapter replacing the key."""
    stages=collections.Counter()
    holds=collections.Counter()
    changes=collections.Counter()
    advisory=collections.Counter()
    for r in rows:
        o=obs(r)
        if r.get("phase")!="hunt" or not r.get("foreground") or not o.get("decision_stage"):
            continue
        stage=o["decision_stage"]
        stages[stage]+=1
        if not (r.get("intent") or r.get("item_request")):
            holds[stage]+=1
        change=o.get("decision_change")
        if change:
            changes[(change.get("from"),change.get("to"))]+=1
        x=o.get("exchange") or {}
        if x.get("advice"):
            advisory[x["advice"]]+=1
    return dict(stages=stages,holds=holds,changes=changes,advisory=advisory)


def summarize(path, seconds, lang="en"):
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
    king = king_hunt_metrics(rows)
    if start is None:
        if opening or wakes or king:
            return {"name":path.stem,"quest":rows[0].get("quest"),"opening_only":True,"opening":opening,"wakes":wakes,"king":king}
        return None
    begin = rows[start]["elapsed"]
    terminal = next((r["elapsed"] for r in rows[start:] if r.get("phase") in {"complete", "failed"}
                     or (sighting(r) and obs(r)["target_hp"] <= 0)), rows[-1]["elapsed"])
    end = min(begin + seconds, terminal)
    selected = [r for r in rows[start:] if r["elapsed"] <= end]
    states, decisions, dispatch, near = (collections.Counter() for _ in range(4))
    damage, longest = 0.0, (0.0, begin, begin)
    prior = rows[start-1] if start else None
    last_hp = obs(prior).get("target_hp") if prior and linked(prior,rows[start]) else None
    stable_from = None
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
            last_hp, stable_from = None, None
            continue
        hp = obs(row)["target_hp"]
        contiguous = last_hp is not None and linked(rows[start+index-1], row)
        if contiguous and hp < last_hp:
            damage += last_hp - hp
        if not contiguous or stable_from is None or abs(hp - last_hp) > 0.01:
            stable_from = t
        span = t - stable_from
        if span > longest[0]:
            longest = (span, stable_from, t)
        last_hp = hp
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
    first_input = next((r for r in rows[arrival:] if sighting(r) and decision(r) == "出招请求"
                        and r.get("dispatch")=="sent"), None)
    first_attack = next((r for r in rows[arrival:] if sighting(r) and actor(r) == "攻击动作"), None)
    first_drop = next((r for p, r in zip(rows[arrival:], rows[arrival+1:])
                       if linked(p,r)
                       and obs(r)["target_hp"] < obs(p)["target_hp"] - 0.01), None)
    intents = sum(dispatch.values())
    wheel = sum((r.get("intent") or {}).get("action") == "next_item" and r.get("dispatch") == "sent"
                for r in rows)
    execution,sharp=execution_review(rows, lang)
    radial=collections.Counter((r.get("intent") or {}).get("action") for r in rows if r.get("dispatch")=="sent"
                   and (r.get("intent") or {}).get("action") in ("radial_page","radial_use"))
    requests = {r["item_request"]["at"]: dict(r["item_request"],dispatch=r.get("dispatch")) for r in rows
                if (r.get("item_request") or {}).get("at") is not None}
    receipts = {r["last_item"]["at"]: r["last_item"] for r in rows
                if (r.get("last_item") or {}).get("at") in requests}
    for t,req in requests.items():
        if req.get("name")=="whetstone" and round(t,3) in sharp:
            receipts[t]=sharp[round(t,3)]
    final_obs = [obs(row) for row in rows if sighting(row)]
    return dict(name=path.stem, opening=opening, wakes=wakes, king=king, quest=rows[start].get("quest"), moves=move_samples(rows), flashes=list(flash_samples(rows)),
                version=rows[0].get("runtime_version"), policy=decision_counts(rows),
                reactions=list(reaction_samples(rows)), forecasts=forecast_results(rows),execution=execution,
                target_start=final_obs[0]["target_hp"], target_last=final_obs[-1]["target_hp"],
                hit_count=max((o.get("hit_count") or 0 for o in final_obs), default=0),
                hunter_damage=max((o.get("hit_damage") or 0 for o in final_obs), default=0),
                result=rows[-1].get("result_info"), loot=rows[-1].get("loot"),
                trial_stop=rows[-1].get("trial_stop"),trial_end=rows[-1]["elapsed"],
                trial_first=next((r["elapsed"]for r in rows if r.get("foreground") and r.get("phase")=="hunt"
                                  and sighting(r) and not obs(r).get("mounted")
                                  and (obs(r).get("distance") or 999)<=16),None),
                begin=begin, duration=end-begin, decisions=decisions,
                states=states, dispatch=dispatch, intents=intents, damage=damage, longest=longest, mix=mix,
                near=near, idle_orders=idle_orders,
                distance=(min(dist), max(dist)) if dist else None, initial_hp=obs(rows[start])["target_hp"],
                windows=progress_windows(rows, begin, terminal),
                arrival=rows[arrival]["elapsed"], first_input=first_input, first_attack=first_attack, first_drop=first_drop,
                wheel=wheel, radial=radial, item_requests=requests, item_receipts=receipts,
                final_phase=rows[-1].get("phase"), outcome=rows[-1].get("outcome"), resumed=start == 0)


def report(paths, seconds, lang="en"):
    if lang not in ("en", "zh-CN"):
        raise ValueError("Expected en or zh-CN")
    summaries = [(p, summarize(p, seconds, lang)) for p in paths]
    if lang == "en":
        return english_report(summaries)
    usable = [s for _, s in summaries if s is not None and not s.get("opening_only")]
    lines = ["# 狩猎复盘", ""]
    if usable:
        latest = usable[-1]
        goal = latest["quest"] or {}
        result = latest["result"] or {}
        loot = latest["loot"] or {}
        outcome = {"complete":"已通关并完成结算", "failed":"任务失败",
                   "unconfirmed":"未确认通关", "blocked":"运行中止",
                   "clear_only":"已确认通关，自动领取未确认", "trial":"短测停止，未等待任务结算"
                   }.get(outcome_key(latest), "未记录终局")
        damage_line = f"主猎人命中回调累计 {latest['hit_count']} 次，共 {latest['hunter_damage']:.1f} 伤害。"
        if latest.get("king"):
            full=latest["king"]["full"]
            damage_line=(f"连续可比的前台主猎人回调增加 {full['hits']:.0f} 中、{full['damage']:.1f} 伤害。"
                         if full["callback_time"]>0 else "缺少可比较的前台主猎人伤害回调。")
        lines += [f"**{goal.get('title_zh') or goal.get('title', '无言的闪光')}** · {latest['name']} · {outcome}", "",
                  f"目标血量从 {latest['target_start']:.1f} 到最后读数 {latest['target_last']:.1f}。"+damage_line]
        version=latest.get("version")
        if version:
            mode="按需评分" if version.get("lean") else "标准记录"
            lines.extend(["",f"运行版本　Lua `{version.get('lua') or '未知'}` · 控制器 `{version.get('host') or '未知'}` · {mode}"])
        if latest.get("trial_stop"):
            reason=latest["trial_stop"]
            stop={"contact budget reached":"已达到接敌时限","no contact within travel budget":"赶路超时",
                  "two complete swings without a matching hit":"连续两刀未观察到对应伤害回调",
                  "faint after contact":"接敌后体力归零"}.get(reason)
            if not stop and reason.startswith("critical contact, HP -"):
                stop="一次接触期间体力净降 "+reason.rsplit("-",1)[-1]+" 点"
            duration=latest["trial_end"]-latest["trial_first"] if latest["trial_first"] is not None else None
            clock=f"下鸟后首次进入目标 16 米内至停止共 {duration:.2f} 秒。" if duration is not None else ""
            lines+=["",clock+(stop or reason)+"，控制器停止输入。游戏本身可能继续计时。"]
        if result:
            lines += ["", f"结算记录显示 {result.get('members', '未知')} 名猎人，"
                      f"任务用时 {(result.get('clear_time_ms') or 0)/1000:.2f} 秒，"
                      f"脚本发起剥取 {loot.get('carve_requests', 0)} 次，观察到剥取动作 {loot.get('carve_animations', 0)} 段。"]
            for mode, claim in (loot.get("claims") or {}).items():
                label = "鉴定" if mode == "JUDGE" else "任务奖励"
                lines.append(f"{label}共 {claim.get('initial', '未知')} 栏，待领取 {claim.get('remaining', '未知')} 栏。")
        policy=latest.get("policy") or {}
        if policy.get("stages"):
            lines.extend(["","### 战斗决策归属","",
                          "统计前台交战采样。未发新指令可能是保持按键或等待动作解锁，不能直接换算为浪费时间。","",
                          "| 决策阶段 | 采样 | 未发新指令 |","|---|---:|---:|"])
            for kind,n in policy["stages"].most_common():
                lines.append(f"| `{kind}` | {n} | {policy['holds'][kind]} |")
            changes=policy["changes"]
            aim=changes["hold","blade_aim"]
            lines+=["",f"末端修正中，{aim} 条是在保持时补充镜头或刀向跟踪，"
                     f"另有 {sum(changes.values())-aim} 条改变了其他动作类型。"
                     f"弱预测只作提示的采样共 {sum(policy['advisory'].values())} 条。"]
            if changes:
                lines+=[""," · ".join(f"`{a} → {b}` {n}" for (a,b),n in changes.most_common(8))]
        if latest["execution"]:lines+=["",*latest["execution"]]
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
        if sample and sample.get("king"):
            lines.extend(king_hunt_lines(sample["name"],sample["king"]))
            lines.append("")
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
        lines += ["", f"## {goal.get('title_zh') or goal.get('title', '无言的闪光')} · {goal.get('enemy_name_zh') or goal.get('enemy_name', '煌雷龙')} · 整场动作记录", "",
                  "按猎人掉血或命中时记录到的怪物动作归组。掉血帧是观察值，可能包含雷击延迟和场地伤害。只计算相邻间隔不超过 0.35 秒的样本。",
                  "", "| 怪物动作 | 动作库 / 编号 | 猎人掉血帧 | 猎人掉血 | 猎人命中 | 猎人伤害 |",
                  "| --- | --- | --- | ---: | ---: | ---: |"]
        for (name, bank, motion), data in sorted(s["moves"].items(), key=lambda pair: -pair[1]["loss"]):
            if data["frames"] or data["hits"]:
                frames = "、".join(data["frames"]) or "—"
                lines.append(f"| {name} | {bank} / {motion} | {frames} | {data['loss']:.1f} | "
                             f"{data['hits']} | {data['damage']:.1f} |")
        lines += ["", "## 最近一场的用药与移动", ""]
        if s.get("radial"):
            lines.append(f"轮盘换页 {s['radial']['radial_page']} 次，使用输入 {s['radial']['radial_use']} 次。"
                         "手柄派发与背包、斩味变化分别核对。")
        if s["wheel"]:
            lines.append(f"旧物品栏切换 {s['wheel']} 次。")
        if s["item_requests"]:
            lines += ["", "| 道具 | 主动作 | 请求 | 游戏回读 | 前后净位移 |",
                      "| --- | --- | --- | --- | ---: |"]
            for t, req in s["item_requests"].items():
                receipt = s["item_receipts"].get(t, {})
                distance = receipt.get("distance_m")
                result = "已生效" if receipt.get("verified") else "未确认"
                if receipt.get("used") and receipt["used"]!=req["name"]:
                    result+="（"+ITEM_NAMES.get(receipt["used"],receipt["used"])+"）"
                sent="已请求" if req.get("accepted") else "已拒绝"
                if req.get("path")=="gamepad_radial":
                    sent="轮盘已派发" if req.get("dispatch")=="sent" else "轮盘未派发"
                primary = {"strafe":"侧移或撤离", "approach":"接近", "use_item":"使用道具"}.get(req["primary"],req["primary"])
                if req.get("mounted"):
                    primary = "骑乘"
                lines.append(f"| {ITEM_NAMES.get(req['name'],req['name'])} | {primary} | "
                             f"{sent} | {result} | "
                             f"{f'{distance:.1f} 米' if numeric(distance) else '—'} |")
        lines += ["", f"## 最近记录 {s['name'][-6:]} 的到场与第一次出手", "",
                  f"首次在地面进入目标根节点 16 米内为 {s['arrival']:.3f} 秒。"
                  "这是几何到场点。游戏的交战标志可能更晚。", ""]
        for label, key in (("首次已派发进攻", "first_input"), ("首个实际攻击动作", "first_attack"),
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
    parser.add_argument("--lang", choices=("en", "zh-CN"), default="en",
                        help="English summary (default) or detailed Simplified Chinese diagnostics.")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if not math.isfinite(args.seconds) or args.seconds <= 0:
        parser.error("--seconds must be positive and finite")
    paths = sorted({f for p in args.paths for f in (p.glob("*.jsonl") if p.is_dir() else [p])})
    result = report(paths, args.seconds, args.lang)
    if args.output:
        args.output.write_text(result, encoding="utf-8")
    else:
        print(result, end="")


if __name__ == "__main__":
    main()
