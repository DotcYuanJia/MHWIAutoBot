"""Review the airborne fan shot and the ensuing great sword punish, quest 600100.
Read-only, accepts a partial JSONL recording. Every time below uses the game
observation clock, never the absolute Windows time or the quest clock.
"""
from pathlib import Path
from statistics import median
from collections import Counter
import argparse
import math

if __package__:
    from .duel_windows import stream, same_hunt, name
    from .guard_clock import receipts, tag
else:
    from duel_windows import stream, same_hunt, name
    from guard_clock import receipts, tag

RISE = "cRailgunFly"
SHOT = "cToRailgunFly"
LEAP = "cSpiritSideSlash"
PIERCE = "cPenetrateSlash"


def action(r):
    return name(r["obs"].get("action_name"))


def hunter(r):
    return name(r["obs"].get("hunter_action_name"))


def sent(r):
    return (r.get("intent") or {}) if r.get("dispatch") == "sent" else {}


def stamp(r):
    return r["observed_at"]


def tick(r):
    o = r["obs"]
    return o.get("motion_bank_id"), o.get("motion_id"), o.get("action_frame", -1)


def lane(r):
    bank, clip, _ = tick(r)
    return (action(r) == SHOT and bank == 50 and clip in (169, 170, 171, 172))


def identity(r):
    o = r["obs"]
    return (r.get("session"), r.get("boot"), o.get("target_unique_index"), o.get("target_object_address"))


def contact_boundary(previous, current):
    """A hit can be delivered on the first observation of a stagger."""
    if not action(current).startswith(("cDamage", "cToDamage", "cBreak", "cDie")):
        return False
    a, b = previous["obs"], current["obs"]
    if (stamp(current)-stamp(previous)>.23 or a.get("hit_count") is None
            or (b.get("hit_count") or 0)<=a["hit_count"]):
        return False
    return any(e.get("direct_hunter") and e.get("uid")==a["target_unique_index"]
               and a["hit_count"] < e.get("index", -1) <= b["hit_count"]
               and name(e.get("action"))==hunter(previous)
               and stamp(previous)-.035 <= e.get("at",-1) <= stamp(current)
               for e in b.get("hit_parts") or [])


def shots(rows):
    """Group by actual action, retaining complete rises, shots and landings."""
    group = []
    for r in rows:
        valid = same_hunt(r) and r.get("observed_at") is not None
        follows = (valid and group and identity(group[-1]) == identity(r)
                   and 0 < stamp(r) - stamp(group[-1]) <= .43)
        active = valid and action(r) in (RISE, SHOT)
        if group and (not active or not follows
                      or (action(r) == RISE and action(group[-1]) == SHOT)
                      or (lane(r) and lane(group[-1]) and tick(r)[2] < tick(group[-1])[2] - 5)):
            if follows and not active and contact_boundary(group[-1],r):
                group.append(r)
            yield group, bool(follows)
            group = []
        if active:
            group.append(r)
    if group:
        yield group, False


def distance(o, point):
    a, b = o.get("player_position"), o.get(point)
    if a and b:
        return math.hypot(a["x"] - b["x"], a["z"] - b["z"])


def events(rows, uid, low, high):
    found = {}
    for r in rows:
        for e in r["obs"].get("hit_parts") or []:
            if (e.get("direct_hunter") and e.get("uid") == uid and e.get("index") is not None
                    and e.get("damage", 0) > 0 and low <= e.get("at", -1) <= high):
                found[e["index"]] = e
    return sorted(found.values(), key=lambda e:e["at"])


def hp_loss(rows):
    # Natural recovery, health cap changes and overlapping actions can
    # skew a before/after comparison. Count only observed negative steps.
    total = 0.
    for x,y in zip(rows,rows[1:]):
        a,b=x["obs"],y["obs"]
        if a.get("health") is not None and b.get("health") is not None:
            total+=max(0,min(a["health"], b.get("max_health",a["health"]))-b["health"])
    return total


def sky(r):
    return r["obs"].get("air_rail") or {}


