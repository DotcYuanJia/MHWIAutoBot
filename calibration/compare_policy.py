"""Compare two Lua policies against identical, fixed input observations."""
from collections import Counter
import argparse
import hashlib
from pathlib import Path
if __package__:
    from .replay_rey import ROOT,replay
    from .series import independent, HUNTS, GAMEPAD_START, trace
else:
    from replay_rey import ROOT,replay
    from series import independent, HUNTS, GAMEPAD_START, trace


def freeze(value):
    """Include the entire intent, including held duration, steering and button edges."""
    if hasattr(value,"items"):
        return tuple(sorted((str(k),freeze(v)) for k,v in value.items()))
    return value


def command(record):
    """Request IDs associate receipts. An earlier new press renumbers later IDs."""
    return tuple((k,v) for k,v in record[3] or () if k!="request_id")


def compare(left,right):
    if left.keys()!=right.keys():
        raise ValueError("input frame mismatch")
    changes=Counter()
    for line,old in left.items():
        new=right[line]
        if old==new:continue
        if old[0]!=new[0]:changes["action"]+=1
        elif command(old)!=command(new):changes["parameters"]+=1
        elif old[1]!=new[1]:changes["detail"]+=1
        else:changes["id"]+=1
    return changes


def bridge_status(lua,o,t):
    """Expose only observed ground status under the older reader's field name."""
    if o.ground_status is not None and o.ground_diag is None:
        o.ground_diag=o.ground_status


def measure(path,root):
    records={}
    flags=Counter()
    def process(row,i,detail,o):
        a=i["action"] if i else "-"
        if a=="charge" and (i["sustain"] or "sustain charge" in (detail or "")):a="sustain"
        if a=="dodge" and i["dive"]:flags["dive"]+=1
        if a!="-" and o["pressure"]:flags["pressure"]+=1
        if a=="attack" and o["early_draw"]:flags["early_draw"]+=1
        if a=="attack" and o["offset_follow"]:flags["follow"]+=1
        if o["approach_prediction"] and a in ("approach","turn"):flags["lead"]+=1
        if a=="strafe" and o["ride_orbit"]:
            flags["orbit"]+=1
            inward=o["ride_orbit"]["inward"]
            if isinstance(inward,(float,int)) and inward<-.7:flags["backwards"]+=1
        if o["rey_chain"] and o["rey_chain"]["response"]:flags["chain"]+=1
        if o["ground_escape"]:flags["current"]+=1
        records[row["line"]]=(a,detail or "",(row["obs"].get("action_name")or"").rsplit(".",1)[-1],freeze(i))
    replay(path,[],root=root,observe=process,prepare=bridge_status)
    return records,flags


def summary(path,old,new):
    left,old_flags=measure(path,old)
    right,new_flags=measure(path,new)
    if left.keys()!=right.keys():raise ValueError("input frame mismatch")
    a=Counter(v[0] for v in left.values())
    b=Counter(v[0] for v in right.values())
    lines=[f"## {path.name}","",f"两版各读取 {len(left):,} 条相同的观测。","","| 策略输出 | 旧版 | 新版 |","| --- | ---: | ---: |"]
    for label,k in (("普通攻击","attack"),("蓄力起手","charge"),("维持蓄力","sustain"),("抵消上捞","offset"),
                    ("肩撞","tackle"),("格挡","guard"),("回避（含飞扑）","dodge"),("上鸟","mount"),("下鸟","dismount")):
        lines.append(f"| {label} | {a[k]} | {b[k]} |")
    for label,k in (("明确申请飞扑","dive"),("提早拔刀","early_draw"),("接近时修正角度","lead"),
                    ("按连招向侧面切入","chain"),("有范围证据的主动走位或进攻","pressure"),
                    ("围绕目标的骑乘走位","orbit"),("其中方向接近正后退","backwards")):
        lines.append(f"| {label} | {old_flags[k]} | {new_flags[k]} |")
    removed=Counter()
    added=0
    for t,(l,why,m,_) in left.items():
        r,note,_,_=right[t]
        if l=="dodge" and r!="dodge":removed[m]+=1
        if l!="dodge" and r=="dodge":added+=1
    changes=compare(left,right)
    changed=[k for k in left if command(left[k])!=command(right[k])]
    lines+=["",f"类别改变 {changes['action']} 条，仅参数改变 {changes['parameters']} 条，动作不变而说明变化 "
            f"{changes['detail']} 条，仅请求编号不同 {changes['id']} 条。", "",
            f"旧版发回避、新版同一拍未发 {removed.total()} 次。新版在其他采样拍新增回避 {added} 次。"
            "其中包含提前和推迟，按总数比较净变化。"]
    if removed:
        lines.append("同一拍撤换回避较多的招式有 "+"、".join(f"{key} {n}" for key,n in removed.most_common(7))+"。")
    if changed:
        lines+=["","前 5 处差异（原始日志行）",""]
        for k in changed[:5]:
            lines.append(f"- 第 {k} 行，{left[k][2]}，{left[k][0]} → {right[k][0]}（{right[k][1]}）")
    return lines


