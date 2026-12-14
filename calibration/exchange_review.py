"""Offline comparison of AT Rey Dau exchanges. Does not replay or send any controls."""
import argparse
from collections import Counter,defaultdict
from pathlib import Path
import statistics
import json

if __package__:
    from .roll_review import samples,short,valid
    from .guard_clock import tag
    from .volume_review import receipts
else:
    from roll_review import samples,short,valid
    from guard_clock import tag
    from volume_review import receipts

NEUTRAL={"cRun","cMove","cMoveStop","cDash","cIdle","cWalk","cDashStop","cRunStop",
    "cAimIdle","cAimWalk","cAimWalkStop","cAttackToWalk","cAttackToWalkLater","cIdleTurn"}
ROLLS={"cDodge","cDodgeBack","cDodgeLeft","cDodgeRight","cDodgeFront","cAimDodgeFront","cAimDodgeLeft","cAimDodgeRight"}
STROKES={"cVerticalSlash","cStrongVerticalSlash","cSpiritVerticalSlash2","cSpiritSideSlash","cTackle"}
TECH={"cGuardReaction_Tech","cGuardReaction_TechMiddle"}
VAR_KEYS=("rail","left","right","tail","spark","state","interrupt","table_id","branch","argument","attack_stay","tired")

def med(values):
    return f"{statistics.median(values):.2f}" if values else "—"


def usable(r):
    o=r.get("obs",{})
    return (valid(r) and r.get("phase")=="hunt" and o.get("target_profile")=="rey_dau"
            and o.get("target_legendary")==2 and o.get("weapon_type")==0
            and (o.get("target_hp") or 0)>0 and (o.get("health")or 0)>0
            and isinstance(r.get("observed_at"),(int,float)))


def groups(rows):
    last=None;start=None
    for r in rows:
        if not usable(r):last=None;continue
        o=r["obs"];now=r["observed_at"]
        who=(r.get("session"),r.get("boot"),o["target_unique_index"],o.get("target_object_address"))
        if not last or last[0]!=who or not 0<now-last[1]<=.42:
            start=r["line"]
        last=(who,now)
        yield r,start


def readback(rows):
    checks=defaultdict(Counter)
    seen=set();vars_=defaultdict(Counter);tables=Counter();stages=Counter()
    for r,segment in groups(rows):
        o=r["obs"];ai=o.get("rey_ai") or {}
        at=ai.get("at")
        k=(segment,"ai",at)
        if at is not None and k not in seen and 0<=r["observed_at"]-at<=.17:
            seen.add(k)
            if ai.get("unavailable"):stages["error"]+=1
            for key in VAR_KEYS:
                if ai.get(key) is not None:vars_[key][ai[key]]+=1
            for name in ("main","jump"):
                p=ai.get(name)
                if p:tables[(name,p.get("runtime"),p.get("index"),p.get("row"))]+=1
            stages["samples"]+=1
        ack=o.get("rey_readback")or {}
        key=(segment,"readback",ack.get("at"))
        if ack.get("at") is not None and key not in seen and ack.get("source")=="prior":
            seen.add(key)
            for bucket in ("all",ack["from"],"reliable" if ack.get("reliable") else "weak"):
                checks[bucket].update(n=1,first=int(ack["correct"]),both=int(ack["covered"]))
    return checks,vars_,tables,stages


