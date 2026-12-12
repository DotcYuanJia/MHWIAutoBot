"""Local 600100 wing-offset review. No game, input device or video needed.

Run with Python, numpy and lupa.lua54. Positional probes freeze the recorded
enemy and sample an upright hunter at the projected end of a short step.
They measure an opportunity, never a successful parry.
"""
from collections import Counter
from pathlib import Path
from statistics import median
import argparse
import math

if __package__:
    from .duel_windows import same_hunt, stream, name
    from .replay_rey import replay
else:
    from duel_windows import same_hunt, stream, name
    from replay_rey import replay

ROOT = Path(__file__).resolve().parents[1]
SWEEP = {"cSlashLeftDouble": 179, "cSlashRightDouble": 180}
RETURN = {"cToSlashLeftDoubleSecond": 180, "cToSlashRightDoubleSecond": 179}
DASH = {"cBladeGlideFromGroundToGround": "cToBladeGlideFromGroundToGroundAttack",
        "cBladeGlideFromGround": "cToBladeGlideFromGroundAttack"}
GLIDE = {"cBladeGlideFromGlide", "cBladeGlideFromGlideToGround"}
FAMILIES = {"sweep": "双扫起手", "return": "双扫回身", "jump": "起跳折返扫地",
            "glide": "空中横向扫地", "dash": "空中落地滑翔"}
LABELS = {"draw": "提早拔刀", "step": "调整站位", "face": "对齐", "wait": "等接触", "offset": "上捞"}


def source(m, clip):
    if clip is None:
        return
    if SWEEP.get(m) == clip:
        return "sweep"
    if RETURN.get(m) == clip:
        return "return"
    if m in DASH and clip in (212,213):
        return "jump"
    if m in GLIDE and clip in (217,218):
        return "glide"
    if m == "cBladeGlideToGround" and clip in (157,158):
        return "dash"


def start(r):
    o = r["obs"]
    m, i = name(o.get("action_name")), o.get("motion_id")
    mode = source(m,i)
    if not mode or o.get("motion_bank_id") != 50 or not 0 <= o.get("action_frame", -1) <= 16:
        return None
    sign = 1 if i in (179,212,217,157) else -1
    request = 2 if mode in ("sweep","return") else (0 if sign == 1 else 7)
    return dict(mode=mode, sign=sign, request=request, source=m, clip=i,
                follow=DASH.get(m), rows=[], line=r["line"], last=r["observed_at"])


def episode_rows(rows):
    episode, who = None, None
    for r in rows:
        o = r.get("obs") or {}
        t = r.get("observed_at")
        good = (same_hunt(r) and o.get("mounted") is False and o.get("weapon_type")==0
                and o.get("target_profile")=="rey_dau" and o.get("target_object_address")
                and t is not None)
        identity = (r.get("session"),r.get("boot"),o.get("target_unique_index"),o.get("target_object_address"))
        m = name(o.get("action_name"))
        new = start(r) if good else None
        if episode:
            broken = (not good or identity!=who or not 0<t-episode["last"]<=.4
                      or m not in (episode["source"],episode["follow"])
                      or new and (m != episode["source"] or new["clip"]!=episode["clip"]
                          or t-episode["rows"][0]["observed_at"]>.8))
            if broken:
                yield episode
                episode = None
        if episode is None and new:
            episode,who = new,identity
        if episode:
            episode["rows"].append(r)
            episode["last"]=t
    if episode:
        yield episode


def collision_cloud(episode):
    request = episode["request"]
    stages = {0:(24,26,28,151,166),2:(86,87),7:(25,27,29,152,167)}
    cloud, stamps = [], set()
    for r in episode["rows"]:
        o = r["obs"]
        v = o.get("hit_volumes") or {}
        stamp = v.get("at")
        if (o.get("motion_bank_id")!=2 or o.get("motion_id") not in stages[request]
                or o.get("body_attack_set")!=request or o.get("body_attack_read_error") or v.get("preview")
                or not stamp or not 0 <= r["observed_at"]-stamp < .08 or stamp in stamps):
            continue
        stamps.add(stamp)
        for s in v.get("shapes") or ():
            if (len(s)>=12 and s[7]==request and s[10]==1 and s[11] in (3,4)
                    and s[6]>0 and all(math.isfinite(x) for x in s[:7])):
                cloud.append([stamp,*s[:7]])
    if len({c[0] for c in cloud})<3:
        return []
    return cloud