def fingerprint(root):
    h=hashlib.sha256()
    for path in sorted((root/"orange").rglob("*.lua")):
        h.update(path.relative_to(root).as_posix().encode("utf8")+b"\0")
        h.update(hashlib.sha256(path.read_bytes()).digest())
    return h.hexdigest()[:16]


def matrix(logs, roots, reader=measure):
    independent(logs)
    lines=["# 冻结观测下的结构与策略对照","",
           "按原始日志行对齐。每场分别加载升级前快照、只拆结构的中间快照和启用证据规则的版本。"
           "仅比较相同观测下的战斗层选择。后续画面仍来自原策略。","",
           "| 场次 | 观测 | 拆分后差异 | 策略动作类别变化 | 同动作参数变化 | 仅理由变化 | 仅编号变化 | 预留反制的保持采样（旧 → 新） |",
           "|---|---:|---:|---:|---:|---:|---:|---:|"]
    total=Counter()
    examples=[]
    active={"dodge","guard","tackle","attack","charge","offset","focus_strike","secondary"}
    def add(label,stats):
        lines.append(f"| {label} | {stats['n']} | {stats['split']} | {stats['action']} | "
                     f"{stats['parameters']} | {stats['detail']} | {stats['id']} | {stats['before']} → {stats['after']} |")
    for path in logs:
        key=path.stem[-6:]
        label=HUNTS.index(key)+1 if key in HUNTS else key
        old,split,new=(reader(path,root)[0] for root in roots)
        stats=compare(split,new)
        stats["split"]=sum(compare(old,split).values())
        stats["n"]=len(old)
        stats["before"]=sum(x[1]=="reserve counter for predicted follow-up" for x in split.values())
        stats["after"]=sum(x[1]=="reserve counter for predicted follow-up" for x in new.values())
        add(label,stats)
        total.update(stats)
        for line,a in split.items():
            b=new[line]
            if a[0]!=b[0] and (a[0] in active or b[0] in active):
                examples.append(f"| {label} | {line} | {a[2]} | {a[0]} → {b[0]} | {a[1]} | {b[1]} |")
    add("合计",total)
    lines+=["","类别包含保持、起手、持续按键与释放。按类别、方向和时长等参数、理由、请求编号的顺序归类，每条差异只计一次。"
            "一条新指令可能让后续编号全部顺延。相邻帧可能仍在请求同一刀，采样变化不能当作实际命中或节省的秒数。","",
            "## 涉及进攻和防御输入的类别变化","",
            "| 场次 | 行 | 怪物动作 | 旧 → 新 | 原说明 | 新说明 |","|---|---:|---|---|---|---|",
            *examples,"","三个源码目录的模块内容标识依次为 "+"、".join(f"`{fingerprint(p)}`" for p in roots)+
            "。这里只对 orange 下的 Lua 文件计算哈希，安装标识还包含入口和任务表。"]
    return lines,total


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",type=Path,nargs="*")
    parser.add_argument("--old",type=Path,default=ROOT/"backups"/"fifth-preflight-20261212")
    parser.add_argument("--new",type=Path,default=ROOT)
    parser.add_argument("--split",type=Path,help="只拆分结构的中间快照根目录")
    parser.add_argument("--out",type=Path)
    a=parser.parse_args()
    roots=[a.old,a.split,a.new] if a.split else [a.old,a.new]
    for folder in roots:
        if not (folder/"orange"/"combat.lua").is_file():parser.error("Missing policy in "+str(folder))
    if a.split:
        logs=a.logs or [trace(i) for i in range(GAMEPAD_START,len(HUNTS)+1)]
        lines,counts=matrix(logs,roots)
    else:
        if not a.logs:parser.error("Specify a trace or supply --split")
        counts=Counter()
        lines=["# 同一场观测下的两版战斗决策","",
               f"旧版目录为 {a.old.resolve().name}，新版目录为 {a.new.resolve().name}。只重放战斗和追踪层，未向游戏发送输入。"
               "两版均使用原有的怪物出招、猎人动作和命中回读，策略改变后无法推演下一帧的真实画面。"
               "两条观测之间可能有未写盘的输入。当前放电状态同时提供给旧版读取，缺失的字段不补造。"]
        for path in a.logs:lines.extend(["",*summary(path,a.old,a.new)])
    out="\n".join(lines)+"\n"
    if a.out:a.out.write_text(out,encoding="utf8")
    else:print(out,end="")
    if counts["split"]:
        raise SystemExit("结构迁移出现未解释的输出差异，请检查中间快照。")


if __name__=="__main__":main()
