"""Audit wing-slam timing and reorient the recorded roll for a geometry-only sensitivity check."""
from pathlib import Path
import argparse
import math
import json
if __package__:
    from .volume_review import receipts,gap,samples,short
else:
    from volume_review import receipts,gap,samples,short

DIRECTIONS=("forward","forward_right","right","back_right","back","back_left","left","forward_left")
LABELS=("前","右前","右","右后","后","左后","左","左前")


def rotate(capsule,origin,steps):
    """Hold vertical motion, radii and XZ pivot fixed; rotate both endpoints."""
    if not steps:return list(capsule)
    angle=math.radians(45*steps)
    c,s=math.cos(angle),math.sin(angle)
    result=list(capsule)
    for i in (0,3):
        x,z=capsule[i]-origin['x'],capsule[i+2]-origin['z']
        result[i]=origin['x']+x*c-z*s
        result[i+2]=origin['z']+x*s+z*c
    return result


def experiment(contact):
    e=contact.event
    if e.get('request')!=9 or not e.get('hunter') or not e.get("attack"):return
    row=next((r for r in reversed(contact.pre)if r.get("dispatch")=="sent" and
          (r.get('intent')or{}).get("action") in ("dodge","guard","tackle","offset")),None)
    if not row or row["intent"]["action"]!="dodge" or e["at"]-row["observed_at"]>.58:return
    o=row['obs'];heading=row["intent"].get("direction")
    origin=o.get("player_position")
    if (short(o.get("action_name"))!="cBladeSlam" or heading not in DIRECTIONS or not origin
            or not 0<e["at"]-row["observed_at"]):return
    reference=DIRECTIONS.index(heading)
    frames=[];sources=[]
    for q in contact.pre:
        z=q["obs"]
        if (q["observed_at"]<row["observed_at"] or z.get("target_object_address")!=o.get("target_object_address")
                or short(z.get("action_name"))!="cBladeSlam"):continue
        vol=z.get("hit_volumes") or {}
        if (vol.get("hunter_source") not in ("live","joints") or vol.get("preview") or vol.get("at",0)<row["observed_at"]
                or not vol.get("hunter") or vol["at"]>e["at"]):continue
        shapes=[s for s in vol.get("shapes",()) if s[7]==9 and s[9]==e["activation"] and s[11] in (1,2,3,4)]
        if shapes:
            frames.append((q["line"],vol["hunter"],shapes))
            sources.append(vol["hunter_source"])
    results=[]
    for i in range(8):
        specific=gap(rotate(e['hunter'],origin,i-reference),e["attack"])
        samples_=[min(gap(rotate(h,origin,i-reference),s)for h in hero for s in shapes)
                  for _,hero,shapes in frames]
        results.append((i,specific,min(samples_+[specific])))
    return dict(line=row["line"],elapsed=row["elapsed"],at=contact.elapsed,frame=o["action_frame"],
        bank=o["motion_bank_id"],clip=o["motion_id"],tree=(o.get("motion_leaf") or {}).get("tree_end"),
        index=e.get("index"),age=e["at"]-row["observed_at"],timer=(e.get("flags")or{}).get("no_hit_timer"),
        reference=reference,results=results,samples=len(frames),shapes=[len(v) for _,_,v in frames],
        lost=contact.loss,role=o.get("targeting_player"),sources=sources)


def data(p):
    out=[];seen=set()
    for contact in receipts(samples(p)):
        if contact.event.get("request")!=9:continue
        key=contact.event["at"],contact.event.get("activation")
        if key in seen:continue
        case=experiment(contact)
        if case:
            seen.add(key);out.append(case)
    return out


def report(paths,media=None):
    out=["# 翼砸 · 翻滚时间与方向复核","",
         "只处理同一怪物实例前台连续记录中，碰撞请求 9 前 580 毫秒内最后一次防守输入为翻滚的片段。"
         "同一时刻和激活只保留一条回调。时间取物理回调减指令所在游戏采样时间，未扣除输入传递延迟。","",
         "固定输入时猎人的水平位置为旋转中心。将实测翻滚轨迹的上下身胶囊、接触回调的猎人胶囊分别按 45 度旋转，"
         "保持竖直位移、半径、怪物运动和采样时刻不变。数值为表面间距，负值表示几何重叠。"
         "仅回调列来自引擎接触点，原方向为实测值，其他方向为转动后的假设值。"
         "全部样本列也计入无敌时的关节估计姿势，几何重叠不等于命中。"
         "实际游戏有转向、地面、障碍和输入差异，未观测时刻与回调时刻之外的其他形状也可能造成接触。"
         "这是方向敏感度检查，不能当成改变方向或延迟按键后的真实伤害结果。",""]
    for p in paths:
        v=data(p)
        out+=[f"## {p.stem[-6:]}",""]
        if not v:out+=["没有符合条件的回调。",""];continue
        for ex in v:
            j=ex["reference"]
            lag=round(ex["age"]*1000)
            timing=f"{ex['elapsed']:.3f} 秒"
            if media:
                meta=json.loads(media.read_bytes())
                if meta["trace"]==p.name:timing+=f"（录像 {ex['elapsed']+meta['start_offset']:.3f} 秒）"
            out+=[f"记录 L{ex['line']}，{timing}，动作 {ex['bank']}/{ex['clip']} 第 {ex['frame']:.1f} 帧。"
                  f"原指令向{LABELS[j]}，{lag} 毫秒后接触索引 {ex['index']}。"
                  f"回调前可复算的攻击快照 {ex['samples']} 帧，形状数 {ex['shapes']}。"
                  f"猎人由实时胶囊提供 {ex['sources'].count('live')} 帧，关节估算 {ex['sources'].count('joints')} 帧。","",
                  "| 方向 | 仅回调形状（米） | 全部可见样本最小值（米） |","|---|---:|---:|"]
            for i,at,low in ex['results']:
                label=LABELS[i]+("（原轨迹）" if i==j else "")
                out.append(f"| {label} | {at:.3f} | {low:.3f} |")
            out.append("")
    return "\n".join(out)


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("logs",nargs="+",type=Path)
    ap.add_argument("--media",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    result=report(args.logs,args.media)
    if args.out:
        if args.out.resolve() in {f.resolve()for f in args.logs+[args.media]if f}:ap.error("output would replace evidence")
        args.out.write_text(result+"\n",encoding="utf8")
    else:print(result)