def summarize(rows, ended):
    aim = [r for r in rows if lane(r)]
    release = next((r for r in aim if tick(r)[2] >= 107),None)
    if not release or tick(release)[2] > 123 or not any(tick(r)[2] <= 95 for r in aim):
        return
    uid = release["obs"]["target_unique_index"]
    # Match a recent laser to its owner. A warning alone is not a firing timestamp.
    fire = next((e["at"] for r in aim if r["obs"].get("beam_uid")==uid
                 for e in r["obs"].get("beam_events") or []
                 if e.get("family")=="fan" and e.get("stage")=="fire" and e.get("id")==1
                 and e.get("at") is not None and 0<=stamp(r)-e["at"]<.22
                 and abs(e["at"]-stamp(release))<.21),None)
    zero = fire if fire is not None else stamp(release)
    pulse = [r for r in rows if -.20 <= stamp(r)-zero <= .90]
    land = [r for r in rows if tick(r)[0:2] in {(2,64),(2,65)}]
    observed = rows
    if action(rows[-1]) not in (RISE,SHOT):
        rows=rows[:-1]
    after = [r for r in observed if stamp(r)>=zero]
    spent = stamp(rows[-1])-zero
    got = events(after,uid,zero,stamp(observed[-1]))
    if observed is not rows:
        got = [e for e in got if e["at"]<=stamp(rows[-1]) or name(e["action"])==hunter(rows[-1])]
    first = got[0]["at"]-zero if got else None
    choices = Counter(sky(r).get("choice") for r in rows if sky(r).get("control"))
    moves = [(sent(r).get("action"),round(stamp(r)-zero,2),r["line"]) for r in rows if sent(r)]
    keys = [(key,t,n) for key,t,n in moves if key in {"dodge","guard","tackle","attack","charge","secondary","focus_strike"}]
    return dict(line=release["line"],time=release["elapsed"],id=tick(release)[1],measured=fire is not None,
                rising=action(rows[0])==RISE,land=bool(land),ended=ended,span=spent,
                start=distance(rows[0]["obs"],"target_position"),
                body=distance(release["obs"],"target_position"),
                head=distance(release["obs"],"head_position"),
                landing=distance(land[0]["obs"],"head_position") if land else None,
                loss=hp_loss(pulse),guard=any(k=="guard" and -.65<=t<=.3 for k,t,_ in keys),
                roll=any(k=="dodge" and -.50<=t<=.3 for k,t,_ in keys),
                tracked=any("air_rail" in r["obs"] for r in rows),
                advance=any(sky(r).get("choice") in {"in","level"} and sent(r).get("action")=="approach" for r in rows),
                level=any(sky(r).get("choice")=="level" and sent(r).get("action")=="approach" for r in rows),
                under=any(sky(r).get("choice")=="under" and 0<=stamp(r)-zero<=.31 for r in rows),
                precharge=any(sky(r).get("choice")=="precharge" and sent(r).get("action")=="charge" for r in rows),
                charging=any(hunter(r)=="cCharge" for r in after),
                focus=any(sent(r).get("action")=="focus_strike" and not sent(r).get("wound_finish")
                          for r in after if stamp(r)<=stamp(rows[-1])),
                piercing=any(hunter(r).startswith(PIERCE) for r in after if stamp(r)<=stamp(rows[-1])),
                pierce_hit=any(name(e["action"]).startswith(PIERCE) for e in got),
                leap=any(hunter(r)==LEAP for r in after),
                leaphit=any(name(e["action"])==LEAP for e in got),
                first=first,damage=sum(e["damage"] for e in got),
                hits=[(name(e["action"]),round(e["at"]-zero,2),round(e["damage"],1),e.get("part_index")) for e in got],
                keys=keys, choices=dict(choices))

def takeoff(rows):
    """Match deferred RT to a real input and the first takeoff contact."""
    group=[]
    for r in rows:
        valid=(same_hunt(r) and r.get("phase")=="hunt" and r.get("observed_at") is not None
               and action(r) in ("cRailgunShortRange","cToRailgunShortRangeTakeOff"))
        if group and (not valid or identity(r)!=identity(group[-1])
                      or not 0<stamp(r)-stamp(group[-1])<=.43
                      or (tick(r)[1] in (355,356) and tick(group[-1])[1] in (365,366,367,368))):
            yield group
            group=[]
        if valid:
            group.append(r)
    if group:yield group


def timing(group):
    waits=[r for r in group if (r["obs"].get("rail_escape") or {}).get("response")=="await_guard"]
    if not waits:return None
    button=next((r for r in group if sent(r).get("action")=="guard"
                 and 0<=stamp(r)-stamp(waits[-1])<.27 and tick(r)[1] in (363,364,365,366)),None)
    if not button:return "未回读指令"
    contact=next((ev for ev in receipts(group) if 0<=ev.event["at"]-stamp(button)<=.65
                  and tick(ev.row)[1] in (365,366,367,368)),None)
    return tag(contact) if contact else "未回读接触"


