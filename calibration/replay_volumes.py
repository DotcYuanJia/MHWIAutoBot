"""Replay saved world geometry through Lua and measure against later observed endpoints.

Offline only. This compares two forecasts of the same observation. It never
sends keys, synthesizes a guard outcome or changes a recorded hunter pose.
"""
import argparse
from collections import defaultdict, Counter
from pathlib import Path
import math
import statistics
import time
if __package__:
    from .volume_review import receipts, key, kind, samples, percentile, value, valid
else:
    from volume_review import receipts, key, kind, samples, percentile, value, valid


ROOT=Path(__file__).resolve().parents[1]
RUN="""
local F=require("orange.hit_forecast")
local M=require("orange.hit_motion")
local P=require("orange.hit_preview")
function replay(o,now,lean)
    local v=o.hit_volumes
    local old=o.hit_forecast
    local parts=v.hunter
    for _,h in ipairs(parts)do h.disabled=h[8]==0 end
    local f={hunter=parts,hunter_source=v.hunter_source,hunter_diag=v.pose,shapes=v.shapes,
        dt=v.dt,at=v.at,preview=v.preview,root_velocity=v.velocity,active=o.body_attack_shapes or 0,
        forward={x=0,z=1},closest=nil,complete=old.complete,gap=old.gap,part=old.part,
        tracks=old.tracks,continuous=old.continuous}
    for _,s in ipairs(f.shapes) do
        s.kind,s.index,s.activation,s.resource,s.request=s[12],s[9],s[10],s[11],s[8]
        if s.kind>4 then return end
        if #s>=18 then s.v={s[13],s[14],s[15],s[16],s[17],s[18]} end
        if s.index==old.closest then f.closest=s end
    end
    if not f.closest or not f.gap then return end
    local q=F.predict(f,o,now,P.hint(o,now),lean)
    return q,f
end
function projection(f,o,now)
    local m=M.solve(f,o,now)
    if not m then return end
    return function(t)
        if t<=m.limit then return M.project(f,m,t) end
    end
end
"""


def pair_key(row):
    v=row["obs"]["hit_volumes"]
    a=v["shapes"][0]
    return key(row),a[10],a[7],a[9]


def safe_frames(path):
    for r in samples(path):
        o=r.get("obs") or {}
        v=o.get("hit_volumes") or {}
        if not (valid(r) and r.get("phase")=="hunt" and v.get("version")==1
                and v.get("shapes") and o.get("hit_forecast") and r.get("observed_at") is not None):
            continue
        if v.get("hunter_source")=="live" and not o.get("mounted"):
            yield r


def paired_errors(rows,index,project):
    r=rows[index]
    v=r["obs"]["hit_volumes"]
    if v.get("preview") or any(len(s)<18 or s[11]>4 for s in v["shapes"]):
        return
    for b in rows[index+1:index+10]:
        w=b["obs"]["hit_volumes"]
        dt=w["at"]-v["at"]
        if not 0<dt<=.30 or pair_key(b)!=pair_key(r) or b["obs"]["motion_id"]!=r["obs"]["motion_id"]:
            return
        if dt<.06:
            continue
        pred=project(dt)
        if not pred:
            break
        lookup={tuple(s[7:12]):s for s in w["shapes"]}
        linear,curve=[],[]
        for j,s in enumerate(v["shapes"],1):
            terminal=lookup.get(tuple(s[7:12]))
            if not terminal:
                continue
            for k in (0,3):
                dest=terminal[k:k+3]
                linear.append(math.dist([s[n]+s[n+12]*dt for n in range(k,k+3)],dest))
                curve.append(math.dist([pred[j][n+1] for n in range(k,k+3)],dest))
        if curve:
            yield dt,statistics.median(linear),statistics.median(curve)


