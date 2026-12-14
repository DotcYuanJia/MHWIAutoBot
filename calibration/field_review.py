"""Summarize old and new ground movement and speculative follow-ups for 600100.
A changed stick direction is only a request. Use the observed hunter and
monster positions after that request. Outputs contain no game addresses.
"""
from pathlib import Path
from collections import Counter
import argparse
import math
import re

if __package__:
    from .air_rail_review import stamp, identity, sent, action, hunter
    from .duel_windows import same_hunt, stream
    from .fit_floor import cell, bounds
else:
    from air_rail_review import stamp, identity, sent, action, hunter
    from duel_windows import same_hunt, stream
    from fit_floor import cell, bounds


def read_floor(path=None):
    path=path or Path(__file__).resolve().parents[1]/"orange"/"rey_floor.lua"
    rows=re.findall(r"\[(-?\d+)\]=\{([^}]+)\}",path.read_text(encoding="utf8"))
    return {int(k):tuple(float(v) for v in s.split(",")) for k,s in rows}


def score(grid,p):
    value=grid.get(bounds(cell(p["x"],p["z"])))
    if value and abs(value[1]-p["y"])<=2.1:
        return int(value[3])


def horizontal(p,q):
    return math.hypot(p["x"]-q["x"],p["z"]-q["z"])


def movement(event,grid):
    r=event[0]
    o=r["obs"]
    origin=o["player_position"]
    target=o["target_position"]
    q=o["field_route"]
    dest=grid.get(q.get("next"))
    last=event[-1]["obs"]
    p=last["player_position"]
    result=dict(line=r["line"],time=r["elapsed"],mode=q["mode"],score=q.get("score"),
                end_score=score(grid,p),duration=stamp(event[-1])-stamp(r),
                moved=horizontal(p,origin),
                monster_move=horizontal(target,last["target_position"]),
                wall=any("Wall" in hunter(x) for x in event),
                aggro=q.get("lock",False))
    if dest:
        point={"x":dest[0],"z":dest[2]}
        closest=min(horizontal(row["obs"]["player_position"],point) for row in event)
        result["gain"]=horizontal(origin,point)-closest
        result["reached"]=closest<=1.75
    return result


def review(rows,grid):
    orders=[]
    moves=[]
    fronts=[]
    skips=[]
    last=None
    group=None
    pending=None
    last_predict=None
    for r in rows:
        o=r.get("obs") or {}
        if sent(r).get("action")=="quest_skip":
            skips.append((r["line"],sent(r).get("mode"),(r.get("loot") or {}).get("return_timer")))
        good=(same_hunt(r) and r.get("observed_at") is not None and r.get("phase")=="hunt"
              and o.get("player_position") and o.get("target_position") and not o.get("mounted"))
        if last and (not good or identity(last)!=identity(r) or not 0<stamp(r)-stamp(last)<.43):
            if group:moves.append(movement(group,grid))
            pending=last_predict=group=last=None
        if not good:continue
        last=r
        t=stamp(r)
        q=o.get("field_route")
        if group:
            if t-stamp(group[0])<=1.25:
                group.append(r)
            else:
                moves.append(movement(group,grid))
                group=None
        if q and sent(r).get("action") in ("approach","strafe"):
            orders.append(r["line"])
            if not group:group=[r]
        a=o.get("front_read")
        if a:
            ground=t-a["age"]
            if last_predict is None or abs(ground-last_predict)>.01:
                pending=dict(line=r["line"],at=ground,time=r["elapsed"],expected=a["expect"],
                             basis=a["why"],origin=a["from"],commands=[],outcome=None,
                             outcome_name=None)
                fronts.append(pending)
                last_predict=ground
            if a.get("choice") and sent(r).get("from_read"):
                pending["commands"].append((r["line"],a["choice"]))
        if pending and pending["outcome"] is None and action(r)!=pending["origin"]:
            actual=action(r)
            expected=("cStungun",) if pending["expected"]=="jab" else ("cSlashLeftDouble","cSlashRightDouble")
            if t-pending["at"]<=2.28:
                pending["outcome"]=actual in expected
                pending["outcome_name"]=actual
    if group:moves.append(movement(group,grid))
    return dict(orders=len(orders),movements=moves,forecasts=fronts,skips=skips)


def report(result):
    print("路径指令",result["orders"],"个。按最多 1.25 秒的连续同目标片段核对。")
    for e in result["movements"]:
        print(e["line"],e["mode"],"移动",round(e["moved"],2),"米，地面评分",e["score"],"→",e["end_score"],"碰墙",e["wall"])
    outcome=Counter(f["outcome"] for f in result["forecasts"])
    print("预判吻合",outcome[True],"改招",outcome[False],"未确认",outcome[None])
    for f in result["forecasts"]:
        print(f["line"],f["basis"],f["expected"],f["outcome_name"],f["commands"])
    print("结算输入",result["skips"])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log",type=Path)
    report(review(stream(parser.parse_args().log),read_floor()))