def events(rows):
    """Attribute a counter only once: a second guard supersedes the first."""
    s=Counter();t=Counter();strokes=defaultdict(Counter);outcomes=defaultdict(list)
    history=None;seg=None;last_hit=None;counter=None;pivot=None;stroke=None
    periods=[];turn=0
    def end_turn():
        nonlocal turn
        if turn>0:periods.append(turn)
        turn=0
    def finish():
        if stroke and stroke[3]:
            strokes[stroke[0]].update(n=1,hits=int(stroke[2]))
    for r,g in groups(rows):
        o=r["obs"];now=r["observed_at"];h=short(o.get("hunter_action_name"))
        m=short(o.get("action_name"));a=(r.get("intent") or {}).get("action") if r.get("dispatch")=="sent" else None
        x=o.get("exchange") or {};aim=o.get("aim_decision")or {}
        if seg!=g:
            seg=g;history=None;counter=pivot=last_hit=stroke=None
            end_turn()
        grounded=not o.get("mounted") and not h.startswith(("cBattleRide","cPorter","cFastTravel"))
        eligible=grounded and "Sleep" not in m and not (o.get("wakeup")or o.get("sneak_report",{}).get("handled"))
        melee=eligible and (o.get("distance") or 1e6)<=10
        ready=melee and aim.get("ready")
        if history:
            prev=history["obs"];p=short(prev.get("hunter_action_name"));dt=now-history["observed_at"]
            pt=short(prev.get("action_name"))
            if not prev.get("mounted") and not p.startswith(("cBattleRide","cPorter","cFastTravel")) and "Sleep" not in pt and not prev.get("wakeup"):
                t["ground"]+=dt
                if (prev.get("distance")or 1e6)<=10:t["close"]+=dt
                if history.get("detail")=="face target" and (prev.get("distance")or 1e6)<=12 and p in NEUTRAL:
                    t["turn"]+=dt;turn+=dt
                else:end_turn()
            else:end_turn()
            dh=(o.get("hit_count") or 0)-(prev.get("hit_count") or 0)
            dd=(o.get("hit_damage") or 0)-(prev.get("hit_damage") or 0)
            if prev["health"]-o["health"]>=10:s["drops"]+=1
            if dh>0 and dd>0 and eligible:
                s["hits"]+=dh;t["damage"]+=dd
                if last_hit is not None:outcomes["between"].append(now-last_hit)
                last_hit=now
                if counter and now-counter[0]<=2.6:
                    outcomes["retaliation"].append(now-counter[0])
                    s["reply"]+=1;counter=None
                last=short(o.get("last_hit_action"))
                if stroke and last==stroke[0]:stroke[2]=True
                if melee:t["inside"]+=dd
            if counter and (now-counter[0]>2.6 or o.get("damage_action")):counter=None
            if grounded and h in TECH and p not in TECH and o.get("just_guard_action"):
                s["tech"]+=1
                if (o.get("distance") or 99)<=12:
                    s["tech_close"]+=1;counter=(now,h)
            if h!=p:
                if eligible and h=="cTackle":s["shoulder"]+=1
                if eligible and h in ROLLS and p not in ROLLS:s["roll"]+=1
                if eligible and h=="cSpiritSideSlash":s["leap"]+=1
            # Aerial offsets have their own enemy reaction. A flinch may
            # begin one sample after the hunter has already changed clip.
            if m in ("cDamageParry","cDamageParryFly") and pt not in ("cDamageParry","cDamageParryFly"):
                s["offset"]+=1
            if stroke and stroke[0]!=h:finish();stroke=None
            if not stroke and h in STROKES and h!=p and eligible:
                stroke=[h,now,last==h if dh>0 and dd>0 else False,True]
        if pivot:
            if now-pivot[0]>.8 or o.get("damage_action"):pivot=None
            elif aim.get("ready"):
                s["lined"]+=1;outcomes["align"].append(now-pivot[0]);pivot=None
        if a=="approach" and x.get("turn") and not pivot:
            pivot=(now,h);s["pivot"]+=1
        if a=="attack" and x.get("riposte"):s["riposte"]+=1
        if x.get("press") and a in ("attack","charge","tackle"):s["press"]+=1
        if a=="tackle" and x.get("press")=="roll_in":s["roll_in"]+=1
        if x.get("position") and a=="approach":s["position"]+=1
        if x.get("delay"):s["delay"]+=1
        if x.get("bridge")=="sustain":s["bridge"]+=1
        if x.get("bridge")=="convert":s["convert"]+=1
        if a in ("guard","offset","dodge","attack","charge","tackle","focus_strike","secondary"):s[a+"_sent"]+=1
        if melee and h in NEUTRAL and not o.get("damage_action") and not ready:s["need_facing"]+=1
        history=r
    end_turn()
    t["longest"]=max(periods,default=0)
    return s,t,strokes,outcomes

def contacts(rows):
    """Group callbacks from the same instant; don't count an R key as protection."""
    count=Counter();deltas=[];seen=set();events=[]
    for record in receipts(rows):
        event=record.event
        key=(record.row.get('session'),record.row['obs'].get('target_unique_index'),round(event["at"],3))
        if key in seen:continue
        seen.add(key)
        count[tag(record)]+=1
        if record.loss is None or record.loss<10 or not record.pre:continue
        r=record.pre[-1];o=r['obs'];h=short(o.get("hunter_action_name"))
        if h not in ROLLS:continue
        order=next((q for q in record.pre[::-1] if q.get("dispatch")=="sent"
                    and (q.get("intent")or {}).get("action") in ("dodge","guard","tackle","offset")),None)
        if not order or order["intent"]["action"]!="dodge":continue
        dt=event["at"]-order["observed_at"]
        if not 0<dt<=.60 or short(order["obs"].get("hunter_action_name")) in ROLLS:continue
        deltas.append(dt)
        flags=event.get("flags") or {}
        timer=flags.get("no_hit_timer")
        expired=timer is not None and timer<=0 and flags.get("dodge") is False
        count["roll_expired"]+=int(expired)
        events.append((order["line"],order["elapsed"],short(o.get("action_name")),o.get("motion_id"),
                       round(dt*1000),None if timer is None else round(timer*1000),round(record.loss,1)))
    return count,deltas,events