def offline(path):
    from lupa.lua54 import LuaRuntime
    lua=LuaRuntime()
    lua.globals().project=ROOT.as_posix()
    lua.execute('package.path=project.."/?.lua;"..package.path')
    lua.execute(RUN)
    run=lua.globals().replay
    project=lua.globals().projection
    rows=list(safe_frames(path))
    results={}
    errors=defaultdict(list)
    costs=[]
    for i,r in enumerate(rows):
        o=r["obs"]
        live=lua.table_from(o,recursive=True)
        now=r["observed_at"]
        start=time.perf_counter()
        out=run(live,now)
        costs.append((time.perf_counter()-start)*1000)
        if not out: continue
        q,f=out
        if not q:continue
        results[r["line"]]={k:q[k] for k in ("source","danger_set","danger_activation","danger_index","eta","entry","state","complete")}
        if not q.motion:continue
        proj=project(f,live,now)
        if proj:
            errors[o["motion_id"]].extend(paired_errors(rows,i,proj))
    return results,errors,costs


def compare(events,forecasts):
    data=[]
    for c in events:
        if kind(c.event)!="身体":continue
        old=c.forecasts()+c.forecasts(True)
        new=[]
        for r in c.pre:
            dt=c.event["at"]-r["observed_at"]
            p=forecasts.get(r["line"])
            if not p or not 0<dt<=.4 or p.get("eta") is None or p.get("danger_set")!=c.event.get("request"):continue
            if p["source"]=="active" and p.get("danger_activation")!=c.event["activation"]:continue
            new.append(r)
        old.sort(key=lambda r:r["observed_at"])
        same_old=any(r["obs"]["hit_forecast"]["danger_index"]==c.event["index"] for r in old)
        same_new=any(forecasts[r["line"]]["danger_index"]==c.event["index"] for r in new)
        data.append((c,c.lead(old),c.lead(new),same_old,same_new))
    return data


def report(path):
    results,errors,costs=offline(path)
    data=compare(receipts(samples(path)),results)
    out=[f"# {path.stem} 碰撞轨迹回放", "",
         "离线将已保存的攻击端点送入本地 Lua，再与同一目标、同次激活、同一动作、同一形状索引 60 至 300 毫秒后的真实坐标对照。每对样本先对所有端点误差取中位数，再对样本对取中位数。只选上下身启用且初始速度可读的片段，同一回合内样本对会重叠。", "",
         "| 动作 | 样本对 | 直线误差 m | 动作误差 m | 动作更准占比 |", "|---|---:|---:|---:|---:|"]
    all_pairs=[row for rows in errors.values() for row in rows]
    for label,items in [(f"2/{k}",v) for k,v in sorted(errors.items())]+[("合计",all_pairs)]:
        if items:
            out.append(f"| {label} | {len(items)} | {statistics.median(x[1] for x in items):.3f} | "
                       f"{statistics.median(x[2] for x in items):.3f} | {sum(a>b for _,a,b in items)/len(items):.1%} |")
    out += ["",f"共复算 {len(results)} 行。Lua 回放本机计时中位数 {value(percentile(costs,.5),2)} 毫秒，P95 为 {value(percentile(costs,.95),2)} 毫秒，不含引擎读取、JSON 序列化和输入桥。", "",
            "## 对照已发生的身体接触", "",
            "只在回调之前 400 毫秒查找同一对象、同次激活的轨迹预警或同请求骨骼预警，不使用掉血之后的读数。提前量取决策观测时间。命中同索引指该段预警里至少一次与游戏回调索引相同。", "",
            f"{len(data)} 次身体接触中，原日志有 {sum(x[1] is not None for x in data)} 次预警，{sum(x[3] for x in data)} 次同索引。当前回放有 {sum(x[2] is not None for x in data)} 次预警，{sum(x[4] for x in data)} 次同索引。",
            "", "| 秒 | 请求 / 索引 | 日志提前 ms | 回放提前 ms | 日志同索引 | 回放同索引 |", "|---:|---|---:|---:|---|---|"]
    for c,a,b,u,v in data:
        out.append(f"| {c.elapsed:.2f} | {c.event['request']} / {c.event['index']} | {value(a)} | {value(b)} | "
                   f"{'是' if u else '—'} | {'是' if v else '—'} |")
    out += ["","只复算当时已有的观测，未替换实际猎人的走位和动作。接触之外的预警可能已被成功规避，以上结果不代表无伤率或下一场游戏成绩。",""]
    return "\n".join(out)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    if args.out and args.out.resolve()==args.log.resolve():
        parser.error("output cannot replace the recorded log")
    text=report(args.log)
    if args.out:args.out.write_text(text,encoding="utf8")
    else:print(text)
