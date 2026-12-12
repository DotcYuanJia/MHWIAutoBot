"""Read actual GS controller, wing collision and hunter reaction evidence.

The companion wing_intercepts.py replays decisions. This report reads only
orders which were delivered in the live hunt. It does not create a pad.
"""
import argparse
from collections import Counter
from pathlib import Path

if __package__:
    from .duel_windows import stream, same_hunt, name
    from .guard_clock import dedup, receipts, tag, kind
    from .wing_intercepts import FAMILIES, source, RETURN, SWEEP, DASH, GLIDE
else:
    from duel_windows import stream, same_hunt, name
    from guard_clock import dedup, receipts, tag, kind
    from wing_intercepts import FAMILIES, source, RETURN, SWEEP, DASH, GLIDE


def who(r):
    o = r.get("obs") or {}
    return r.get("session"),r.get("boot"),o.get("target_unique_index"),o.get("target_object_address")


def hunter(r):
    return name(r["obs"].get("hunter_action_name"))


def enemy(r):
    return name(r["obs"].get("action_name"))


def action(r):
    if r.get("dispatch")=="sent":
        return (r.get("intent") or {}).get("action")


def wing(r):
    o = r["obs"]
    m = enemy(r)
    q = o.get("wing_plan") or {}
    mode = q.get("mode") or source(m,o.get("motion_id"))
    if mode in FAMILIES:
        return mode
    if m in RETURN:
        return "return"
    if m in SWEEP:
        return "sweep"
    if m in DASH or m in DASH.values():
        return "jump"
    if m in GLIDE:
        return "glide"
    if m=="cBladeGlideToGround":
        return "dash"


def usable(r):
    o = r.get("obs") or {}
    return (same_hunt(r) and r.get("phase")=="hunt" and r.get("input_backend")=="gamepad"
        and o.get("weapon_type")==0 and o.get("mounted") is False and o.get("target_profile")=="rey_dau"
        and o.get("target_object_address") and r.get("observed_at") is not None)


def health_drop(a,b):
    """A meal expiring can shrink the health bar while a roll is in progress."""
    before,after=a.get("health"),b.get("health")
    if before is None or after is None:
        return 0
    if (a.get("max_health") and b.get("max_health")
            and b["max_health"]<a["max_health"]):
        before=min(before,b["max_health"])
    return max(0,before-after)


def window(rows, i, until=5.8):
    first=rows[i]
    prior=None
    for j in range(i,len(rows)):
        r=rows[j]
        if not usable(r) or who(first)!=who(r) or r["observed_at"]-first["observed_at"]>until:
            break
        if prior and not 0<r["observed_at"]-prior["observed_at"]<=.43:
            break
        if j>i and action(r)=="offset":
            break
        yield r
        prior=r