def first_entry(cloud, points):
    """Gap to four centres over an upright stance, against live 3D capsules."""
    import numpy as np
    g = np.asarray(cloud, dtype=float)
    pts = np.asarray(points, dtype=float)
    a = g[None,:,1:4]-pts[:,None,:]
    v = g[None,:,4:7]-g[None,:,1:4]
    sq = np.maximum(1e-8, np.sum(v*v,axis=-1))
    gap = np.full(a.shape[:2],np.inf)
    for y in (.30,.70,1.10,1.50):
        p = a-(0.,y,0.)
        alpha = (-np.sum(p*v,axis=-1)/sq).clip(0,1)
        distance = np.linalg.norm(p+alpha[:,:,None]*v,axis=-1)
        gap = np.minimum(gap, distance-g[None,:,7]-.36)
    return [float(g[k[0],0]) if len(k) else None for k in (np.flatnonzero(x<=.28) for x in gap)]


def clock():
    from lupa.lua54 import LuaRuntime
    lua = LuaRuntime()
    lua.globals().base = ROOT.as_posix()
    lua.execute('package.path=base.."/?.lua;"..package.path')
    fn = lua.eval('require("orange.wing_intercept").read')
    def evaluate(o,m):
        if not o.get("rey_tempo"):
            o = dict(o, rey_tempo={"rate":70.1 if (o.get("enemy_state") or {}).get("angry") else 63})
        return fn(lua.table_from(o,recursive=True),m)
    return evaluate


def probe(episode, evaluate):
    mode = episode["mode"]
    threshold = {"sweep":16,"return":16,"jump":25,"glide":0,"dash":15}[mode]
    row = next((r for r in episode["rows"] if r["obs"].get("motion_id")==episode["clip"]
                and threshold <= r["obs"].get("action_frame",-1) < threshold+11),None)
    if not row:
        return
    o = row["obs"]
    q = evaluate(o,episode["source"])
    if not q or q.mode!=mode or q.set!=episode["request"] or q.side!=episode["sign"]:
        return
    if q.range> (16 if q.set==2 else 31):
        return
    cloud = collision_cloud(episode)
    if not cloud:
        return
    p,t = o["player_position"],o["target_position"]
    dx,dz = (t["x"]-p["x"])/q.range,(t["z"]-p["z"])/q.range
    forward = [p["x"]+dx*1.6,p["y"],p["z"]+dz*1.6]
    side = q.side
    def landing(lateral):
        return [forward[0]-side*dz*lateral,forward[1],forward[2]+side*dx*lateral]
    at,outside,inside = first_entry(cloud,[forward,landing(1.),landing(-1.)])
    result = dict(mode=mode, line=row["line"], range=q.range, lead=q.left, advance=at is not None,
                  wing=outside is not None, other=inside is not None)
    if at:
        actual = at-row["observed_at"]
        result["error"] = round(1000*abs(q.left-actual))
        if q.set==2:
            prior = (38-o["action_frame"]+(78 if mode=="return" else 86))/max(58., min(q.rate,75.))
            result["fixed"] = round(1000*abs(prior-actual))
    return result


def observed(path, evaluate):
    for ep in episode_rows(stream(path)):
        row = probe(ep,evaluate)
        if row:
            row["trace"]=path.stem[-6:]
            yield row

