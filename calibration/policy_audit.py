"""Action-level review of the existing model and observed reservations, offline only."""
import argparse
from collections import Counter
from pathlib import Path

if __package__:
    from . import rey_branches as tree
    from .duel_windows import stream, same_hunt
    from .series import ROOT, HUNTS, TRAIN_END, FRONT_END, GAMEPAD_START, trace, independent
    from .fit_front import render as front_table
else:
    import rey_branches as tree
    from duel_windows import stream, same_hunt
    from series import ROOT, HUNTS, TRAIN_END, FRONT_END, GAMEPAD_START, trace, independent
    from fit_front import render as front_table


# Holdouts keep original terminal interruptions. A stagger can change the
# next class even if the initial telegraph was identified correctly.
def events(rows):
    last = family = None
    modes = set()
    for r in rows:
        o = r.get("obs") or {}
        m = (o.get("action_name") or "").replace("+",".").split(".")[-1]
        t = r.get("observed_at")
        who = r.get("session"), r.get("boot"), o.get("target_unique_index"), o.get("target_object_address")
        if not (same_hunt(r) and r.get("phase")=="hunt" and t is not None and m and who[-1]
                and not o.get("mounted") and (o.get("health") or 0)>0 and (o.get("target_hp") or 0)>0
                and (o.get("distance") or 999)<=42):
            last = family = None
            modes.clear()
            continue
        frame = o.get("action_frame") or 0
        if last is None or who!=last[0] or not 0 < t-last[1] <= .42:
            modes.clear()
        elif m!=family or m=="cRailgunMiddle" and last[2]>=140 and frame<40:
            for source, kind in sorted(modes):
                yield source,kind,tree.label(m)
            modes.clear()
        x = o.get("exchange") or {}
        p = o.get("rey_forecast") or {}
        if p.get("source")=="prior" and p.get("family") in ("middle","slam") and p.get("first")=="burst":
            for kind in ("reserve","advice"):
                if x.get(kind)=="short_rail":
                    modes.add((p["family"],kind))
        family,last=m,(who,t,frame)


def scored(table,samples):
    """Compare the conditional tree and its own root on identical cases."""
    c=Counter()
    for x,y,_ in samples:
        root=table.get(x["k"])
        if not root:
            continue
        node=tree.predict(root,x)
        c["n"]+=1
        c["top"]+=node["next"]==y
        c["base"]+=root["next"]==y
        if node["count"]>=12 and node["sources"]>=3 and node["votes"]*10>=node["count"]*7:
            c["high"]+=1
            c["right"]+=node["next"]==y
    return c


def ratio(k,n):
    return f"{k}/{n}（{100*k/n:.1f}%）" if n else "—"


def tab(label,c):
    return (f"| {label} | {c['n']} | {ratio(c['base'],c['n'])} | {ratio(c['top'],c['n'])} | "
            f"{ratio(c['right'],c['high'])} | {ratio(c['high'],c['n'])} |")


def collect(path, include_actions=True):
    samples=list(tree.observations(tree.frames(path)))
    active=Counter(events(stream(path))) if include_actions else Counter()
    return samples,active


