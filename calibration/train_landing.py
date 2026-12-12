"""Fit horizontal joint displacements from independent Rey attack instances.

python calibration/train_landing.py runs/*c72561.jsonl runs/*d01940.jsonl runs/*4ab79d.jsonl --validate runs/*ab5b83.jsonl --output orange/rey_paths.lua
"""
import argparse
from bisect import bisect_left
from collections import defaultdict
import json
import math
from pathlib import Path
from statistics import median

WIDTH=22
LEADS=(26,62,125,156,196,358)
PARTS={"head","left_foot","right_foot","left_wing","right_wing"}
GLIDE=("cBladeGlide","cToBladeGlide","cBladeSwingFly")


def point(p):
    return complex(p["x"],p["z"])


def joints(o,h,root):
    # Old samples only contain the selected point and head. In the new
    # traces the other joints are camera bearings, 3D ranges and heights.
    camera=math.atan2((root-h).imag,(root-h).real)-math.radians(o["bearing_deg"])
    points={}
    for part in o.get("aim_candidates") or []:
        if part["kind"] not in PARTS or part.get("bearing_deg") is None or (part.get("age") or 0)>.20:continue
        yaw=camera+math.radians(part["bearing_deg"])
        dist=math.sqrt(max(0,part["distance"]**2-part["height"]**2))
        points[part["kind"]]=h+dist*complex(math.cos(yaw),math.sin(yaw))
    if o.get("aim_position") and o.get("aim_kind") in PARTS and (o.get("aim_age") or 0)<=.20:
        points[o["aim_kind"]]=point(o["aim_position"])
    if o.get("head_position") and (o.get("head_age") or 0)<.19:
        points["head"]=point(o["head_position"])
    points["root"]=root
    return points


def read(path):
    rows=[]
    previous=old_hunter=before=None
    segment=occurrence=0
    with path.open(encoding="utf-8-sig") as stream:
        for line in stream:
            if not line.strip():continue
            r=json.loads(line)
            o=r.get("obs") or {}
            t=r.get("observed_at")
            f=o.get("action_frame")
            if not (r.get("foreground") and o.get("playing") and o.get("target_found") and o.get("quest_id")==450
                    and o.get("player_position") and o.get("target_position") and o.get("bearing_deg") is not None
                    and o.get("target_unique_index") is not None and f is not None and t and (o.get("health") or 0)>0
                    and o.get("target_profile")=="rey_dau" and not o.get("loading")):
                previous=None
                continue
            identity=(r.get("session"),r.get("boot"),o["target_unique_index"],o.get("target_object_address"))
            root,hunter=point(o["target_position"]),point(o["player_position"])
            action=(o.get("action_name") or "").rsplit(".",1)[-1]
            clip=(action,o.get("motion_bank_id"),o.get("motion_id"))
            if not previous or previous[0]!=identity or not 0<t-previous[1]<.4:
                segment+=1
                previous=None
                old_hunter=before=None
            if not previous or previous[2]!=clip or f+6<previous[3]:occurrence+=1
            previous=identity,t,clip,f
            pts=joints(o,hunter,root)
            axis=pts.get("head",root)-root
            unit=axis/abs(axis) if 1.2<=abs(axis)<=30 else None
            part=(o.get("aim_decision") or {}).get("selected",o.get("aim_kind"))
            actor=(o.get("hunter_action_name") or "").rsplit(".",1)[-1]
            if actor!=old_hunter:
                if not (actor.startswith("cAttackToWalk") and (old_hunter or "").startswith("cAttackToWalk")):
                    before=old_hunter
                old_hunter=actor
            lead=None
            if (r.get("intent") or {}).get("action")=="attack" and r.get("dispatch")=="sent" and not o.get("wakeup"):
                if o.get("drawn") is False:lead=62
                elif actor=="cStrongVerticalSlash" or (actor=="cTackle" and
                        (o.get("gs_flags") or {}).get("tackle_category")==2 and
                        (o.get("gs_flags") or {}).get("tackle_index")==17):lead=358
                elif actor.startswith("cGuardReaction_Tech"):lead=156
                elif actor.startswith("cAttackToWalk") and o.get("hunter_motion_id")==346 and (before or "").startswith("cGuardReaction_Tech"):lead=156
                elif actor.startswith("cAttackToWalk") and o.get("hunter_motion_id")==341 and (o.get("hunter_action_frame") or 0)<=55 and before in ("cStrongVerticalSlash","cVerticalSlash"):
                    lead=358 if before=="cStrongVerticalSlash" else 196
                elif actor in ("cVerticalSlash","cTackle"):lead=196
                else:lead=125
            approaching=(r.get("dispatch")=="sent" and (r.get("intent") or {}).get("action") in ("approach","turn")
                    and r.get("detail") in ("run to striking distance","face target","close distance")
                    and o.get("drawn") is False and o.get("mounted") is False and not o.get("damage_action")
                    and o.get("move_action_enabled") is not False and not o.get("prone") and not o.get("wakeup")
                    and not o.get("rail_escape") and not o.get("ground_escape") and not (o.get("body_attack_shapes") or 0)
                    and (o.get("aim_age") or 0)<=.18)
            rows.append((t,segment,occurrence,root,hunter,clip,f,unit,pts,part,lead,approaching))
    return rows


