"""Compare recorded combat, response timings and mounted pursuit in quest 600100."""
import argparse
from collections import Counter
import math
from pathlib import Path
from statistics import median
if __package__:
    from .roll_review import samples,valid,continuous,short
    from .decision_review import audit
else:
    from roll_review import samples,valid,continuous,short
    from decision_review import audit


def norm(sec):
    return f"{int(sec//60)} 分 {sec%60:05.2f} 秒"


def ride_series(rows):
    # Travel logging beyond 85 m is sparse. Require the same target
    # and a live foreground actor. Never connect a loading screen.
    rides=[]
    for i,r in enumerate(rows):
        if r.get("dispatch")!="sent" or (r.get("intent") or {}).get("action")!="rescue_mount":continue
        o=r.get("obs") or {}
        uid=o.get("target_unique_index")
        interval=[]
        for q in rows[i+1:]:
            z=q.get("obs") or {}
            if not valid(q) or z.get("target_unique_index")!=uid or z["health"]<=0 or (
                    q.get("session"),q.get("boot"))!=(r.get("session"),r.get("boot")):break
            if not interval:
                if q["elapsed"]-r["elapsed"]>5:break
                if z.get("mounted") is not True:continue
            if z.get("mounted") is not True or (interval and q["elapsed"]-interval[-1]["elapsed"]>1.5):break
            if interval and q["elapsed"]-interval[0]["elapsed"]>10:break
            if short(z.get("action_name")) in {"cGlide","cDyingGlide","cGlideHightFlappingNavi","cGlideHightNavi"}:break
            if isinstance(z.get("distance"),(float,int)):interval.append(q)
        if len(interval)<3 or interval[-1]["elapsed"]-interval[0]["elapsed"]<.4:continue
        peak=max(x["obs"]["distance"] for x in interval)
        retreat=0
        for a,b in zip(interval,interval[1:]):
            u,v=a["obs"],b["obs"]
            left,right,target=u.get("player_position"),v.get("player_position"),u.get("target_position")
            if not (left and right and target):continue
            def gap(p):return math.hypot(target["x"]-p["x"],target["z"]-p["z"])
            shift=gap(right)-gap(left)
            if shift>0:retreat+=shift
        rides.append((r["elapsed"],peak,retreat,interval[-1]["elapsed"]-interval[0]["elapsed"]))
    return rides