def fraction(c):
    return f"{c['first']}/{c['n']} ({c['first']/c['n']:.1%})" if c['n'] else "—"

def controller_metrics(rows):
    """Count distinct callbacks and airborne effects, never count repeated snapshots."""
    contact={}
    flashes={}
    choices=Counter()
    aims=Counter()
    for r in rows:
        o=r.get("obs") or {}
        if not r.get("foreground") or o.get("quest_id")!=450 or not o.get("target_found"):continue
        uid=o.get("target_unique_index")
        if uid is None:continue
        key=(r.get("session"),r.get("boot"),uid)
        for q in o.get("hit_parts") or ():
            if (q.get("uid")!=uid or q.get("index") is None or not q.get("at")
                   or q.get("direct_hunter") is not True or q.get("attack_type")!="app.cAttackParamPl"):continue
            contact[key+(q["index"],q["at"])]=q
        shot=(o.get("flash") or {}).get("last") or {}
        if shot.get("uid")==uid and shot.get("sent") is not None:
            flashes[key+(shot["sent"],)]=shot
        if r.get("dispatch")!="sent":continue
        i=r.get("intent") or {}
        if i.get("action")=="slinger_shot":choices["shot"]+=1
        if i.get("action")=="focus_strike":choices["pierce"]+=1
        if i.get("action")=="blade_aim":aims["track"]+=1
        if i.get("face_step"):aims["step"]+=1
        if (o.get("duel") or {}).get("choice"):choices[o["duel"]["choice"]]+=1
    parts=[v for v in contact.values() if v.get("part_category")==0 and v.get("part_index") is not None]
    heads=[v for v in parts if v.get("head_part") is True]
    count=lambda k:sum(1 for q in flashes.values() if q.get(k))
    return {
        "集中贯穿斩指令 / 保持集中跟踪 / 面敌横移":f"{choices['pierce']} / {aims['track']} / {aims['step']}",
        "肩撞后抢横扫 / 弱点硬直蓄真蓄 / 正面续防":f"{choices['shoulder_leap']} / {choices['critical_spirit']} / {choices['face_block']}",
        "闪光发射 / 弹药减少 / 致盲 / 近时落地":f"{choices['shot']} / {count('verified')} / {count('blinded_at')} / {count('grounded_at')}",
        "直接攻击命中头部 / 部位可核对":f"{len(heads)} / {len(parts)}" if parts else "—",
        "头部命中伤害 / 可核对的部位伤害":(
            f"{sum(p['damage'] for p in heads):.1f} / {sum(p['damage'] for p in parts):.1f}" if parts else "—"),
    }