def pairs(rows,lead):
    times=[v[0] for v in rows]
    for t,seg,occ,root,hunter,clip,f,unit,points,part,requested,approach in rows:
        name,bank,motion=clip
        if (not unit or not name or bank is None or motion is None
                or f<0 or f>450 or abs(root-hunter)>45):continue
        glide=name.startswith(GLIDE)
        if lead==26 and not glide:continue
        goal=t+lead/100
        j=bisect_left(times,goal)
        j=min([j-1,min(j,len(rows)-1)],key=lambda i:abs(times[i]-goal))
        if abs(times[j]-goal)>.12 or rows[j][1]!=seg:continue
        later=rows[j][8]
        for k in sorted(points.keys()&later.keys()):
            if k=="root" and (lead>62 or not glide) or lead==26 and k!="root":continue
            if abs(points[k]-root)>30 or abs(later[k]-rows[j][3])>30:continue
            # The reference basis is fixed at the start of the forecast.
            delta=(later[k]-points[k])/unit
            yield (clip,int(f//WIDTH),lead,k),occ,delta,k==part and requested==lead


def center(values):
    return complex(median(x.real for x in values),median(x.imag for x in values))


def estimate(occurrences):
    # Every independent animation has one vote, irrespective of frame rate.
    votes=[center(seq) for seq in occurrences.values()]
    if len(votes)<3:return None
    v=center(votes)
    if abs(v)<.35:return None
    residual=sorted(abs(x-v) for x in votes)
    gains=[abs(x)-abs(x-v) for x in votes]
    if (sum(g>.1 for g in gains)/len(gains)<.7 or residual[int(.6*len(votes))]>.65*abs(v)
            or median(gains)<.32):return None
    return round(v.real*.75,3),round(v.imag*.75,3),len(votes)


def train(series):
    bins=defaultdict(lambda:defaultdict(list))
    for index,rows in enumerate(series):
        for h in LEADS:
            for key,occ,y,_ in pairs(rows,h):
                bins[key][index,occ].append(y)
    return {key:v for key,seq in bins.items() if (v:=estimate(seq)) is not None}


def export(model,output,sources):
    result=["-- Generated by calibration/train_landing.py from "+", ".join(p.stem[-6:] for p in sources),
            "-- Per-action median horizontal displacement in the root-to-head basis, metres.",
            "return {width="+str(WIDTH)+","]
    groups=defaultdict(list)
    for ((action,bank,motion),bucket,lead,k),(dx,dz,n) in sorted(model.items()):
        key=f"{action}/{bank}/{motion}/{bucket}/{lead}"
        groups[key].append(f"{k}={{{dx},{dz},{n}}}")
    for key,items in groups.items():
        result.append('["'+key+'"]={'+",".join(items)+"},")
    result.append("}")
    output.write_text("\n".join(result)+"\n",encoding="utf-8")


def validate(rows,model):
    stats=defaultdict(list)
    for h in LEADS:
        for key,occ,truth,ordered in pairs(rows,h):
            if key not in model:continue
            x,z,_=model[key]
            if key[-1]=="root":group="俯冲根节点"
            elif ordered:group="已派发的普通攻击选点"
            else:continue
            stats[group,h].append((abs(truth),abs(truth-complex(x,z))))
    return stats


def turn_errors(rows,model):
    """Compare both yaw choices from a common, fixed observer position."""
    def degrees(z):return math.degrees(math.atan2(z.imag,z.real))
    times=[r[0] for r in rows]
    for t,seg,_,root,hunter,clip,f,axis,points,part,_,approach in rows:
        if not approach or not axis or part not in points:continue
        key=(clip,int(f//WIDTH),62,part)
        if key not in model:continue
        delta=complex(*model[key][:2])*axis
        rel=points[part]-hunter
        if not 5.3<=abs(rel)<=15.5 or abs(rel+delta)<3 or abs(delta)>=4.5:continue
        shift=degrees((rel+delta)/rel)
        if not 3<=abs(shift)<=42:continue
        j=bisect_left(times,t+.62)
        j=min([j-1,min(j,len(rows)-1)],key=lambda i:abs(times[i]-t-.62))
        if abs(times[j]-t-.62)>.12 or rows[j][1]!=seg or part not in rows[j][8]:continue
        actual=degrees((rows[j][8][part]-hunter)/rel)
        changed=max(-16,min(16,.68*shift))
        yield abs(actual),abs((actual-changed+180)%360-180)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("logs",nargs="+",type=Path)
    ap.add_argument("--output",type=Path)
    ap.add_argument("--validate",type=Path,nargs="+",default=[])
    args=ap.parse_args()
    inputs=[p.resolve() for p in args.logs]
    if len(set(inputs))!=len(inputs) or any(p.resolve() in inputs for p in args.validate):
        ap.error("Each trace must occur once, in either fitting or validation.")
    model=train([read(p) for p in args.logs])
    if args.output:export(model,args.output,args.logs)
    print("# 煌雷龙 · 水平落点预测回测\n")
    print("拟合记录为 "+ "、".join(p.stem for p in args.logs)+f"。保留 {len(model)} 个有数据支持的组合。")
    print("按怪物动作、动作库、片段、22 帧区间、预测时长和部位建表。每次动作独立投票，至少三次。"
          "在怪物根节点朝向头部的局部坐标中取位移中位数，运行时取 75% 修正。")
    print("只评估前台、同目标、连续观测且未来仍读到同部位的样本。未来容差 0.12 秒。"
          "对照项假设目标停留在当前位置。位移误差单位为米。俯冲按观测帧统计，相邻样本相关。"
          "选点按普通进攻派发时刻统计，不含眠爆和持续蓄力。位置误差不能直接换算命中率或避伤率。")
    for p in args.validate:
        print(f"\n## {p.stem}\n")
        print("| 预测对象 | 提前秒数 | 更近 / 可比 | 原位置平均误差 | 预测平均误差 | 误差增加超过 0.5 米 |")
        print("| --- | ---: | ---: | ---: | ---: | ---: |")
        rows=read(p)
        for (label,h),pairs_ in sorted(validate(rows,model).items()):
            n=len(pairs_)
            print(f"| {label} | {h/100:.2f} | {sum(b<a for a,b in pairs_)} / {n} | "
                  f"{sum(a for a,b in pairs_)/n:.2f} | {sum(b for a,b in pairs_)/n:.2f} | "
                  f"{sum(b>a+.5 for a,b in pairs_)} |")
        turns=list(turn_errors(rows,model))
        if turns:
            n=len(turns)
            print(f"\n接近时的转向对照共 {n} 次，其中 {sum(b<a for a,b in turns)} 次更接近后续方位。"
                  f"平均绝对角度误差从 {sum(a for a,b in turns)/n:.2f}° 变为 {sum(b for a,b in turns)/n:.2f}°。"
                  "两种角度都以决策时猎人的位置为原点，比较未来 0.62 秒的同部位方向。"
                  "仅统计满足幅度、动作与连续性门槛的接近指令。")


if __name__=="__main__":main()