def metrics(path):
    rows=list(samples(path))
    summary=audit(rows)
    if not summary:raise ValueError("No reliable encounter in "+str(path))
    good=[r for r in rows if valid(r)]
    final=rows[-1]
    result=final.get("result_info") or {}
    seconds=result.get("clear_time_ms",0)/1000
    if not seconds:raise ValueError("No official quest duration")
    minute=seconds/60
    controls=Counter()
    attacks=set()
    drop=total=0
    deaths=[]
    for index,r in enumerate(rows):
        o=r.get("obs") or {}
        a=r.get("intent") or {}
        if index:
            earlier=rows[index-1]
            p=earlier.get("obs") or {}
            if (p.get("health") or 0)>0 and o.get("health")==0:
                deaths.append((r["elapsed"],r.get("foreground")))
            if continuous(earlier,r):
                delta=p["health"]-o["health"]
                if delta>=10:drop+=1;total+=delta
        if r.get("foreground") and r.get("dispatch")=="sent" and valid(r):
            controls[a.get("action")]+=1
            if a.get("storm_guard"):controls["storm"]+=1
            if a.get("sustain") or r.get("detail","").startswith("sustain charge"):controls["sustain"]+=1
            if a.get("offset_follow"):controls["follow"]+=1
        ret=o.get("storm_result") or {}
        if ret:controls["storm_"+str(ret.get("result"))]+=1
        if o.get("finisher_result") and o["finisher_result"]["state"] in ("contact","reaction"):
            controls[o["finisher_result"]["kind"]+"_"+o["finisher_result"]["state"]]+=1
        response=o.get("offset_response") or {}
        if (response.get("proof") and short(o.get("action_name")) in ("cDamageParry","cDamageParryFly")
                and isinstance(response.get("age"),(int,float)) and isinstance(r.get("observed_at"),(int,float))):
            # A single long stagger can exceed four seconds. Join it to
            # the actual offset request instead of splitting on duration.
            attacks.add((r.get("session"),r.get("boot"),o.get("target_unique_index"),
                         round(r["observed_at"]-response["age"],3)))
    hits=sum(q[1] for q in summary["ts"])
    damage=sum(q[2] for q in summary["ts"])
    rides=ride_series(rows)
    elapsed=summary["coverage"]
    def per(k):return f"{controls[k]} / {controls[k]/minute:.2f}"
    def stat(i):
        v=[s[i] for s in rides]
        return f"{median(v):.1f} / {max(v):.1f}" if v else "—"
    result_name={"success":"成功","failed":"失败"}.get(final.get("outcome"),"未知")
    return {"日志":path.stem[-6:],"结算":result_name,"游戏用时":norm(seconds),
        "体力归零次数（含后台）":str(len(deaths)),
        "累计可配对命中 / 伤害":f"{hits} / {damage:,.1f}",
        "每分钟主猎人伤害":f"{damage/minute:,.1f}",
        "普通进攻总数 / 每分钟":per("attack"),"回避总数 / 每分钟":per("dodge"),
        "格挡总数 / 每分钟":per("guard"),"肩撞总数 / 每分钟":per("tackle"),
        "相杀申请 / 确认怪物硬直 / 追击按键":f"{controls['offset']} / {len(attacks)} / {controls['follow']}",
        "落雷格挡申请 / 精防回读":f"{controls['storm']} / {controls['storm_perfect']}",
        "前台明显掉血总数 / 每分钟":f"{drop} / {drop/minute:.2f}",
        "每分钟明显掉血量":f"{total/minute:.1f}",
        "近战到场后可比时间":f"{elapsed:.1f} s",
        "骑乘及上下鸟占比":f"{summary['mix']['骑乘/上下鸟']/elapsed:.1%}" if elapsed else "—",
        "连续未见命中最长":f"{summary['periods'][0]['duration']:.2f} s" if summary["periods"] else "—",
        "确认救援上鸟段数":str(len(rides)),
        "救援后最远根距中位 / 最大（米）":stat(1),
        "骑手向外移动累计中位 / 最大（米）":stat(2),
        "剥取请求 / 动作段":f"{(final.get('loot') or {}).get('carve_requests',0)} / {(final.get('loot') or {}).get('carve_animations',0)}",
        "目标最后可见体力":f"{good[-1]['obs'].get('target_hp',0):,.1f}"}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    results=[metrics(p)for p in parser.parse_args().logs]
    print("# 历战王煌雷龙 · 战斗节奏与骑乘距离\n")
    print("以游戏结算时间为分母，含赶路、力尽和复归。进攻与防守只计前台已派发指令。"
          "回避含取消后摇与飞扑，不能全部当成无效翻滚。明显掉血取同一目标前台间隔 ≤0.65 秒的相邻样本净降至少 10 点，"
          "会漏掉后台或读数中断时的受击。体力归零则单列所有可见变化。")
    print("\n| 指标 | "+" | ".join(x["日志"]for x in results)+" |")
    print("| --- |"+" ---: |"*len(results))
    for k in list(results[0])[1:]:print("| "+k+" | "+" | ".join(x[k]for x in results)+" |")
    print("\n命中统计自首次地面进入 16 米起，使用同一目标前后命中计数和伤害均增加的记录。任务结束时目标读数可能早于最后一刀消失。"
          "骑乘占比使用连续可比的动作时间。救援统计从召唤后确认骑乘开始，最多跟踪 10 秒，换区、断档或下鸟即停止。"
          "每一步暂时固定怪物的上一位置，计算骑手主动增加的水平距离，累计正向增量。")


if __name__=="__main__":main()