def inspect(rows, i, contacts):
    start=rows[i]
    trace=list(window(rows,i))
    obs=start["obs"]
    time=start["observed_at"]
    cmd=start["intent"]
    plan=obs.get("wing_plan") or {}
    mode=wing(start)
    pad=start.get("gamepad") or {}
    oid=pad.get("order")
    pulses={k for k,v in enumerate(pad.get("sequence") or [])
            if set(v.get("buttons") or [])=={"Y","B"} and not v.get("rt")}
    echo=False
    phase=None
    fired=None
    slash=None
    proof=None
    stagger=None
    reaction=None
    follow=None
    hits={}
    h_start=obs.get("hit_count") or 0
    release=None
    stop=None
    guard_at=None
    for r in trace:
        o=r["obs"]
        t=r["observed_at"]
        h=hunter(r)
        m=enemy(r)
        dt=t-time
        if oid is not None and any(v.get("order")==oid and v.get("step") in pulses for v in r.get("xinput_receipts") or []):
            echo=True
        if dt>0 and dt<=1.2 and h in ("cParryCharge","cIdleToParryCharge") and fired is None:
            fired=dt
        if dt>0 and dt<=2.45 and h in ("cParrySlash","cParrySlashForward") and slash is None:
            slash=dt
        if dt>0 and action(r)=="release" and release is None:
            release=(dt,r.get("detail"))
        if dt>0 and action(r)=="guard" and guard_at is None:
            guard_at=dt
        if (fired is not None or slash is not None) and dt<=3.25:
            if h.startswith("cParrySlashHit") and reaction is None:
                reaction=h
            resp=o.get("offset_response") or {}
            if resp.get("proof") and resp.get("source")==enemy(start) and abs(resp.get("age",0)-dt)<.12:
                proof=resp["proof"]
            if o.get("parry_success") and not obs.get("parry_success") and o.get("parry_target_address")==obs.get("target_object_address"):
                proof="hunter_success_and_target"
            if m in ("cDamageParry","cDamageParryFly") and stagger is None:
                stagger=dt
                phase=m
        if proof and h=="cCloseSlash" and follow is None:
            follow=dt
        for hit in o.get("hit_parts") or ():
            label=name(hit.get("action"))
            if (hit.get("direct_hunter") is not True or hit.get("uid")!=obs["target_unique_index"]
                    or (hit.get("index") or 0)<=h_start or not time<=hit.get("at",-1)<=t+.02
                    or label not in ("cParrySlash","cParrySlashForward","cCloseSlash")):
                continue
            if label=="cCloseSlash" and follow is None:
                continue
            hits[(hit["index"],hit["at"])]=hit
        if (o.get("health") or 0)<=0:
            break
    stop=trace[-1]["observed_at"]
    known=plan.get("set")
    if known is None and mode in ("sweep","return"):
        known=2
    elif known is None and mode in ("jump","glide","dash"):
        clip=obs.get("motion_id")
        known=0 if clip in (212,214,217,157) else 7
    body=None
    field=[]
    events=[]
    for rec in contacts:
        e=rec.event
        dt=e["at"]-time
        if who(rec.row)!=who(start) or dt<0 or e["at"]>stop+.01:
            continue
        if e.get("resource")==1 and e.get("request")==known and dt<2.75 and body is None:
            body=dt
        if dt<=4.20 and kind(e) in ("大雷球","小雷球"):
            field.append((dt,tag(rec),kind(e)))
        if dt<=4.20:
            events.append((dt,tag(rec),kind(e),e.get("request")))
    main=[s for s in hits.values() if name(s.get("action"))!="cCloseSlash"]
    extra=[s for s in hits.values() if name(s.get("action"))=="cCloseSlash"]
    drops=[(b["observed_at"]-time,drop) for a,b in zip(trace,trace[1:])
           if b["observed_at"]-time<=4.2 and (drop:=health_drop(a["obs"],b["obs"]))>.99]
    return dict(mode=mode,line=start.get("line"),at=start["elapsed"],duration=cmd.get("duration"),
        side=plan.get("side"),lead=plan.get("left"),distance=plan.get("range"),before=hunter(start),
        pad=bool(pulses),echo=echo,started=fired,slash=slash,body=body,field=field,events=events,
        proof=proof,stagger=stagger,stagger_name=phase if stagger is not None else None,
        follow=follow,reaction=reaction,guard=guard_at,
        cut=sum(h["damage"] for h in main),cross=sum(h["damage"] for h in extra),
        joint=[h.get("joint_a") for h in main],drops=drops,release=release,
        span=stop-time,complete=stop-time>=4.10 or follow is not None and bool(extra))


def audit(rows):
    rows=list(rows)
    contacts=[g[0] for g in dedup(receipts(rows))]
    events=[]
    for i,r in enumerate(rows):
        if usable(r) and action(r)=="offset" and wing(r):
            events.append(inspect(rows,i,contacts))
    return events

def show(value,precision=2):
    return "—" if value is None else f"{value:.{precision}f}"


def breakdown(rows):
    """Use the same start criteria for all recorded runs; do not inject a new policy."""
    if __package__:
        from .wing_intercepts import episode_rows
    else:
        from wing_intercepts import episode_rows
    counts={key:Counter() for key in FAMILIES}
    for ep in episode_rows(rows):
        group=ep["rows"]
        first=group[0]
        if not usable(first):
            continue
        c=counts[ep["mode"]]
        c["n"]+=1
        c["sheathed"]+=int(first["obs"].get("drawn") is False)
        c["step"]+=int(any((r.get("intent") or {}).get("wing_step") and action(r) for r in group))
        c["guard"]+=int(any(action(r)=="guard" and not r["intent"].get("wing_draw") for r in group))
        c["roll"]+=int(any(action(r)=="dodge" for r in group))
        c["offset"]+=int(any(action(r)=="offset" for r in group))
        losses=[health_drop(a["obs"],b["obs"]) for a,b in zip(group,group[1:])]
        c["losses"]+=int(max(losses,default=0)>=30)
        c["hp"]+=sum(losses)
    return counts


