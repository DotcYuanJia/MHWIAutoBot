"""Compare two fitted Rey path tables on identical recorded decisions."""
from collections import defaultdict
import argparse
from pathlib import Path
from statistics import mean
if __package__:
    from .train_landing import WIDTH,LEADS,pairs,read
else:
    from train_landing import WIDTH,LEADS,pairs,read


def load(path):
    # Parse only the numeric grammar emitted by train_landing.export.
    # A comparison file is data, never an executable Lua module.
    import re
    out={}
    width=None
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        if not line or line.startswith("--") or line=="}":continue
        header=re.fullmatch(r"return \{width=(\d+),",line)
        if header:
            width=int(header[1]);continue
        match=re.fullmatch(r'\["(\w+)/(\d+)/(\d+)/(\d+)/(\d+)"\]=\{(.+)\},',line)
        if not match:raise ValueError(f"unexpected model row {line[:64]}")
        move,b,i,bucket,h,items=match.groups()
        for part in items.split("},"):
            k,value=part.rstrip("}").split("={")
            x,z,n=value.split(",")
            if int(n)<3:continue
            key=((move,int(b),int(i)),int(bucket),int(h),k)
            if key in out:raise ValueError("duplicate model key")
            out[key]=complex(float(x),float(z))
    if width!=WIDTH or not out:raise ValueError("unexpected frame resolution")
    return out


def compare(rows,a,b):
    result=defaultdict(list)
    for h in LEADS:
        for k,_,actual,ordered in pairs(rows,h):
            if not ordered and k[-1]!="root":continue
            if k not in a and k not in b:continue
            group=("普通攻击" if ordered else "俯冲",h)
            result[group].append((abs(actual),abs(actual-a.get(k,0)),abs(actual-b.get(k,0)),int(k in a),int(k in b)))
    return result


def markdown(first,second,sources):
    a,b=load(first),load(second)
    lines=["# 煌雷龙部位落点 · 相同出招时刻对照","",
        f"每个部位与时长单独计数。旧表 {len(a)} 项，新表 {len(b)} 项。对两张表都使用相同的测试帧。"
        "至少一张表有对应轨迹时纳入，缺少预测的一方使用当时的静止点。比较出刀时刻到预计命中时刻的水平位置误差。"
        "俯冲按连续观测，普通攻击按已派发的攻击键。包含命中和未命中，不把位置误差换算为伤害。","",
        "| 记录 | 目标 | 提前秒数 | 共同样本 | 旧表覆盖 | 新表覆盖 | 静止误差 m | 旧表误差 m | 新表误差 m |",
        "|---|---|---:|---:|---:|---:|---:|---:|---:|"]
    for source in sources:
        for (kind,h),data in sorted(compare(read(source),a,b).items()):
            raw,old,new,ca,cb=zip(*data)
            lines.append(f"| {source.stem[-6:]} | {kind} | {h/100:.2f} | {len(data)} | {sum(ca)} | {sum(cb)} | "
                         f"{mean(raw):.2f} | {mean(old):.2f} | {mean(new):.2f} |")
    return "\n".join(lines)+"\n"


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("first",type=Path)
    ap.add_argument("second",type=Path)
    ap.add_argument("logs",nargs="+",type=Path)
    ap.add_argument("--out",type=Path)
    args=ap.parse_args()
    if args.out and args.out.resolve() in {p.resolve()for p in [args.first,args.second,*args.logs]}:
        ap.error("output cannot replace model or recorded log")
    result=markdown(args.first,args.second,args.logs)
    if args.out:args.out.write_text(result,encoding="utf8")
    else:print(result,end="")