def report(paths,extra,corpus):
    independent([*paths,*extra])
    def group(files):
        return [s for p in files for s in corpus[p][0]]
    train=paths[:TRAIN_END]
    table=tree.learn(group(train))
    reference=ROOT/"orange"/"rey_branches.lua"
    if tree.render(table,train).strip()!=reference.read_text(encoding="utf8").strip():
        raise ValueError("重建的历史树与运行版不同，停止对照")
    prior=front_table(group(paths[:FRONT_END]), paths[:FRONT_END])
    if prior.strip()!=(ROOT/"orange"/"front_priors.lua").read_text(encoding="utf8").strip():
        raise ValueError("冲刺先验与指定训练批次不同")
    # Each cross-validation fold excludes one entire original training run.
    loo=Counter()
    for held in train:
        fold=tree.learn(group([p for p in train if p!=held]))
        loo.update(scored(fold,group([held])))
    later=paths[GAMEPAD_START-1:]
    lines=["# 煌雷龙选招的跨场核对","",
           "原始条件树用第 1 至 7 场重建，已与 Lua 文件逐字核对。正面冲刺表另用第 1 至 20 场生成。"
           "同一动作只取约定片段起始帧后 18 帧内的首个样本，按下一动作分类。"
           "中雷炮在同一动作类内重新起手也计一次。缺帧、切后台、换目标和大于 420 毫秒的断点不跨接。","",
           "基线只猜该动作在训练组最常见的后招。高支持要求至少 3 场、12 个片段、首选票数至少 70%。"
           "前两列准确率使用相同的可评分样本，高支持准确率只用筛选后的子集。","",
           "| 批次 | 可评分 | 基线 | 条件树首选 | 高支持首选 | 高支持覆盖 |",
           "|---|---:|---:|---:|---:|---:|",
           tab("1–7 拟合",scored(table,group(train))),
           tab("1–7 每次留一整场",loo),
           tab("8–16 历史",scored(table,group(paths[7:16]))),
           tab("17–20 历史",scored(table,group(paths[16:20]))),
           tab("21–24 历史",scored(table,group(paths[20:24]))),
           tab("25–27 历史",scored(table,group(paths[24:27]))),
           tab("17–27 合计",scored(table,group(later)))]
    for p in extra:
        lines.append(tab(p.stem[-6:]+" 新采样",scored(table,group([p]))))
    lines+=["","## 历史规则实际预留的防御","",
            "按第 17 至 27 场的原始控制器记录统计。只在出招时已出现预留标记的片段里，核对下一动作。"
            "同一动作的连续帧去重。该统计无法说明取消预留后会打出多少伤害。","",
            "| 片段 | 预留或提示 | 下一招为近身放电 | 下一招为中雷炮 | 其他 |",
            "|---|---|---:|---:|---:|"]
    for label,files in [("17–27",later),*((p.stem[-6:],[p]) for p in extra)]:
        totals=sum((corpus[p][1] for p in files),Counter())
        for k,cn in (("middle","中雷炮"),("slam","砸翼")):
            for kind,desc in (("reserve","提前留防"),("advice","仅提示")):
                total=sum(v for (a,b,_),v in totals.items() if (a,b)==(k,kind))
                if not total:continue
                hit=totals[k,kind,"burst"]
                other=totals[k,kind,"middle"]
                lines.append(f"| {label} {cn} | {desc} | {ratio(hit,total)} | {other} | {total-hit-other} |")
    lines+=["","## 分场敏感性","",
            "| 日志尾号 | 可评分 | 基线 | 条件树首选 | 高支持首选 | 高支持覆盖 |",
            "|---|---:|---:|---:|---:|---:|"]
    for p in later:
        lines.append(tab(p.stem[-6:],scored(table,group([p]))))
    grouped=[scored(table,group([p])) for p in later]
    deltas=[100*(q["top"]-q["base"])/q["n"] for q in grouped if q["n"]]
    if deltas:
        lines+=["",f"按场次独立比较，{len(deltas)} 场中有 {sum(x>0 for x in deltas)} 场的首选准确率高于基线。"
                f"各场差值从 {min(deltas):+.1f} 到 {max(deltas):+.1f} 个百分点。"]
    lines+=["","## 第 17 至 27 场的动作族","",
            "按相同动作的同一时间点比较，只观察可评分片段。零覆盖表示没有候选达到支持门槛。","",
            "| 动作族 | 可评分 | 基线 | 条件树首选 | 高支持首选 | 高支持覆盖 |",
            "|---|---:|---:|---:|---:|---:|"]
    observed=group(later)
    for family in sorted(table):
        counts=scored(table,[s for s in observed if s[0]["k"]==family])
        if counts["n"]:
            lines.append(tab(f"`{family}`",counts))
    lines+=["","第 16 场只取续跑段，第 19 场中断，均仅统计连续可判定的动作。完整通关成绩单独按游戏结算核对。"
            "各版本的猎人策略、站位和任务经过不同。历史记录已参与调参，同场动作相关，不能把样本数当作独立试验数。"
            "第 28 场起的追加记录使用同一预测表，各场固定的猎人策略可能不同。第 29 场调整了集中贯穿斩。"
            "单场表现仍不能证明跨怪物或跨装备泛化。","",
            "原始批次顺序记录在 [series.py](series.py)。[重建代码](policy_audit.py) · [训练规则](rey_branches.py) · [运行时证据检查](../orange/policy/evidence.lua)"]
    return "\n".join(lines)+"\n"


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--runs",type=Path,default=ROOT/"runs")
    ap.add_argument("--extra",type=Path,nargs="*",default=[])
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    paths=[trace(n,args.runs) for n in range(1,len(HUNTS)+1)]
    independent([*paths,*args.extra])
    corpus={p:collect(p,n>=GAMEPAD_START) for n,p in enumerate([*paths,*args.extra],1)}
    doc=report(paths,args.extra,corpus)
    if args.out:args.out.write_text(doc,encoding="utf8")
    else:print(doc,end="")


if __name__=="__main__":
    main()
