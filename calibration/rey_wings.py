"""Generate a read-only Markdown review of Arch-tempered Rey Dau wing attacks."""
import argparse
from collections import Counter, deque
from dataclasses import dataclass, field
import json
import math
from pathlib import Path
from statistics import median
if not __package__:
    import sys
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from autobot.quests import rey_mission


NATIVE = Path(__file__).resolve().parent / "native" / "rey_motion.json"
MAX_GAP = 0.45
BODY_AGE = 0.22
CONTACT = 2.5
FAMILIES = ("空中翼刃", "滑翔", "双翼横扫", "挥翼/砸翼")
CASES = ("身体近接", "延迟雷候选", "两种迹象重合", "来源未定")


def number(v):
    return type(v) in (int, float) and math.isfinite(v)


def action(obs):
    return (obs.get("action_name") or "").rsplit(".", 1)[-1]


def family(obs):
    name = action(obs)
    if name == "cBladeSwingFly":
        return FAMILIES[0]
    if "BladeGlide" in name:
        return FAMILIES[1]
    if "SlashLeftDouble" in name or "SlashRightDouble" in name:
        return FAMILIES[2]
    if "BladeSwing" in name or "BladeSlam" in name:
        return FAMILIES[3]
    return None


def motion(obs):
    return obs.get("motion_bank_id"), obs.get("motion_id")


def samples(path):
    with path.open("rb") as stream:
        for line_no, line in enumerate(stream, 1):
            if not line.strip():
                continue
            try:
                yield json.loads(line)
            except ValueError as error:
                if not line.endswith(b"\n") and not stream.peek(1):
                    return  # A live JSONL writer can be midway through its final record.
                raise ValueError(f"{path}, line {line_no}: {error}") from error


def read_tracks(path=NATIVE):
    data = json.loads(path.read_bytes())
    tracks = {}
    for key, leaf in data["motions"].items():
        body, sparks = set(), set()
        for t in leaf.get("timing", []):
            for frame, request in t["request_keys"]:
                if t["kind"] == "body_contact":
                    body.add(request)
                elif t["kind"] == "shell_create":
                    creator = data["creators"].get(str(request), {})
                    ready = data["shells"].get(str(creator.get("fixed_id")), {})
                    if ready.get("has_collision_component") is not False or "SparkReady" not in ready.get("name", ""):
                        continue
                    for child in ready.get("children", []):
                        effect = data["shells"].get(str(child.get("fixed_id")), {})
                        if child["when"] == "_LifespanShell" and effect.get("has_collision_component"):
                            sparks.add((frame, ready["life_s"] + effect["hit_on_s"],
                                        ready["life_s"] + effect["life_s"]))
        if body or sparks:
            tracks[tuple(map(int, key.split("/")))] = body, sorted(sparks)
    return tracks


def xy(obs, key):
    p = obs.get(key)
    if isinstance(p, dict) and number(p.get("x")) and number(p.get("z")):
        return p["x"], p["z"]


def windup_geometry(history, now, obs):
    # Compare to the actual last half-second of the inbound line, not camera axes.
    pre = [(t, o) for t, o in history if .25 <= now-t <= .70
           and number(o.get("action_frame")) and action(o) == "cBladeSwingFly"
           and motion(o) in ((50, 242), (50, 243))]
    if not pre:
        return None
    t, old = min(pre, key=lambda p: abs(now-p[0]-.48))
    e0, e1 = xy(old, "target_position"), xy(obs, "target_position")
    p0, p1 = xy(old, "player_position"), xy(obs, "player_position")
    if not all((e0, e1, p0, p1)):
        return None
    ex, ez = e1[0]-e0[0], e1[1]-e0[1]
    distance = math.hypot(ex, ez)
    if distance <= .2:
        return None
    lateral = abs((p1[0]-p0[0])*ez - (p1[1]-p0[1])*ex) / distance
    return t, old.get("action_frame"), old.get("distance"), lateral


def opportunity(obs):
    bank, m = motion(obs)
    f = obs.get("action_frame")
    if bank != 2 or not number(f):
        return
    group = family(obs)
    if group == FAMILIES[0] and m in (96, 99) and f >= 130:
        return "空中翼刃 2/96、99 ≥130f"
    if group == FAMILIES[1] and m in (153, 154):
        return "滑翔末叶 2/153、154"
    if group == FAMILIES[2] and m in (86, 87) and f >= 210:
        return "双翼横扫 2/86、87 ≥210f"


