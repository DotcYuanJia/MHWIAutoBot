"""Export selected collision telemetry as a self-contained, local HTML replay.

Never reads the game or injects any input. Position and velocity units match
the local Lua sensor. All displayed points are translated to the player origin.
"""
from collections import Counter
from pathlib import Path
import argparse
import json
import math
if __package__:
    from .volume_review import kind, receipts, samples, short, valid, key
else:
    from volume_review import kind, receipts, samples, short, valid, key

HERE=Path(__file__).resolve().parent
LABELS={0:"左翼滑翔",1:"电突刺",2:"双翼横扫",3:"甩尾",5:"翼刃",6:"翼钩",7:"右翼滑翔",
        8:"砸尾",9:"翼砸",12:"转身咬",14:"范围动作",15:"二段甩尾"}


def translated(s, p):
    if len(s)<7 or not all(math.isfinite(x) for x in s[:7]):
        raise ValueError("unreadable shape")
    return [round(x-p[k%3],4) for k,x in enumerate(s[:6])]+[round(s[6],4)]


def point(e,p):
    return [round(a-b,4) for a,b in zip(e,p)]


def projection_loader():
    """Optional offline re-projection of the threatening slot only."""
    from lupa.lua54 import LuaRuntime
    lua=LuaRuntime()
    lua.globals().project=HERE.parent.as_posix()
    lua.execute('package.path=project.."/?.lua;"..package.path')
    predict=lua.eval("""function(o,now)
        local M=require("orange.hit_motion")
        local v=o.hit_volumes
        local f={shapes=v.shapes,preview=v.preview,at=v.at,radius_scale=o.hit_forecast.motion.scale}
        local j
        for i,s in ipairs(f.shapes) do
            s.request,s.index,s.activation,s.kind=s[8],s[9],s[10],s[12]
            if s.index==o.hit_forecast.danger_index and s.request==o.hit_forecast.danger_set then j=i end
        end
        local m=M.solve(f,o,now)
        if not j or not m then return end
        local d={}
        for k=1,3 do
            local t=k*.08
            if t<=m.limit then d[k]=M.project(f,m,t)[j] end
        end
        return d
    end""")
    def extract(o,now):
        v=o["hit_volumes"]
        data={k:o[k] for k in ("motion_bank_id","action_frame","motion_id","target_profile","quest_id",
                               "target_legendary","mounted","hit_forecast","hit_volumes") if k in o}
        table=predict(lua.table_from(data,recursive=True),now)
        if not table:return []
        p=o["player_position"]
        ref=[p[k] for k in ("x","y","z")]
        return [[round(table[k][i]-ref[(i-1)%3],3) for i in range(1,7)] for k in range(1,len(table)+1)]
    return extract


def compact(row):
    o=row["obs"]
    v=o.get("hit_volumes") or {}
    hv=v or o.get("hurt_pose") or {}
    q=o.get("hit_forecast") or {}
    p=[o["player_position"][k] for k in ("x","y","z")]
    t=o["target_position"]
    at=row["observed_at"]
    a=[t["x"]-p[0],t["z"]-p[2]]
    y=math.atan2(a[1],a[0])-math.radians(o.get("bearing_deg",0))
    body=[]
    for s in v.get("shapes",[]):
        if s[11] not in (1,2,3,4):
            continue
        item=translated(s,p)+[s[7],s[8],s[9],s[11]]
        if len(s)>=18:
            item.extend(round(x,3) for x in s[12:18])
        body.append(item)
    fields=[]
    for e in o.get("ground_events") or []:
        if o.get("ground_uid")==o.get("target_unique_index"):
            fields.append(point([e["x"],e["y"],e["z"]],p)+[e["radius"],round(e["at"]-at,3),e["id"],bool(e.get("uncertain_y"))])
    if o.get("rail_point") and o.get("rail_point_source") in ("beam","warning"):
        r=o["rail_point"]
        fields.append(point([r[k] for k in ("x","y","z")],p)+[6.5,None,19])
    cmd=row.get("intent") or {}
    info={k:round(q[k],4) if isinstance(q[k],float) else q[k] for k in
          ("state","gap","closest","part","request","eta","entry","danger_index","danger_part","tracks",
           "source","complete","age","horizon","impact_angle","flank","danger_set") if k in q}
    for label in ("walk","roll"):
        route=q.get(label)
        if route:
            info[label]=[route["sector"],round(route["speed"],2),
                         [round(item[1],3) for item in route["routes"]],route.get("clear",False)]
    ray=o.get("beam_risk") or {}
    signal=o.get("gs_flags") or {}
    protection=[name for k,name in (("hyper","肩撞等霸体"),("guard","格挡"),("tech_window","精防窗"))
                if signal.get(k)]
    if signal.get("no_hit_timer",0)>0:protection.append("无敌计时")
    if not protection and signal.get("super"):protection.append("仅抗打断")
    result=dict(t=round(row["elapsed"],3),line=row["line"],clip=[o.get("motion_bank_id"),o.get("motion_id"),
                round(o.get("action_frame",0),1)],hunter=short(o.get("hunter_action_name")),
                move=short(o.get("action_name")),health=round(o["health"],2),request=cmd.get("action"),
                direction=cmd.get("direction"),angle=round(y,6),choice=o.get("hit_route"),
                target=[round(x,2) for x in a],hero=[translated(h,p)+[h[7]] for h in hv.get("hunter",[])],
                pose=hv.get("hunter_source"),body=body,fields=fields,info=info,
                guard=o.get("just_guard_action") is True and short(o.get("hunter_action_name")) in ("cGuardReaction_Tech","cGuardReaction_TechMiddle"),
                curve=q.get("motion",{}).get("id"))
    if signal:result["flags"]=protection
    if o.get("gs_plan"):result["plan"]=o["gs_plan"].get("choice")
    if ray:
        result["beams"]=[translated(s,p) for s in ray.get("shapes",[])]
        result["beam_source"]=ray.get("source")
    return result


