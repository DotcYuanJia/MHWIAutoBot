"""Compare two Lua policies against identical, fixed input observations."""
from collections import Counter
import argparse
from pathlib import Path
if __package__:
    from .replay_rey import ROOT,replay
else:
    from replay_rey import ROOT,replay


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
            if o["ride_orbit"]["inward"]<-.7:flags["backwards"]+=1
        if o["rey_chain"] and o["rey_chain"]["response"]:flags["chain"]+=1
        if o["ground_escape"]:flags["current"]+=1
        records[row["elapsed"]]=(a,detail or "",(row["obs"].get("action_name")or"").rsplit(".",1)[-1])
    replay(path,[],root=root,observe=process)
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
    for t,(l,why,m) in left.items():
        r,note,_=right[t]
        if l=="dodge" and r!="dodge":removed[m]+=1
        if l!="dodge" and r=="dodge":added+=1
    lines+=["",f"旧版发回避、新版同一拍未发 {removed.total()} 次。新版在其他采样拍新增回避 {added} 次。"
            "其中包含提前和推迟，按总数比较净变化。",
            "同一拍撤换回避较多的招式有 "+"、".join(f"{key} {n}" for key,n in removed.most_common(7))+"。"]
    return lines


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",type=Path,nargs="+")
    parser.add_argument("--old",type=Path,required=True)
    parser.add_argument("--new",type=Path,default=ROOT)
    a=parser.parse_args()
    for folder in (a.old,a.new):
        if not (folder/"orange"/"combat.lua").is_file():parser.error("Missing policy in "+str(folder))
    print("# 同一场观测下的两版战斗决策\n")
    print(f"旧版目录为 {a.old.name}，新版目录为 {a.new.name}。只重放战斗和追踪层，未向游戏发送输入。"
          "两版均使用原有的怪物出招、猎人动作和命中回读，策略改变后无法推演下一帧的真实画面。"
          "原始实机可以在两条写盘快照之间计算多次，因此离线指令数未必等于原始派发数。"
          "旧观测没有新增的地面放电位置时不会生成虚构数据。")
    for path in a.logs:print("\n"+"\n".join(summary(path,a.old,a.new)))


if __name__=="__main__":main()