@dataclass
class Review:
    recorded: int = 0
    used: int = 0
    gaps: int = 0
    seen_body: Counter = field(default_factory=Counter)
    body_unknown: Counter = field(default_factory=Counter)
    counts: Counter = field(default_factory=Counter)
    events: list = field(default_factory=list)
    recovery: Counter = field(default_factory=Counter)
    hits: Counter = field(default_factory=Counter)
    arrivals: Counter = field(default_factory=Counter)
    crossings: list = field(default_factory=list)
    sparse: list = field(default_factory=list)


def analyze(rows, tracks):
    out = Review()
    history, shells, contacts = deque(), [], deque()
    last_hit = None
    last_crossing = None
    prior = None
    for row in rows:
        out.recorded += 1
        o, t = row.get("obs") or {}, row.get("elapsed")
        pilot = (row.get("foreground") is True and row.get("phase") in ("hunt","travel") and number(t)
                    and rey_mission(o,row.get("quest")) and o.get("target_id") == 23
                    and o.get("target_legendary") == 2 and o.get("target_found") is True
                    and number(o.get("target_unique_index")) and o["target_unique_index"] >= 0)
        eligible = pilot and row.get("phase") == "hunt"
        # Sparse travel samples must not turn a mounted collision at the
        # start of a hunt segment into a seemingly clean pass.
        if pilot and prior is not None:
            a,prev,dense=prior
            if (family(o) and (not (dense and eligible) or t-a>MAX_GAP) and 0<t-a<=1.55
                    and prev["target_unique_index"]==o["target_unique_index"]
                    and number(prev.get("health")) and number(o.get("health"))
                    and prev.get("max_health")==o.get("max_health") and prev["health"]-o["health"]>=8):
                out.sparse.append((t,t-a,action(o),prev["health"]-o["health"],prev.get("mounted")))
        prior=(t,o,eligible) if pilot else None
        if not eligible:
            history.clear(); shells.clear(); contacts.clear()
            last_crossing = None
            continue
        out.used += 1
        old_t, old = history[-1] if history else (t, None)
        if old is not None and (not 0 < t-old_t <= MAX_GAP or old["target_unique_index"] != o["target_unique_index"]):
            history.clear(); shells.clear(); contacts.clear()
            old = None
            last_crossing = None
            out.gaps += 1
        while history and t-history[0][0] > .72:
            history.popleft()
        while contacts and t-contacts[0][0] > BODY_AGE:
            contacts.popleft()
        shells = [s for s in shells if s[1]+.10 >= (old_t if old is not None else t)]
        group, key, frame = family(o), motion(o), o.get("action_frame")
        if group==FAMILIES[0] and key in ((2,96),(2,99)) and number(frame) and old is not None and motion(old)!=key:
            out.arrivals["observed_leaf"]+=1
            if any(t-pt<=.70 and action(v)=="cBladeSwingFly" and motion(v) in ((50,242),(50,243)) for pt,v in history):
                out.arrivals["with_windup"]+=1
            if frame<=8:
                out.arrivals["within_first_body_window"]+=1
        body, requests = tracks.get(key, ((), ()))
        same = (old is not None and key == motion(old) and action(old) == action(o)
                and number(frame) and number(old.get("action_frame")) and old["action_frame"] <= frame)
        if group:
            if not number(o.get("body_attack_shapes")):
                out.body_unknown[group] += 1
            elif o["body_attack_shapes"] > 0 and o.get("body_attack_set") in body:
                out.seen_body[group] += 1
                d = o.get("body_attack_distance")
                if number(d) and d <= CONTACT:
                    contacts.append((t, group, key, o["body_attack_set"], d))
                    # Detect a relative horizontal pass, including the
                    # hunter's own movement. A close wing is not necessarily a
                    # center-line crossing, and a crossing need not deal damage.
                    if group==FAMILIES[1] and (last_crossing is None or t-last_crossing>.75):
                        p1,e1=xy(o,"player_position"),xy(o,"target_position")
                        for pt,v in history:
                            if not (.10<=t-pt<=.45 and family(v)==group and p1 and e1):
                                continue
                            p0,e0=xy(v,"player_position"),xy(v,"target_position")
                            if not p0 or not e0 or math.dist(e0,e1)<3:
                                continue
                            ax,az=e0[0]-p0[0],e0[1]-p0[1]
                            vx,vz=e1[0]-p1[0]-ax,e1[1]-p1[1]-az
                            vv=vx*vx+vz*vz
                            if vv<9:
                                continue
                            u=-(ax*vx+az*vz)/vv
                            clearance=math.hypot(ax+u*vx,az+u*vz)
                            if .1<=u<=.9 and clearance<=5:
                                out.crossings.append((t, key, frame, d, clearance))
                                last_crossing=t
                                break
            if same and frame > old["action_frame"]:
                for f, delay, end in requests:
                    if old["action_frame"] < f <= frame:
                        creation = old_t+(t-old_t)*(f-old["action_frame"])/(frame-old["action_frame"])
                        shells.append((creation+delay, creation+end, group, key, f))
        if old is not None and number(old.get("health")) and number(o.get("health")) and old["health"]-o["health"] >= 8:
            matches = [s for s in shells if s[0]-.10 <= t and s[1]+.10 >= old_t]
            # Prefer overlap with the sampled HP-change interval itself over
            # one that matches only via the tolerance. Several builds/filters
            # can fit; this is a representative parent, not a damage source ID.
            def score(s):
                overlap = min(t,s[1])-max(old_t,s[0])
                return overlap, -abs((s[0]+s[1]-t-old_t)/2)
            spark = max(matches,key=score,default=None)
            near = min(contacts, key=lambda c:c[4], default=None)
            prior_group = next((family(v) for time,v in reversed(history) if t-time<=.45 and family(v)), None)
            source = (near[1] if near else spark[2] if spark else group or prior_group)
            if source:
                classification = CASES[2] if near and spark else CASES[0] if near else CASES[1] if spark else CASES[3]
                out.counts[(source, classification)] += 1
                out.events.append((t, source, classification, old["health"]-o["health"], key, frame, o.get("distance"),
                                   near, spark, len(matches), windup_geometry(history,t,o) if source==FAMILIES[0] else None))
        phase=opportunity(o)
        if same and phase is not None and opportunity(old)==phase:
            dt=t-old_t
            out.recovery[(phase,"seen")]+=dt
            if (old.get("mounted") is False and number(old.get("aim_distance")) and old["aim_distance"]<=8
                    and number(old.get("aim_height")) and -1<=old["aim_height"]<=3.7
                    and number(old.get("health_ratio")) and old["health_ratio"]>=.55):
                out.recovery[(phase,"near")]+=dt
        hit = o.get("last_hit_time")
        if number(hit) and hit!=last_hit and number(o.get("last_hit_age")) and 0<=o["last_hit_age"]<=.20:
            if phase and same and o["last_hit_age"] <= t-old_t and opportunity(old)==phase:
                out.hits[phase]+=1
            last_hit=hit
        history.append((t,o))
    return out


