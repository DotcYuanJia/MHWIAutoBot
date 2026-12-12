"""Compare actual Wilds physics volumes, forecasts, incoming callbacks and HP offline."""
import argparse
from collections import Counter, defaultdict, deque
from dataclasses import dataclass
from pathlib import Path
import math
if __package__:
    from .roll_review import samples, valid, continuous, short
else:
    from roll_review import samples, valid, continuous, short


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def point_segment(p, a, b):
    u = sub(b, a)
    t = max(0, min(1, dot(sub(p, a), u) / max(1e-15, dot(u, u))))
    return math.dist(p, [x + t*y for x, y in zip(a, u)])


def gap(a, b):
    """Independent minimum over four boundary segments and one interior solution."""
    p, q, r, s = a[:3], a[3:6], b[:3], b[3:6]
    u, v, w = sub(q, p), sub(s, r), sub(p, r)
    uu, vv, uv, uw, vw = dot(u, u), dot(v, v), dot(u, v), dot(u, w), dot(v, w)
    det = uu*vv-uv*uv
    d = min(point_segment(p, r, s), point_segment(q, r, s),
            point_segment(r, p, q), point_segment(s, p, q))
    if det > uu*vv*1e-12:
        t, l = (uv*vw-vv*uw)/det, (uu*vw-uv*uw)/det
        if 0 <= t <= 1 and 0 <= l <= 1:
            d = min(d, math.hypot(*(x+y*t-z*l for x, y, z in zip(w, u, v))))
    return d-a[6]-b[6]


def verified_gap(v):
    """Skip disabled hunter parts and unsupported bounds."""
    if v.get("hunter_source") != "live" or v.get("preview"):
        return None
    shapes = v["shapes"]
    if any(a[11] not in (1, 2, 3, 4) for a in shapes):
        return None
    return min((gap(h, s) for h in v["hunter"] if h[7] for s in shapes), default=None)


def kind(event):
    if event.get("request") is not None:
        return "身体"
    a = event.get("attack")
    if not a or a[7] not in (1, 2):
        return "待定"
    for r, label in ((2, "小雷球"), (3, "大雷球"), (6.5, "近炮爆点"), (25, "吼叫球")):
        if abs(a[6]-r) < .03:
            return label
    return "其他球"


def key(row):
    o = row.get("obs", {})
    return row.get("boot"), row.get("session"), o.get("target_unique_index")


def matching(q, event, preview=False):
    if not q or q.get("danger_set") != event.get("request") or q.get("eta") is None:
        return False
    if preview:
        return q.get("source") == "joints"
    return (q.get("source") == "active" and q.get("danger_activation") == event.get("activation"))


def closest_field(obs, event, warning):
    a = event.get("attack")
    if not a or obs.get("ground_uid") != obs.get("target_unique_index"):
        return None
    candidates = []
    for e in obs.get("ground_events") or ():
        if (e["id"] in (14, 16, 29)) != warning or abs(e["radius"]-a[6]) > .05:
            continue
        error = math.dist(a[:3], [e["x"], e["y"], e["z"]])
        if error <= .65 and -.12 <= event["at"]-e["at"] <= .40:
            candidates.append(error)
    return min(candidates, default=None)


@dataclass
class Receipt:
    event: dict
    row: dict
    pre: list
    post: list

    @property
    def elapsed(self):
        return self.row["elapsed"] + self.event["at"] - self.row["observed_at"]

    @property
    def response(self):
        for r in self.post:
            o = r["obs"]
            h = short(o.get("hunter_action_name"))
            if h in ("cGuardReaction_Tech","cGuardReaction_TechMiddle") and o.get("just_guard_action"):
                return "精防动作"
            if h.startswith("cGuardReaction"):
                return "格挡动作"
            if h == "cTackle":
                return "肩撞"
            if o.get("damage_action") or o.get("prone") or h.startswith(("cDie","cDamageSmash","cDamageEar")):
                return "受击动作"
        return "待定"

    @property
    def loss(self):
        if not self.pre or self.event["at"] - self.pre[-1]["observed_at"] > .21:
            return None
        hp = self.pre[-1]["obs"].get("health")
        values = [r["obs"]["health"] for r in self.post if r["obs"].get("health") is not None]
        if hp is not None and values:
            return max(0, hp-min(values))

    def forecasts(self, preview=False):
        return [r for r in self.pre if self.event["at"]-r["observed_at"] <= .4
                and matching(r["obs"].get("hit_forecast"), self.event, preview)]

    def warning(self):
        if kind(self.event) not in ("大雷球", "小雷球"):
            return []
        return [r for r in self.pre if closest_field(r["obs"], self.event, True) is not None]

    def lead(self, rows):
        if rows:
            return (self.event["at"]-rows[0]["observed_at"])*1000

    def intersection(self):
        h, s = self.event.get("hunter"), self.event.get("attack")
        if h and s and h[7] in (1, 2, 3, 4) and s[7] in (1, 2, 3, 4):
            return gap(h, s)