def reviews(path, guards=None):
    def sampled():
        buf=[]
        for r in stream(path):
            if guards is not None and name((r.get("obs") or {}).get("action_name")) in ("cRailgunShortRange","cToRailgunShortRangeTakeOff"):
                buf.append(r)
            elif buf:
                guards.update(k for k in map(timing,takeoff(buf)) if k)
                buf.clear()
            yield r
        if buf:guards.update(k for k in map(timing,takeoff(buf)) if k)
    for group, ended in shots(sampled()):
        result=summarize(group,ended)
        if result:yield result


def fmt(x):
    return "—" if x is None else f"{x:.1f}"


def compact(x):
    response=" / ".join(tag for k,tag in (("advance","切入"),("level","改走平地"),("under","留身下"),("guard","格挡"),
                        ("roll","回避"),("precharge","预蓄"),("focus","贯穿输入"),("piercing","贯穿动作"),
                        ("pierce_hit","贯穿命中"),("leap","飞身横扫"),("leaphit","飞身横扫命中"))
                        if x[k]) or "—"
    return (f"| {x['line']} | {x['time']:.2f} | {fmt(x['body'])} | {fmt(x['landing'])} | "
            f"{response} | {fmt(x['loss'])} | {fmt(x['first'])} | {fmt(x['damage'])} |")


def report(paths):
    lines=["# 煌雷龙空中大雷射与落地反击","",
           "以同一目标的空中雷射发射回调为零点，缺失时用 50/169–172 首次读到第 107 帧或之后的时间估算。位置为水平距离，单位米。"
           "掉血统计发射前 0.20 至之后 0.90 秒的相邻下降量，可能含其他攻击。"
           "只计同一目标上的猎人直接命中。硬直首帧仅补记与上一帧猎人动作吻合的命中回调。"
           "预蓄与贯穿输入依据实际派发，贯穿动作依据 cPenetrateSlash 系列，贯穿命中只认该动作的主猎人伤害回调。"
           "历史飞身横扫仅统计 cSpiritSideSlash。切入和留身下仅表示执行了对应策略。",""]
    for path in paths:
        guards=Counter()
        all_shots=list(reviews(path,guards))
        cases=[x for x in all_shots if x["land"] and x["ended"]]
        partial=[x for x in all_shots if not (x["land"] and x["ended"])]
        lines+=["## "+path.stem[-6:],""]
        if guards:
            lines+=["起飞前调整格挡时机的片段共 "+str(sum(guards.values()))+" 次。"
                    +"、".join(f"{k} {v} 次" for k,v in guards.items())+"。未进入该分支的动作另计。",""]
        if partial:
            lines+=["以下片段在落地或恢复结束前截断，仅列出已回读的事件，单独计数。",""]
            for x in partial:
                lines+=[f"- 第 {x['line']} 行，{'已确认发射' if x['measured'] else '估计发射'}，"
                        f"记录到集中贯穿斩命中 {sum(a.startswith(PIERCE) for a, *_ in x['hits'])} 次，"
                        f"已观察的发射窗口内掉血 {fmt(x['loss'])}。"]
            lines+=[""]
        if not cases:
            lines+=["尚无完整发射及落地样本。",""]
            continue
        def med(key):
            v=[x[key] for x in cases if x[key] is not None]
            return fmt(median(v) if v else None)
        lines+=[f"可核对 {len(cases)} 段，其中有发射回调 {sum(x['measured'] for x in cases)} 段。发射时距身体中心中位 {med('body')} 米。"
                f"有直接命中 {sum(bool(x['hits']) for x in cases)} 段，首中延迟中位 {med('first')} 秒。"
                f"发射附近掉血 {sum(x['loss']>=1 for x in cases)} 段。"
                f"集中贯穿斩有输入、动作、直接命中的片段分别为 {sum(x['focus'] for x in cases)}、"
                f"{sum(x['piercing'] for x in cases)}、{sum(x['pierce_hit'] for x in cases)}。","",
               "| 行 | 日志秒 | 发射距身体 | 落地距头 | 处理 | 掉血 | 首中秒 | 伤害 |",
               "|---:|---:|---:|---:|---|---:|---:|---:|",*(compact(x) for x in cases),""]
    return "\n".join(lines)+"\n"


if __name__ == "__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("logs",nargs="+",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    result=report(args.logs)
    if args.out:args.out.write_text(result,encoding="utf8")
    else:print(result,end="")