def fmt(x):
    return f"{x:.1f}" if number(x) else "—"


def markdown(reviews):
    lines=["# 历战王煌雷龙翼刃与滑翔复盘","",
           "仅计历战王煌雷龙单怪活动的前台交战样本。掉血事件按相邻采样间隔 ≤0.45 秒且体力下降 ≥8 统计。"
           "身体近接需该动作原生请求号匹配，且掉血当时或前 0.22 秒内，已启用的判定表面距猎人 ≤2.5 米。",
           "", "延迟雷候选依据同一动作叶中实际跨过的创建键。普通/强化 SparkReady 没有伤害盒，"
           "其寿命结束才会产生有碰撞的子弹。用本机轨道、寿命和采样时间估计子弹窗口，两端留 0.10 秒误差。"
           "轨道有条件过滤，日志没有来袭雷弹的实际命中归属。零掉血不记作成功规避。",
           "","空中翼刃前摇 50/242、243 与本体叶 2/96、99 分开计。后两者的身体请求 5 在 f0–8，"
           "准备雷的创建键在 f16–18 和 f40。适合先检查俯冲之前的走位，再检查雷落点与晚段追击。"
           "滑翔叶 2/26–29 连续铺雷；2/151、152 的身体请求覆盖 f0–48。"]
    for name,r in reviews:
        lines += ["",f"## {name}","",f"记录 {r.recorded} 条，符合范围 {r.used} 条，连续段内因间隔或目标变化断开 {r.gaps} 次。",
                  "","| 动作 | 身体近接掉血 | 延迟雷候选 | 两种迹象重合 | 来源未定 | 启用身体盒样本 | 身体盒未知样本 |",
                  "|---|---:|---:|---:|---:|---:|---:|"]
        for f in FAMILIES:
            lines.append("| "+" | ".join(map(str,(f,*(r.counts[(f,c)]for c in CASES),r.seen_body[f],r.body_unknown[f])))+" |")
        if not r.events:
            lines+=["","未取得满足条件的相关掉血事件。"]
        else:
            lines+=["","| 秒 | 动作类别 / 掉血时银行与动作 | 掉血时帧 | 掉血 | 怪根距 m | 证据 |",
                    "|---:|---|---:|---:|---:|---|"]
            for t,f,k,de,mo,fr,dist,c,s,n,_ in r.events:
                notes=k
                if c: notes+=f"，身体 {c[2][0]}/{c[2][1]} 请求 {c[3]}，净距 {fmt(c[4])} m"
                if s: notes+=f"，{n} 个候选时间窗，例 {s[3][0]}/{s[3][1]} f{s[4]:g} → {s[0]:.2f}–{s[1]:.2f}s"
                lines.append(f"| {t:.2f} | {f} {mo[0]}/{mo[1]} | {fmt(fr)} | {fmt(de)} | {fmt(dist)} | {notes} |")
        if r.sparse:
            lines+=["","**另有以下跨段或稀疏掉血记录**。相邻读数不足以给伤害归因，单列且不计入上表。",""]
            for t,dt,m,loss,ride in r.sparse:
                posture="骑乘" if ride else "步行" if ride is False else "姿态不明"
                lines.append(f"- {t:.2f} 秒，间隔 {dt:.2f} 秒，上一笔为{posture}，体力下降 {loss:.1f}，同期动作 `{m}`。")
        geo=[e[-1] for e in r.events if e[1]==FAMILIES[0] and e[2] in (CASES[0],CASES[2]) and e[-1]]
        if geo:
            lines+=["",f"空中翼刃近接掉血有 {len(geo)} 次能对照之前 0.25–0.70 秒的 50/242、243 前摇。"
                    f"该采样点的前摇帧范围 {min(g[1] for g in geo):.1f}–{max(g[1] for g in geo):.1f}，"
                    f"猎人相对怪物水平位移轴的横移中位数 {median(g[3] for g in geo):.2f} m。"]
        lines+=["",f"在连续段内观测到进入 2/96 或 99 共 {r.arrivals['observed_leaf']} 次，"
                f"其中 {r.arrivals['with_windup']} 次在前 0.70 秒采到 50/242、243，"
                f"{r.arrivals['within_first_body_window']} 次首笔仍处于 f0–8。"
                "统计描述日志覆盖，不代表每次都发生命中。"]
        if r.crossings:
            example="、".join(f"{t:.2f}s（{m[0]}/{m[1]}，f{frame:.1f}）" for t,m,frame,_,_ in r.crossings[:4])
            lines+=["",f"滑翔穿过猎人邻域的几何候选共 {len(r.crossings)} 段，例如 {example}。"
                    "判据为怪物在 ≤0.45 秒内水平移动至少 3 米、相对轨迹最近点位于线段内部且 ≤5 米，"
                    "并且有已启用的相应身体盒距猎人 ≤2.5 米。以 0.75 秒去重，单独判断是否掉血。"]
        lines+=["","| 收招观测区间 | 连续采样秒 | 可追击几何秒 | 同区间确认本猎人命中事件 |",
                "|---|---:|---:|---:|"]
        for phase in ("空中翼刃 2/96、99 ≥130f","滑翔末叶 2/153、154","双翼横扫 2/86、87 ≥210f"):
            lines.append(f"| {phase} | {r.recovery[(phase,'seen')]:.2f} | {r.recovery[(phase,'near')]:.2f} | {r.hits[phase]} |")
    lines+=["","可追击几何要求猎人已下鸟、体力比例 ≥55%、所选点 ≤8 米且相对高度在 −1 至 3.7 米内。"
            "回避、硬直、未消散的雷和动作切换仍可能阻止出刀。滑翔末叶自身无产雷键，但前叶产生的雷可跨叶存续。"]
    return "\n".join(lines)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("logs",nargs="+",type=Path)
    args=p.parse_args()
    tracks=read_tracks()
    print(markdown([(f.name, analyze(samples(f),tracks)) for f in args.logs]))


if __name__=="__main__":
    main()