def build(path,offset=None,project=None):
    contacts={}
    for r in receipts(samples(path)):
        o=r.row["obs"]
        e=r.event
        p=[o["player_position"][k] for k in ("x","y","z")]
        a=e.get("attack")
        b=e.get("hunter")
        contacts.setdefault(r.row["line"],[]).append(dict(request=e.get("request"),slot=e.get("index"),part=e.get("part"),
            response=r.response,loss=round(r.loss,1) if r.loss is not None else None,type=kind(e),
            protected=[name for k,name in (("hyper","霸体"),("guard","格挡"),("tech_window","精防窗"))
                       if e.get("flags",{}).get(k)],
            pos=point(e["position"],p) if e.get("position") else None,
            attack=translated(a,p) if a and a[7] in (1,2,3,4) else None,
            hero=translated(b,p) if b and b[7] in (1,2,3,4) else None))
    records=[]
    previous=None
    for r in samples(path):
        if r["line"] not in contacts and (not valid(r) or r["phase"]!="hunt"):
            previous=None
            continue
        o=r["obs"]
        if not o.get("target_position") or not o.get("player_position"):
            continue
        if not (o.get("hit_volumes") or o.get("ground_events") or o.get("rail_point") or o.get("beam_risk")
                or o.get("gs_plan") or o.get("gs_response") or r["line"] in contacts):
            continue
        frame=compact(r)
        if project and o.get("hit_forecast",{}).get("motion") and o.get("hit_volumes"):
            frame["projection"]=project(o,r["observed_at"])
        frame["contact"]=contacts.get(r["line"],[])
        same=previous and key(previous)==key(r) and 0<r["elapsed"]-previous["elapsed"]<.52
        if not same or r["elapsed"]-records[-1]["frames"][0]["t"]>9:
            records.append(dict(frames=[]))
        frames=records[-1]["frames"]
        frames.append(frame)
        previous=r
    for rec in records:
        items=rec["frames"]
        req=Counter(s[7] for f in items for s in f["body"])
        ev=[c for f in items for c in f["contact"]]
        names=[LABELS.get(n,f"请求 {n}") for n,_ in req.most_common(2)]
        if not names:
            names=[ev[0]["type"] if ev else "近炮" if any(e[5]==19 for f in items for e in f["fields"])
                   else "雷炮" if any(f.get("beam_source") for f in items)
                   else "地面雷暴" if any(f["fields"] for f in items) else "连段防御"]
        rec["title"]=" · ".join(names)
        rec["loss"]=max((c["loss"] or 0 for c in ev),default=0)
        rec["perfect"]=sum(c["response"]=="精防动作" for c in ev)
        rec["t"]=items[0]["t"]
    if not records:
        raise ValueError("no recorded geometry")
    # Prefer an actual body contact with a precision guard. The record
    # position is selected from the trace and never inferred from the video.
    start=next(((i,j) for i,r in enumerate(records) for j,f in enumerate(r["frames"])
                if f["body"] and any(c["response"]=="精防动作" and c["slot"] is not None for c in f["contact"])),(0,0))
    return dict(run=path.stem,offset=offset,records=records,start=start)


def render(data,template=None):
    source=template or (HERE/"hit_replay.html").read_text(encoding="utf8")
    if source.count("/*__COLLISIONS__*/")!=1:
        raise ValueError("unexpected template")
    raw=json.dumps(data,ensure_ascii=False,separators=(",",":"),allow_nan=False).replace("<","\\u003c")
    return source.replace("/*__COLLISIONS__*/",raw)


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("log",type=Path)
    p.add_argument("--media",type=Path)
    p.add_argument("--motion",action="store_true",help="Project the selected slot using the local Lua model (requires lupa)")
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    if a.out.resolve() in (a.log.resolve(),(HERE/"hit_replay.html").resolve()) or a.out.suffix.lower()!=".html":
        p.error("provide a new HTML destination")
    off=None
    if a.media:
        meta=json.loads(a.media.read_bytes())
        if meta.get("trace")!=a.log.name:
            p.error("media does not belong to this trace")
        off=meta["start_offset"]
    data=build(a.log,off,projection_loader() if a.motion else None)
    a.out.write_text(render(data),encoding="utf8")
    print(len(data["records"]),sum(len(r["frames"]) for r in data["records"]),a.out.stat().st_size)