def receipts(rows):
    """Only infer chronology within one contiguous foreground segment."""
    history = deque()
    pending = []
    seen = set()
    for r in rows:
        now = r.get("observed_at")
        good = now is not None and valid(r) and r["phase"] == "hunt"
        terminal = now is not None and history and continuous(history[-1], r) and r["obs"].get("health") == 0
        if history and (not (good or terminal) or not continuous(history[-1], r)
                        or not 0 < now-history[-1]["observed_at"] <= .45):
            history.clear()
            yield from pending
            pending.clear()
        if not good and not terminal:
            continue
        while history and now-history[0]["observed_at"] > 1.85:
            history.popleft()
        history.append(r)
        for e in r["obs"].get("body_contacts") or ():
            k = (key(r), e["at"], e.get("sequence"), e.get("id"))
            if k in seen or not -.02 <= now-e["at"] <= .55:
                continue
            seen.add(k)
            pre = [p for p in history if e["at"]-1.23 <= p["observed_at"] < e["at"]-.001]
            post = [p for p in history if e["at"]-.001 <= p["observed_at"] <= e["at"]+.18]
            pending.append(Receipt(e, r, pre, post))
        for entry in pending[:]:
            if now > entry.event["at"]+.18:
                yield entry
                pending.remove(entry)
            elif now >= entry.event["at"]-.001 and (not entry.post or entry.post[-1] is not r):
                entry.post.append(r)
    yield from pending


def percentile(seq, p):
    return sorted(seq)[min(len(seq)-1, int((len(seq)-1)*p+.5))] if seq else None


def value(x, precision=0):
    return "—" if x is None else format(x, f".{precision}f")


def row_name(row):
    o = row["obs"]
    return f"{short(o.get('action_name'))} {o.get('motion_bank_id')}/{o.get('motion_id')}"


