"""Audit roll requests, actual contacts and counterfactual beam clearance offline."""
from collections import Counter
from math import dist, hypot
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import argparse

from .duel_windows import name, stream, same_hunt
from .volume_review import gap

ROOT=Path(__file__).resolve().parent.parent
REASONS={"motion":"招式时间窗","shot":"射线与雷炮","body":"近身碰撞响应","field":"落雷与残电",
         "cancel":"追位或取消后摇","roar":"吼叫","other":"其他"}
DAMAGE={"body":"身体攻击","jab":"头刺放电","point":"地面雷暴","close":"近身雷炮爆炸",
        "beam":"雷炮射线或扇形","blast":"大雷炮爆炸","unknown":"未归因"}
WATCH=("hunter_motion_bank_id","hunter_motion_id","hunter_action_frame","distance","target_position",
       "player_position","health","hurt_pose","beam_events","beam_risk","ground_events","ground_escape",
       "storm","rey_spark_frame","rail_escape","hit_forecast","body_contacts","decision_stage",
       "motion_bank_id","motion_id","action_frame","drawn","move_action_enabled","interaction","gs_response",
       "rail_timing","body_attack_shapes","target_unique_index","target_object_address","beam_uid","ground_uid")


def samples(path):
    last=None
    block=0
    for row in stream(path):
        o=row.get("obs") or {}
        t=row.get("observed_at")
        if not same_hunt(row) or t is None:
            last=None
            continue
        key=(row.get("session"),row.get("boot"),o.get("quest_id"),o["target_unique_index"],o.get("target_object_address"))
        if last is None or last[0]!=key or not 0<t-last[1]<=.42:
            block+=1
        last=key,t
        item={k:o[k] for k in WATCH if k in o}
        item.update(n=row["line"],t=t,elapsed=row["elapsed"],block=block,phase=row["phase"],
                    i=(row.get("intent") or {}) if row.get("dispatch")=="sent" else {},
                    h=name(o.get("hunter_action_name")),m=name(o.get("action_name")),detail=row.get("detail",""))
        if not item.get("hurt_pose") and o.get("hit_volumes"):
            v=o["hit_volumes"]
            item["hurt_pose"]={k:v.get(k) for k in ("at","hunter","hunter_source","velocity")}
        yield item


def trigger(a):
    if a.get("decision_stage")=="discharge":return "field"
    if a["i"].get("close_route") or a.get("decision_stage")=="sequence":return "cancel"
    if "roar" in a["detail"]:return "roar"
    if a["detail"]=="evade approaching monster collider":return "body"
    if a.get("rail_timing") or a.get("beam_risk") or "Railgun" in a["m"]:return "shot"
    return "motion" if a.get("decision_stage")=="evade" else "other"


def projected(a):
    q=a.get("hit_forecast") or {}
    return bool(q.get("entry") is not None or q.get("eta") is not None or q.get("overlap")
                or q.get("gap",100)<.12)


def entered(h):
    return h.startswith(("cDodge","cAimDodge","cEscapeDodge")) and "ToDash" not in h and "ToRun" not in h and "Land" not in h


def match_contact(o,event):
    if not event:return "unknown"
    if event.get("resource")==1:return "body"
    cap=event.get("attack")
    if not cap or len(cap)<7:return "unknown"
    radius=cap[6]
    if dist(cap[:3],cap[3:6])<.05:
        if o.get("ground_uid")==o.get("target_unique_index"):
            for e in o.get("ground_events") or ():
                if (e["id"] in (10,17,28) and abs(radius-e["radius"])<=.06
                        and abs(e["at"]-event["at"])<=.32 and hypot(cap[0]-e["x"],cap[2]-e["z"])<.15):
                    return "point"
        for r,kind in ((2.2,"jab"),(6.5,"close"),(8,"blast")):
            if abs(radius-r)<.03:return kind
    elif any(abs(e["at"]-event["at"])<.45 and e["stage"]=="fire"
             for e in o.get("beam_events") or ()):
        return "beam"
    return "unknown"