def decisions(path):
    """Rescore inputs in order on the original sensor stream. No new observations."""
    import sys
    if str(ROOT) not in sys.path:
        sys.path.insert(0,str(ROOT))
    from gamepad_input import plan, residual, NEUTRAL, B
    groups,active = [],None
    preparation=Counter()
    last_prepare=None
    buttons=()
    button_at=None
    def feed(r,a,why,o):
        nonlocal active,last_prepare,buttons,button_at
        m = name(o.action_name)
        mode = source(m,o.motion_id)
        t = r["observed_at"]
        if button_at is not None and not 0<t-button_at<.65:
            buttons,button_at=(),None
        if a and r.get("input_backend")=="gamepad":
            previous = residual(buttons,t-button_at) if button_at is not None else ()
            held = previous[0].report if previous else NEUTRAL
            action = dict(a.items())
            planned=plan(action,obs=r["obs"],held=held,phase=r.get("phase",""),pending=previous)
            wing = a.wing_offset or a.wing_draw or a.wing_step
            if wing and not planned:
                raise ValueError(f"No controller mapping at {t}")
            if a.wing_offset:
                pulses=[x for x in planned if int(x.report.buttons)==int(B.Y|B.B)]
                if not pulses or pulses[0].report.lt!=255 or pulses[0].report.rt:
                    raise ValueError(f"Wrong buttons for rising slash at {t}")
            if a.wing_draw and (not planned[0].report.rt or planned[0].report.lt):
                raise ValueError(f"Unexpected slinger input at {t}")
            if planned is not None or a.action!="blade_aim":
                buttons,button_at=planned or (),t
        if o.wing_prep:
            prep = o.wing_prep.mode
            if prep in ("draw","return_face"):
                preparation[prep]+=1
            if prep in ("face","close") and (last_prepare is None or t-last_prepare>.6):
                preparation["align"]+=1
            if prep in ("face","close"):
                last_prepare=t
        if active and (t-active["last"]>.48 or t<=active["last"] or
                       active["owner"]!=(o.target_unique_index,o.target_object_address)
                       or m not in (active["source"],active["follow"]) or
                       (mode and o.motion_bank_id==50 and t-active["begin"]>.85 and (o.action_frame or 99)<12)):
            active = None
        if active is None and mode and o.motion_bank_id==50 and (o.action_frame or 99)<=16:
            active=dict(mode=mode,source=m,follow=DASH.get(m),owner=(o.target_unique_index,o.target_object_address),
                        begin=t,last=t,events=Counter(),stage=r["elapsed"],trace=path.stem[-6:])
            groups.append(active)
        if not active:
            if a and a.wing_offset:
                raise ValueError(f"Wing selection without recorded approach at {t}")
            return
        active["last"]=t
        c=active["events"]
        old = r.get("intent") or {}
        if old.get("action")=="offset" and r.get("dispatch")=="sent":
            c["old"]+=1
        if o.wing_plan and o.wing_plan.choice in LABELS:
            c[o.wing_plan.choice]+=1
        if o.wing_trail:
            c["dry"]+=1
        if o.guard_renew:
            c["refresh"]+=1
        if a and a.wing_offset:
            if a.action!="offset" or o.wing_plan is None:
                raise ValueError("Unexpected offset emission")
            if "cast" in active:
                raise ValueError(f"Duplicate offset for {active['trace']} at {active['stage']}")
            active["cast"]=dict(t=t,elapsed=r["elapsed"],mode=o.wing_plan.mode,lead=o.wing_plan.left,
                request=o.wing_plan.set,range=o.wing_plan.range,hold=a.duration,
                base=name(o.hunter_action_name),side=o.wing_plan.side)
        if "cast" in active:
            hit=active["cast"]
            if o.offset_timing and o.offset_timing.reason=="sweep_closing":
                hit["hold"]=t-hit["t"]
            for event in (r["obs"].get("body_contacts") or ()):
                if (event.get("resource")==1 and event.get("request")==hit["request"] and
                        hit["t"] < event.get("at",0) <= hit["t"]+2.8):
                    hit.setdefault("contact",event["at"]-hit["t"])
    count,_=replay(path,[],observe=feed)
    return groups,count,dict(preparation)


def fraction(n,d):
    return f"{n}/{d}" if d else "—"


def metric(items,key):
    data=[x[key] for x in items if key in x]
    return str(round(median(data))) if data else "—"