def describe(path, offset=None):
    frames, modes, routes, errors = Counter(), Counter(), Counter(), Counter()
    costs = defaultdict(list)
    binds, contacts, ground = {}, [], []
    mismatches = []
    gaps = []
    for row in samples(path):
        o = row.get("obs") or {}
        if not valid(row) or row.get("phase") != "hunt":
            continue
        q, v, d = (o.get(k) or {} for k in ("hit_forecast", "hit_volumes", "body_attack_diag"))
        if d.get("state") == "enabled":
            frames["active"] += 1
        if o.get("ground_diag"):
            ground.append(o["ground_diag"])
        for obj, keys in ((o, ("body_attack_read_error", "ground_sensor_error")),
                          (d, ("error", "feedback_error", "hunter_error", "forecast_error", "preview_error"))):
            for label in keys:
                if obj.get(label):
                    errors[str(obj[label])] += 1
        if not q or not v:
            continue
        for k in ("physics_ms", "forecast_ms"):
            if d.get(k) is not None:
                costs[k].append(d[k])
        frames[q["source"]+"_frames"] += 1
        modes[q["state"]] += 1
        if o.get("hit_route"):
            routes[o["hit_route"]] += 1
        if q["source"] == "active":
            frames["multi"] += q["total"] > 1
            frames["live_hunter"] += v["hunter_source"] == "live"
            frames["gated"] += q["state"] == "disabled"
            frames["complete"] += bool(q.get("complete"))
            frames["continuous"] += (q.get("continuous") or 0)>0
            frames["changed"] += q.get("eta") is not None and q.get("danger_index")!=o.get("body_attack_index")
            b = d.get("binding")
            if b and b.get("matches"):
                binds[key(row), b["start"], b["id"]] = b
            exact = verified_gap(v)
            if exact is not None and q.get("gap") is not None:
                gaps.append(abs(q["gap"]-exact))
                if gaps[-1] > 1e-4:
                    mismatches.append(row["line"])
    contacts = list(receipts(samples(path)))
    physical = [c for c in contacts if kind(c.event)=="身体"]
    lightning = [c for c in contacts if kind(c.event) in ("小雷球", "大雷球")]
    reports = [c for c in physical if c.forecasts()]
    same = [c for c in reports if any(r["obs"]["hit_forecast"]["danger_index"]==c.event["index"] for r in c.forecasts())]
    early = [c for c in physical if c.forecasts(True)]
    warned = [c for c in lightning if c.warning()]
    lead = [c.lead(c.forecasts()) for c in reports]
    stats = lambda xs: f"{value(percentile(xs,.5),1)} / {value(percentile(xs,.95),1)} / {value(max(xs,default=None),1)}"
    n = len(contacts)
    text = [
        f"# {path.stem} 碰撞回读", "",
        "只统计本机猎人在前台的连续单人狩猎段。脚本请求、动画、物理接触和血量变化各自保留。", "",
        "## 物理读数", "",
        f"- 从 {frames['active']} 个有启用攻击体的导出样本中生成 {frames['active_frames']} 个预测，其中 {frames['multi']} 个有多个攻击体。",
        f"- 上下身均读到启用的世界胶囊 {frames['live_hunter']} 个样本，两者都关闭 {frames['gated']} 个。另有 {frames['joints_frames']} 个骨骼预判样本。",
        f"- 连续胶囊接上引擎前一帧 {frames['continuous']} 个样本。预测威胁索引与旧最近索引不同 {frames['changed']} 个样本。",
        f"- 独立复算 {len(gaps)} 个当帧最小表面间距，最大误差 {value(max(gaps,default=None),7)} 米，超过 0.1 毫米 {len(mismatches)} 个。",
        f"- 完整轨迹条件成立 {frames['complete']} 个样本。方向候选或处置分支为 {dict(routes)}。实际输入见原始记录。",
        f"- 候选骨骼匹配 {len(binds)} 次，端点最大误差 {value(max((b['max_error'] for b in binds.values()),default=None),5)} 米，半径倍率中位数 {value(percentile([b['radius_scale'] for b in binds.values()],.5),4)}。",
        f"- 脚本计时中位数 / P95 / 最大值，单位为毫秒。物理读取 {stats(costs['physics_ms'])}，路径预测 {stats(costs['forecast_ms'])}。计时器约 1 毫秒分辨率。",
        f"- 传感器报错样本 {sum(errors.values())} 个。", "",
        "## 按游戏回调核对", "",
        f"去重后共 {n} 次接触。{len(physical)} 次匹配到已观测的身体攻击体，{len(reports)} 次在回调前 400 毫秒内已有同激活的轨迹预警，{len(same)} 次命中了相同索引。{len(early)} 次有同请求的骨骼预警。首个身体预警提前量中位数为 {value(percentile(lead,.5))} 毫秒。", "",
        f"半径 2 或 3 米的球形接触共 {len(lightning)} 次，其中 {len(warned)} 次在接触前已取得同位置、同半径、同时窗的地面预告。{sum(c.response=='精防动作' for c in lightning)} 次看到精防动作。", "",
        "身体只按同一激活、同一请求及对象匹配。其余类型按回调形状和半径标记，不能单凭半径证明具体招式来源。回调表面间距按回调内的两只形状复算，负值表示重叠。预警取回调前已导出的决策时间，行号从 1 开始。", "",
        "掉血取接触前最近一帧与随后 180 毫秒最低血量之差。短时间多次接触可能共用血量变化。连续胶囊还可能在当前端点分开时产生扫过接触。成功绕开的路径不会有受击回调，不能用全部没有掉血的预警计算误报率。", "",
        "| 行 | 日志秒 | 录像秒 | 当时动作 | 接触 | 请求 / 索引 / 部位 | 间距 m | 预警 ms | 响应 | 净掉血 |",
        "|---:|---:|---:|---|---|---|---:|---:|---|---:|",
    ]
    for c in contacts:
        e, r = c.event, c.row
        stamp = c.elapsed+offset if offset is not None else None
        keytext = " / ".join(str(e.get(k,"—")) for k in ("request","index","part"))
        preds = c.forecasts()+c.forecasts(True) if e.get("request") is not None else c.warning()
        preds.sort(key=lambda x:x["observed_at"])
        text.append(f"| {r['line']} | {c.elapsed:.3f} | {value(stamp,2)} | {row_name(r)} | {kind(e)} | {keytext} | "
                    f"{value(c.intersection(),3)} | {value(c.lead(preds))} | {c.response} | {value(c.loss,1)} |")
    if ground:
        text += ["", "## 雷暴读取", "", "最后一个连续观测段的累计计数如下。连续段在距离过远或目标重置时结束。", "",
                 str(ground[-1].get("counts", {}))]
    return "\n".join(text)+"\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--offset", type=float)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    body = describe(args.log, args.offset)
    if not args.out:
        print(body)
    elif args.out.resolve()==args.log.resolve():
        parser.error("use a different output filename")
    else:
        args.out.write_text(body, encoding="utf-8")