def metrics(path):
    rows=list(samples(path))
    if not any(usable(r) for r in rows):raise ValueError(f"No comparable hunt rows: {path}")
    counts,times,swing,timing=events(rows)
    checks,fields,positions,stats=readback(rows)
    contact,deltas,misses=contacts(rows)
    def stroke(k):
        a=swing[k]
        return f"{a['hits']}/{a['n']}" if a['n'] else "—"
    g=times["ground"]
    label=path.stem[-6:]
    summary={"地面交战可比时间（秒）":f"{g:.1f}",
        "距怪物中心 10 米内时间占比":f"{times['close']/g:.1%}" if g else "—",
        "地面命中增量 / 分钟":f"{counts['hits']*60/g:.2f}" if g else "—",
        "地面伤害增量 / 分钟":f"{times['damage']*60/g:.1f}" if g else "—",
        "连续命中间隔中位（秒）":med(timing["between"]),
        "近身可移动时仅转镜头累计 / 最长（秒）":f"{times['turn']:.2f} / {times['longest']:.2f}",
        "纵斩有命中回读 / 观察到完整动作":stroke("cVerticalSlash"),
        "强蓄力斩有命中回读 / 观察到完整动作":stroke("cStrongVerticalSlash"),
        "真蓄力末段有命中回读 / 观察到完整动作":stroke("cSpiritVerticalSlash2"),
        "历史飞身横扫有命中回读 / 观察到完整动作":stroke("cSpiritSideSlash"),
        "肩撞有命中回读 / 观察到完整动作":stroke("cTackle"),
        "精防回调 / 普通格挡回调 / 肩撞霸体":f"{contact['精防双证据']} / {contact['普通格挡']} / {contact['肩撞霸体']}",
        "12 米内精防后 2.6 秒内打中 / 近身精防":f"{counts['reply']} / {counts['tech_close']}",
        "精防反击耗时中位（秒）":med(timing["retaliation"]),
        "相杀硬直进入次数":counts["offset"],
        "翻滚指令 / 观察到翻滚段":f"{counts['dodge_sent']} / {counts['roll']}",
        "已起滚仍掉血 ≥10 的回调组 / 计时已结束":f"{len(deltas)} / {contact['roll_expired']}",
        "上述回调距指令读数的时间中位（秒）":med(deltas),
        "短步后 0.8 秒内进入出刀范围 / 转向段":f"{counts['lined']} / {counts['pivot']}",
        "主动翻滚接肩撞 / 精防反击请求":f"{counts['roll_in']} / {counts['riposte']}",
        "延后翻滚 / 预留肩撞 / 转入防御请求":f"{counts['delay']} / {counts['bridge']} / {counts['convert']}",
        "下一动作族首选命中":fraction(checks['all']),
        "高置信分支首选命中":fraction(checks['reliable']),
        "专属状态样本 / 不同主表与跳表位置":f"{stats['samples']} / {len(positions)}"}
    detail={"checks":dict(checks),"fields":dict(fields),"positions":positions.most_common(8),"misses":misses,
            "count":counts,"times":times,"strokes":dict(swing),"contact":contact}
    summary.update(controller_metrics(rows))
    return label,summary,detail


def report(results):
    lines=["# 历战王煌雷龙 · 实机攻防对照","",
        "相同任务、同一目标、前台、有效猎人与怪物体力、采样间隔不超过 420 毫秒。按观测时间累计，回读中断时切断计时。"
        "地面交战剔除鹭鹰龙、骑乘怪物和睡眠流程，包含近身、追击和受击动作，分母与整场结算耗时不同。"
        "逐刀命中需要在该动作段内观察到己方命中数与伤害同时增长，并匹配最后命中动作。受击或采样缺失可能导致漏计。","",
        "| 指标 | "+" | ".join(k for k,_,_ in results)+" |","|---|"+"---:|"*len(results)]
    for k in results[0][1]:
        lines.append("| "+k+" | "+" | ".join(str(r[k])for _,r,_ in results)+" |")
    lines.extend(["","精防回调要求格挡位、精防计时和精防动作同时出现，同一毫秒只计一组。"
        "近身反击从精防动作首次出现算起，再次精防、受击、断档或超过 2.6 秒即终止。"
        "相杀硬直按怪物进入相杀受创状态计数。实际输入与回读存在采样误差。"
        "短步后的进入范围不证明打中。翻滚结束时刻仅说明该次接触的保护状态，不足以证明延后一定能躲过。",""])
    lines+=["手柄指令按前台派发计数。闪光效果分别按扣弹、游戏致盲标志和短时间内落地核对。落地可能另有原因。"
            "命中部位仅统计明确来自主猎人的普通攻击参数、部位分类和可用的部位编号。缺少部位记录显示为破折号。",""]
    for label,_,d in results:
        lines+=["## "+label,""]
        if d["fields"]:
            lines+=["| 运行字段 | 去重样本分布 |","|---|---|"]
            for k,v in d["fields"].items():
                lines.append(f"| {k} | "+ "，".join(f"{a} × {n}" for a,n in v.most_common(10))+" |")
            lines+=["","| 起始段 | 第一候选命中 / 可核对 | 前两项覆盖 |","|---|---:|---:|"]
            for k,c in sorted(d['checks'].items()):
                lines.append(f"| {k} | {fraction(c)} | {c['both']} |")
            lines.append("")
        if d["misses"]:
            lines+=["| 指令行 | 秒 | 怪物动作 | 片段 | 经过（毫秒） | 保护剩余（毫秒） | 净掉血 |",
                    "|---:|---:|---|---:|---:|---:|---:|"]
            for row in d["misses"]:
                lines.append("| "+" | ".join(str(x) if x is not None else "—" for x in row)+" |")
            lines.append("")
    return "\n".join(lines)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("logs",type=Path,nargs="+")
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    doc=report([metrics(p) for p in args.logs])
    if args.out:args.out.write_text(doc+"\n",encoding="utf8")
    else:print(doc)


if __name__=="__main__":main()