def losses(rows):
    for prev,o in zip(rows,rows[1:]):
        if (o["block"]!=prev["block"] or o["t"]-prev["t"]>.35 or o.get("health") is None
                or prev.get("health") is None or prev["health"]-o["health"]<=1):continue
        contact=max((x for x in o.get("body_contacts") or () if o["t"]-.14<=x["at"]<=o["t"]+.025),
                    key=lambda x:x["at"],default=None)
        flags=(contact or {}).get("flags") or {}
        yield dict(n=o["n"],amount=prev["health"]-o["health"],kind=match_contact(o,contact),
                   guard=bool(flags.get("guard")),tech=bool(flags.get("guard") and flags.get("tech_window")),
                   contact=contact)


def rays(a,follow):
    """For an already chosen roll compare the original pose to the actual shot that followed."""
    warning=a.get("beam_risk") or {}
    pose=a.get("hurt_pose") or {}
    family=warning.get("family")
    uid=a.get("target_unique_index")
    if (family not in ("small","middle","large") or not uid or a.get("beam_uid")!=uid
            or not pose.get("hunter") or pose.get("hunter_source")!="live"
            or len(pose["hunter"])!=2 or not all(box[7]==1 for box in pose["hunter"])
            or not 0<=a["t"]-pose["at"]<=.08):return
    events={}
    for b in follow:
        if b["t"]-a["t"]>.53 or b.get("beam_uid")!=uid:continue
        for e in b.get("beam_events") or ():
            if (e["family"]==family and e["stage"]=="fire" and e.get("live") and abs(e["at"]-a["t"])<.32
                    and e.get("live_at",0)>=a["t"]-.10 and abs(b["t"]-e["live_at"])<.11):
                events[e["at"],e["live_at"]]=e
    if not events or len({k[0] for k in events})>1:return
    best=drift=10000
    vel=pose.get("velocity")
    for shot in events.values():
        cap=shot["live"]
        for box in pose["hunter"]:
            best=min(best,gap(box,cap))
            if vel:
                dt=min(.28,max(0,shot["live_at"]-pose["at"]))
                for i in range(6):
                    shifted=[x+vel[k%3]*dt*i/5 for k,x in enumerate(box[:6])]+[box[6]]
                    drift=min(drift,gap(shifted,cap))
    return dict(family=family,gap=best,drift=drift if vel else None,
                shapes=[e["live"][:7] for e in events.values()])


def rolls(rows):
    start=next(a["target_position"] for a in rows if a["phase"]=="hunt" and a.get("target_position"))
    for ix,a in enumerate(rows):
        if a["i"].get("action")!="dodge":continue
        prev=a
        first=None
        follow=[a]
        hp=0.
        for b in rows[ix+1:ix+30]:
            if a["block"]!=b["block"] or b["t"]-a["t"]>.78 or b["i"].get("action")=="dodge":break
            if (first is None and entered(b["h"]) and (prev["h"]!=b["h"]
                    or b.get("hunter_action_frame",0)+3<prev.get("hunter_action_frame",0))):
                first=b["t"]-a["t"]
            if prev.get("health") and b.get("health") is not None and prev["health"]-b["health"]>1:
                hp+=prev["health"]-b["health"]
            follow.append(b)
            prev=b
        p=a.get("player_position") or start
        yield dict(n=a["n"],zone=0 if hypot(p["x"]-start["x"],p["z"]-start["z"])<160 else 1,
                   trigger=trigger(a),body=projected(a),start=first,loss=hp,ray=rays(a,follow),
                   frame=a,follow=follow)

def policy(path,root):
    from .replay_rey import replay
    from .compare_policy import bridge_status
    by_line={}
    def capture(row,i,why,o):
        by_line[row["line"]]=(i and i.action or "-",why or "",o.clearance and o.clearance.source)
    replay(path,[],root=root,prepare=bridge_status,observe=capture)
    return by_line


