"""Review observed beam contacts independently of the predicted animation."""
import argparse
from collections import deque
import math
from pathlib import Path
from statistics import median

if __package__:
    from .roll_review import continuous,samples,short,valid
else:
    from roll_review import continuous,samples,short,valid


def gap(p,q):
    return math.hypot(p["x"]-q["x"],p["z"]-q["z"])


def audit(rows):
    recent=deque()
    results={}
    current=None
    previous=None
    for row in rows:
        o=row.get("obs") or {}
        t=row.get("observed_at")
        link=previous and continuous(previous,row)
        if not link:
            recent.clear()
            current=None
        if not isinstance(t,(int,float)):
            previous=None
            continue
        while recent and recent[0][0]<t-1:recent.popleft()
        if valid(row) and row.get("dispatch")=="sent" and (row.get("intent") or {}).get("action") in ("guard","dodge"):
            i=row["intent"]
            recent.append((t,"dive" if i.get("dive") else i["action"],
                           (o.get("rail_escape") or {}).get("source","?"),short(o.get("hunter_action_name"))))
        events=o.get("rail_events") or {}
        b=events.get("beam") or {}
        at=b.get("at")
        if valid(row) and at is not None and b.get("id")==18 and b.get("collision")==13 and 0<=t-at<=.6:
            k=(row.get("boot"),row.get("session"),o["target_unique_index"],at)
            if k not in results:
                results[k]=dict(at=at,time=row["elapsed"]+at-t,line=row["line"],loss=0,
                                initial=bool(link and previous.get("observed_at",t)<=at+.04),
                                complete=False,commands=[])
            current=results[k]
            p,bp=o.get("player_position"),b.get("contact")
            if p and bp and "gap" not in current:
                current.update(gap=gap(p,bp),height=bp["y"]-p["y"],age=t-at,source=b.get("bound","?"))
            if o.get("rail_warning_error") is not None:
                current["error"]=o["rail_warning_error"]
                current["warning_lead"]=at-(events["warning"].get("contact_at") or events["warning"]["at"])
        if current and -.08<=t-current["at"]<=.65:
            current["commands"]=[v for v in recent if -.62<=v[0]-current["at"]<=.3] or current["commands"]
            if link:
                loss=previous["obs"]["health"]-o["health"]
                if loss>=10 or (loss>0 and o["health"]==0):
                    current["loss"]+=loss
                    current.setdefault("first_loss",t-current["at"])
                if t-current["at"]>=.45 and current["initial"]:current["complete"]=True
        previous=row
    return list(results.values())


def section(path):
    data=audit(samples(path))
    contacts=[s for s in data if "gap" in s]
    errors=[s["error"] for s in contacts if "error" in s]
    lines=[f"## {path.stem}","",f"观测到 {len(data)} 次发射，{len(contacts)} 次有地形接触读数。"]
    if errors:
        lines.append(f"预警与发射点均可见 {len(errors)} 次，三维间距中位数 {median(errors):.2f} 米，最大 {max(errors):.2f} 米。")
    lines+=["","| 秒 / 行 | 水平距离 | 高差 | 预警提前量 | 预警误差 | 已派发防御和读数来源 | 同期掉血 |",
            "| --- | ---: | ---: | ---: | ---: | --- | ---: |"]
    for s in data:
        def value(k):return f"{s[k]:.2f}" if k in s else "—"
        cmd="、".join(f"{a} {t-s['at']:+.2f}s {h} / {source}" for t,a,source,h in s["commands"])
        loss=(f"{s['loss']:.1f}（+{s['first_loss']:.2f}s）" if s["loss"] else "未见" if s["complete"] else "缺读")
        lines.append(f"| {s['time']:.2f} / L{s['line']} | {value('gap')} | {value('height')} | {value('warning_lead')} | "
                     f"{value('error')} | {cmd or '—'} | {loss} |")
    return lines


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",type=Path,nargs="+")
    print("# 煌雷龙 · 近身雷炮地形观测\n")
    print("按本场目标、发射体 18、碰撞编号 13 和实际激活时间去重。表中为首次读到接触坐标时猎人与地形点的水平距离和高差，单位米。"
          "预警提前量、派发时差及首次掉血延迟单位为秒。发射后 0.65 秒内相邻样本净降至少 10 HP 或明确力尽才记损失。"
          "时间重合不能判定伤害归属。未见掉血只表示观测覆盖了至少 0.45 秒，不能当成成功翻滚。"
          "geometry 表示该次决策使用了几何估计，warning 和 beam 表示采用预警或实际接触点。")
    for log in parser.parse_args().logs:print("\n"+"\n".join(section(log)))