def findings(probes):
    out=["# 煌雷龙双扫和贴地滑翔的上捞位置", "",
         "固定旧日志中怪物的运动，取第一个落入指定前摇区间的样本。把猎人的起手位置向怪物平移 1.6 米，"
         "近似上捞的前进量，随后分别比较原线和左右各平移 1 米的站位。"
         "一段动作只计一次，至少需要三个不同时间戳的真实身体碰撞体。", "",
         "取样使用怪物动作帧。双扫取 16 至 26 帧，起跳折返取 25 至 35 帧，直接滑翔取前 11 帧，"
         "落地滑翔取 15 至 25 帧。探针用距站立点 0.30、0.70、1.10、1.50 米的四个球心，半径 0.36 米，"
         "看它与实测胶囊的间距是否曾小于等于 0.28 米。两侧按翼向镜像。"
         "这里的接近只表示有机会迎击，无法证明命中、免伤或相杀。", "",
         "| 动作 | 样本 | 原线接近 | 正向侧移 | 反向侧移 | 旧固定时点误差中位 ms | 新时点误差中位 ms |",
         "|---|---:|---:|---:|---:|---:|---:|"]
    for mode,label in FAMILIES.items():
        ss=[e for e in probes if e["mode"]==mode]
        if not ss:continue
        n=len(ss)
        fields=[label,str(n),*(fraction(sum(s[key] for s in ss),n) for key in ("advance","wing","other")),
                metric(ss,"fixed"),metric(ss,"error")]
        out.append("| "+" | ".join(fields)+" |")
    out+=["","时点误差按原线确有接近的样本计算绝对误差。基准沿用双扫原先的 38 帧前摇、首段 86 帧、"
          "次段 78 帧估值。新时点由当前 Lua 策略按实际动作树、距离和速率计算。"
          "样本参与过策略调校，不是独立验证集。空中招式没有同口径旧时点。"]
    return out


def action_report(examined):
    out=["", "## 同场景重新决策", "",
         "逐条输入原有观测，不让新指令改变后续观测。每个动作段里多次小步或调头只算一次。"
         "每段最多发一次上捞，重复请求会使复盘失败。原始指令按日志已派发记录计，候选数按新策略输出计。", "",
         "| 会话 | 决策样本 | 原有上捞 | 提早拔刀 | 调位或转身 | 双扫第一翼 | 回扫 | 起跳折返 | 空中扫地 | 落地滑翔 |",
         "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    casts=[]
    prep=Counter()
    for trace,groups,n,inventory in examined:
        prep.update(inventory)
        c=Counter()
        for g in groups:
            counts=g["events"]
            c["old"]+=counts["old"]
            c["draw"]+=int(bool(counts["draw"]))
            c["step"]+=int(bool(counts["step"] or counts["face"]))
            if g.get("cast"):
                c[g["mode"]]+=1
                casts.append((trace,g["cast"]))
        out.append("| "+" | ".join(map(str,[trace,n,c["old"],c["draw"],c["step"],*(c[k] for k in FAMILIES)]))+" |")
    out+=["",f"表中提早拔刀仅计进入具体扫翼前摇后的指令。另在直线起飞阶段准备拔刀 {prep['draw']} 次、"
          f"调整朝向或接近 {prep['align']} 段。格挡或相杀后专门面向回扫 {prep['return_face']} 次。","",
          "### 候选输入与原始接触", "",
          "| 会话 | 日志秒 | 动作 | 翼 | 起手 | 水平距离 m | 按住秒 | 预估接触秒 | 旧轨迹接触秒 | 松开到旧接触秒 |",
          "|---|---:|---|---|---|---:|---:|---:|---:|---:|"]
    for trace,x in casts:
        dt=x.get("contact")
        out.append("| "+" | ".join([trace,f"{x['elapsed']:.3f}",FAMILIES[x['mode']],"左" if x["side"]==1 else "右",
            x["base"],f"{x['range']:.2f}",f"{x['hold']:.3f}",f"{x['lead']:.3f}",
            f"{dt:.3f}" if dt else "—",f"{dt-x['hold']:.3f}" if dt else "—"])+" |")
    out+=["", "后两列匹配原始身体碰撞回调及同一物理请求。旧轨迹可能已翻滚离开或改招，缺失不能当作未命中。"
          "旧回调时间减去新按键时长只能用来发现明显早放或晚放，不能换算为实机成功率。"]
    return out


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path,help="Chronological 600100 JSONL traces")
    parser.add_argument("--replay",nargs="*",type=Path,help="Optional controller traces")
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    evaluate=clock()
    summary=findings([v for p in args.logs for v in observed(p,evaluate)])
    summary+=["","几何样本的会话后缀为 "+"、".join(p.stem[-6:] for p in args.logs)+"。"]
    if args.replay:
        summary+=action_report([(p.stem[-6:],*decisions(p)) for p in args.replay])
    text="\n".join(summary)+"\n"
    if args.out:args.out.write_text(text,encoding="utf8")
    else: print(text,end="")


if __name__=="__main__":
    main()
