"""Matched full and on-demand Lua forecasts on archived game geometry."""
from pathlib import Path
from statistics import median, mean
from time import perf_counter_ns
from collections import Counter
import argparse

if __package__:
    from .replay_volumes import RUN
    from .replay_rey import replay
else:
    from replay_volumes import RUN
    from replay_rey import replay

BOTH = """
local F=require("orange.hit_forecast")
local P=require("orange.hit_preview")
function timerun(f,o,t,lean,walk,roll)
    local q=F.predict(f,o,t,P.hint(o,t),lean)
    if lean and walk then F.route(q,"walk") end
    if lean and roll then F.route(q,"roll") end
    return q
end
"""
CORE = ("entry","eta","gap","lower","state","danger_index","danger_part","danger_set","complete",
        "stay","continue","flank","impact_angle","advance_clear","advance_gap","motion_id","closest")


def freeze(x):
    if not hasattr(x,"items"):
        return x
    return tuple(sorted((str(k),freeze(v)) for k,v in x.items()))


def summary(z):
    z=sorted(z)
    return [round(v/1e6,4) for v in (mean(z),median(z),z[int(len(z)*.95)],z[int(len(z)*.99)])]


def measure(path, repeats=2):
    costs = {False: [],True: []}
    commands = {}
    changes = []
    counts = Counter()
    for lean in (False,True):
        runner = timer = frame = None
        n = 0

        def prep(lua,o,t):
            nonlocal runner, timer, frame
            if runner is None:
                lua.execute(RUN + BOTH)
                runner, timer = lua.globals().replay, lua.globals().timerun
            frame=None
            if o.hit_volumes and o.hit_volumes.version == 1 and o.hit_forecast and o.hit_volumes.hunter:
                pair=runner(o,t,lean)
                if pair and pair[0]:
                    frame=pair[1]

        def record(r,i,w,o):
            nonlocal n
            n+=1
            control=(freeze(i),w)
            if not lean:
                commands[n]=control
                return
            if control!=commands[n]:
                changes.append((n,commands[n],control))
            if not frame:
                return
            q=o.hit_forecast
            walk,roll=q.walk is not None,q.roll is not None
            counts["frames"]+=1
            counts["live_walk"]+=walk
            counts["live_roll"]+=roll
            # Use the same decoded shapes and the exact routes requested by
            # the controller. Lua table conversion and Python I/O are untimed.
            t=r["observed_at"]
            for cycle in range(repeats):
                for mode in ((True,False) if (n+cycle)%2 else (False,True)):
                    before=perf_counter_ns()
                    result=timer(frame,o,t,mode,walk,roll)
                    costs[mode].append(perf_counter_ns()-before)
                    if mode:continue
                    if not cycle:
                        counts["full_walk"]+=result.walk is not None
                        counts["full_roll"]+=result.roll is not None
                    if any(q[field]!=result[field] for field in CORE):
                        raise AssertionError(f"primary forecast differs at {n}")
                    for label in ("walk","roll"):
                        if q[label] and any(q[label][k]!=result[label][k] for k in ("sector","margin","clear")):
                            raise AssertionError(f"{label} differs at {n}")
        replay(path,[],observe=record,prepare=prep)
    if not costs[False]:
        raise ValueError("No archived hit volumes. Use a full trace.")
    if len(commands)!=n:
        raise AssertionError("input trace changed between passes")
    print(path.name, len(commands), "decisions", dict(counts), flush=True)
    print("forecast ms (mean, p50, p95, p99)",summary(costs[False]),"->",summary(costs[True]))
    print("command differences",len(changes))
    if changes:
        raise AssertionError(str(changes[:2]))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("trace",type=Path)
    p.add_argument("--repeats",default=2,type=int,choices=range(1,11))
    opts=p.parse_args()
    measure(opts.trace,opts.repeats)