def compare(path,archive):
    """Compare the actual deployed policy snapshot, not just a folder sharing a name."""
    from autobot.deployment import lua_sources, fingerprint, CATALOG
    version=next(stream(path))["runtime_version"]["lua"]
    # Lua 5.4 may use a narrow Windows path to load Lua source files.
    with TemporaryDirectory(dir=ROOT, prefix=".replay-") as tmp:
        root=Path(tmp).resolve()
        with ZipFile(archive) as z:
            for n in z.namelist():
                if not (n.startswith("orange/") and n.endswith(".lua") or n in ("OrangeAutoBot.lua",CATALOG.as_posix())):continue
                target=(root/n).resolve()
                if not target.is_relative_to(root):raise ValueError("Bad module path")
                target.parent.mkdir(exist_ok=True,parents=True)
                target.write_bytes(z.read(n))
        if version!=fingerprint(root,lua_sources(root)+[CATALOG]):raise ValueError("Baseline does not match recorded build")
        old=policy(path,root)
    new=policy(path,ROOT)
    if old.keys()!=new.keys():raise ValueError("Unmatched observations")
    return old,new


def summary(path,rows,orders,drops,policies=None):
    counts=Counter(z["trigger"] for z in orders)
    missing=[z for z in orders if z["start"] is None]
    time_only=sum(z["trigger"]=="motion" and not z["body"] for z in orders)
    narrow=[z for z in orders if z["ray"] and z["ray"]["family"] in ("small","middle")]
    high=Counter(z["kind"] for z in drops)
    lines=[f"# 十星煌雷龙 · {path.stem[-6:]} 翻滚复盘","",
           f"已派发 {len(orders)} 次翻滚，后续观察到 {len(orders)-len(missing)} 次进入翻滚动作。"
           f"有 {time_only} 次按近战时机出手时，没有明确的体积相交预测。"
           "实际没有掉血不能证明一次翻滚多余，缺少预测也不能证明安全。","",
           "| 输入主因 | 次数 | 确认进入翻滚 | 起滚未确认 | 0.78 秒内掉血 |",
           "|---|---:|---:|---:|---:|"]
    for key,label in REASONS.items():
        q=[z for z in orders if z["trigger"]==key]
        if not q:continue
        seen=sum(z["start"] is not None for z in q)
        lines.append(f"| {label} | {counts[key]} | {seen} | {len(q)-seen} | {sum(z['loss']>0 for z in q)} |")
    lines.extend(["","只计前台、派发成功、目标一致的记录。后续动作最多跟踪 0.78 秒，"
                  "换目标、再次请求翻滚、采样间隔超过 0.42 秒时截断。多重威胁按作出决定的主分支归类。","",
                  "## 掉血来源","",
                  "逐帧比对相邻体力差超过 1、间隔不超过 0.35 秒的记录。"
                  "命中来源按当次碰撞的资源、球体或胶囊形状及同刻雷点与弹道推断。"
                  "不使用掉血那一帧的怪物动作名直接归因。地面雷暴要求生效球半径一致、水平中心相距不足 0.15 米且时间差不超过 0.32 秒。","",
                  "| 来源 | 次数 | 合计掉血 | 格挡中 | 同时在精防窗口 |","|---|---:|---:|---:|---:|"])
    for key,label in DAMAGE.items():
        q=[z for z in drops if z["kind"]==key]
        if q:lines.append(f"| {label} | {high[key]} | {sum(z['amount'] for z in q):.1f} | {sum(z['guard'] for z in q)} | {sum(z['tech'] for z in q)} |")
    lines.extend(["",f"合计 {len(drops)} 次，掉血 {sum(z['amount'] for z in drops):.1f}，其中 {sum(z['guard'] for z in drops)} 次有格挡标志。"
                  "总战报另有明显掉血阈值，以上包含不足 10 点的损失。","",
                  "## 起始区与换区后","",
                  "以首次接敌时的怪物位置为原点，按水平距离 160 米分组。"
                  "这是本场实测位置的分隔，未读取地图的官方区域编号。只统计进入交战阶段时身边已生效的雷点，按时刻和位置去重。","",
                  "| 位置 | 实测距离范围 | 2 米半径雷点 | 3 米半径雷点 | 翻滚 | 地面分支触发 |","|---|---:|---:|---:|---:|---:|"])
    pos=next(a["target_position"] for a in rows if a["phase"]=="hunt" and a.get("target_position"))
    for index,label in enumerate(("起始区","换区后")):
        pts=set()
        ranges=[]
        for a in rows:
            if a["phase"]!="hunt" or not a.get("player_position"):continue
            p=a["player_position"]
            distance=hypot(p["x"]-pos["x"],p["z"]-pos["z"])
            if int(distance>=160)!=index:continue
            ranges.append(distance)
            if a.get("ground_uid")!=a["target_unique_index"]:continue
            for e in a.get("ground_events") or ():
                if e["id"] in (10,17,28):pts.add((e["id"],round(e["at"],3),round(e["x"],2),round(e["z"],2),e["radius"]))
        section=[z["trigger"] for z in orders if z["zone"]==index]
        if ranges:lines.append(f"| {label} | {min(ranges):.1f}–{max(ranges):.1f} 米 | "
                               f"{sum(p[-1]==2 for p in pts)} | {sum(p[-1]==3 for p in pts)} | {len(section)} | {section.count('field')} |")
    if narrow:
        fixed=[z['ray']['gap'] for z in narrow]
        lines+=["","## 小、中雷炮复核","",
                f"能匹配实射胶囊的翻滚有 {len(fixed)} 次。固定起滚前两条受击胶囊，"
                f"与随后实射的最小表面间距为 {min(fixed):.2f} 米，{sum(v<=0 for v in fixed)} 次预测相交。"
                "只比较这一发射线，未把其他攻击或新位置的风险当作零。"]
    if policies:
        before,after=policies
        oc,nc=[Counter(x[0] for x in y.values()) for y in policies]
        lines+=["","## 同一批观测上的策略比较","",
                f"两版分别重放 {len(before):,} 条原始观测。回放没有执行手柄输入，角色动作、位置和后续攻击仍为旧记录，"
                "不能直接推算省时、避免受击或通关率。回放不重新执行道具接口和菜单，旧版重放数也可能与实机派发数不同。","",
                "| 动作 | 原版重放 | 新版重放 |","|---|---:|---:|"]
        for k,label in (("dodge","翻滚"),("guard","格挡"),("tackle","肩撞"),("offset","相杀上捞"),("attack","普通攻击与连段"),("charge","蓄力"),("focus_strike","集中贯穿斩")):
            lines.append(f"| {label} | {oc[k]} | {nc[k]} |")
    lines+=["","## 逐次回读","",
            "起滚延迟按输入所在观测到首次动作回读的时间差计算。间距为实射与旧位置的三维最小表面间距，未匹配时留空。","",
            "| 原始行 | 控制器秒 | 主分支 | 怪物动作 | 猎人动作 | 起滚延迟 | 窗内掉血 | 实射间距 | 新版同帧 |",
            "|---:|---:|---|---|---|---:|---:|---:|---|"]
    for z in orders:
        a=z["frame"]
        speed="未确认" if z["start"] is None else f"{1000*z['start']:.0f} ms"
        ray=f"{z['ray']['gap']:.2f} m" if z["ray"] else "—"
        y=policies[1].get(a["n"]) if policies else None
        new=(y[0] if y[0]!="-" else "保持") if y else "—"
        lines.append(f"| {z['n']} | {a['elapsed']:.2f} | {REASONS[z['trigger']]} | {a['m']} | "
                     f"{a['h']} | {speed} | {z['loss']:.1f} | {ray} | {new} |")
    return "\n".join(lines)+"\n"


def report(path,baseline=None):
    rows=list(samples(path))
    return summary(path,rows,list(rolls(rows)),list(losses(rows)),compare(path,baseline) if baseline else None)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    parser.add_argument("--baseline",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    text=report(args.log,args.baseline)
    if args.out:args.out.write_text(text,encoding="utf8")
    else:print(text,end="")