def summary(x):
    return Counter(orders=1,pad=int(x["echo"]),blade=int(x["slash"] is not None),
                   hit=int(x["cut"]>0),reaction=int(bool(x["reaction"])),
                   stagger=int(bool(x["proof"] and x["stagger"] is not None)),
                   cross=int(x["cross"]>0),guard=int(any(t=="精防双证据" for _,t,_ in x["field"])))


def describe(paths):
    lines=["# 双扫与滑翔上捞实机核对","",
        "只看实际派发给虚拟手柄的指令。每次上捞按会话、启动标识、怪物实例和动作追踪。"
        "失去前台、换目标、采样间隔超过 430 毫秒或再次上捞就切断。"
        "相杀硬直需要目标匹配的成功回读和怪物进入 cDamageParry 或 cDamageParryFly，追击命中另查 cCloseSlash 伤害。","",
        "| 日志 | 场景 | 发出 | 手柄回读 | 进入挥击 | 上捞命中 | 有相杀反应 | 怪物硬直 | 追击命中 | 随后精防放电 |",
        "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    later=[]
    for path in paths:
        rows=list(stream(path))
        events=audit(rows)
        groups=breakdown(rows)
        code=path.stem[-6:]
        for mode in ("all",*FAMILIES):
            items=[x for x in events if mode in ("all",x["mode"])]
            c=sum((summary(x) for x in items), Counter())
            if not items and mode!="all":
                continue
            body=[str(c[k]) for k in ("orders","pad","blade","hit","reaction","stagger","cross","guard")]
            lines.append("| "+" | ".join([code,FAMILIES.get(mode,"全部"),*body])+" |")
        later += ["",f"## [{code}](../runs/{path.stem}.md)","",
          "| 分段 | 可追踪 | 开始时收刀 | 调整朝向或站位 | 发上捞 | 发格挡 | 发翻滚 | 单次掉血 ≥30 的段数 |",
          "|---|---:|---:|---:|---:|---:|---:|---:|"]
        for mode,c in groups.items():
            later.append("| "+" | ".join([FAMILIES[mode],*(str(c[k]) for k in
                     ("n","sheathed","step","offset","guard","roll","losses"))])+" |")
        later+=["","| 行 | 秒 | 动作 | 起手 | 预估接触秒 | 实际身体接触秒 | 挥击启动秒 | 上捞伤害 | 反应 | 追击伤害 | 后续回读 | 期间掉血 |",
                  "|---:|---:|---|---|---:|---:|---:|---:|---|---:|---|---:|"]
        for e in events:
            short_evidence="、".join(f"+{dt:.2f} {k}{r if r is not None else ''} {t}"
                for dt,t,k,r in e["events"] if t not in ("其他霸体","未定"))
            result=e["stagger_name"] if e["proof"] and e["stagger"] is not None else e["reaction"] or "无硬直证据"
            if not e["complete"]:
                result+="（片段不全）"
            values=[str(e["line"]),show(e["at"],3),FAMILIES[e["mode"]],e["before"],show(e["lead"]),
                    show(e["body"]),show(e["slash"]),show(e["cut"],1),result,
                    show(e["cross"],1),short_evidence or "—",show(sum(delta for _,delta in e["drops"]),1)]
            later.append("| "+" | ".join(values)+" |")
        del rows
    lines+=["","手柄回读要求 XInput 记录出现对应指令的 Y+B 步骤。上捞和追击伤害只算同一目标上可核对的猎人直接命中。"
            "反应指猎人进入 cParrySlashHit 系列，不能据此判定怪物倒退。放电精防要求接触时格挡位和精防计时有效，"
            "同时读到对应精防动作。放电和掉血观察至输入后 4.2 秒，可能包含下一招，不能全部归因于上捞。"
            "掉血按相邻生命值下降量累计，扣除上限降低的部分。","",
            "分段表从有效的前摇开始计数，每段可同时包含上捞、翻滚和格挡。缺少前摇、骑乘或进入场景太晚的片段不纳入分段表。"
            "表中的接触和挥击启动时间均以发出输入的观测时刻为起点。没有接触回调不表示一定避开。"]
    return "\n".join(lines+later)+"\n"


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    text=describe(args.logs)
    if args.out:args.out.write_text(text,encoding="utf-8")
    else:print(text,end="")
