"""Build the human-readable Great Sword routes and training receipts."""
from pathlib import Path
import argparse
import gzip
import json
if __package__:
    from .native.build_policy_timing import native_windows, ROUTES
else:
    from native.build_policy_timing import native_windows, ROUTES

HERE=Path(__file__).resolve().parent
TRAIN=("20261212-212124-e8a7e9","20261212-212516-7cf394","20261212-212751-8f83f3")
LABEL={"WP00_WAIT":"待机","WP00_STEP_JUMP":"蹬墙","WP00_SLIDING_CHARGE":"滑行蓄力",
       "WP00_DOWN_TO_ATTACK":"倒地起身","WP00_CLIMBING_STEPS":"跨越台阶","WP00_QUAKE":"震动",
       "WP00_CHARGE":"普通蓄力","WP00_STORNG_CHARGE":"强蓄力","WP00_SPIRIT_CHARGE":"真蓄力",
       "WP00_TACKLE":"肩撞","WP00_STRONG_TACKLE":"强肩撞","WP00_SLASH_HIT":"抵消成立",
       "WP00_CLOSE_MOVE":"抵消后的追击移动","WP00_SIDE_SLASH_FROM_STRONG":"强蓄后横扫"}
BUTTON={"ATTACK_00":"左键","ATTACK_01":"右键","DODGE":"空格","ATTACK_SP":"R",
        "ATTACK_SP_B":"左 Shift","AIM":"左 Alt"}
TYPE={"ON":"按住","RELEASE":"松开","LAGGED":"点按","REPEAT_HIT":"连续按"}
ACT={"guard":"按住 R","tackle":"蓄力中右键","secondary":"右键","attack":"左键","charge":"按住左键",
     "dodge":"空格","approach":"前移"}
CLIPS=(3,4,60,61,62,63,120,122,125,127,129,131,211,212,213,214,216,217,218,219,221,237,248,
       279,280,281,282,302,319,321,322,325,326,327,335,341,342,344,345,346,474,476,477,479,480,
       482,483,484,532,533,534,535,536,537,538,539,540,541,547)
KEYS={"dodge":"回避","guard":"防御","tackle":"肩撞","strong_tackle":"强肩撞","step":"踏步",
      "leap":"飞身横扫","strong":"强蓄","spirit":"真蓄","side":"横扫","strong_side":"强横扫",
      "focus_strike":"集中","offset":"相杀蓄力","sheathe":"收刀","strike":"横拍","close":"追击移动",
      "cross":"追击十字","finish":"集中终结"}


def title(g,key):
    return LABEL.get(key) or g["guide_names"].get(key,{}).get("zh_CN") or key.replace("WP00_","")


def command(r):
    values=[TYPE[m]+BUTTON[k] for k,m in r["buttons"]]
    out=(" 或 " if r["combiner"]=="OR" else " + ").join(values) or "条件触发"
    if r["left_stick"]!="INVALID":
        out+=" + "+{"DOWN":"后方向","EITHER":"方向"}[r["left_stick"]]
    return out


def read_frames(run):
    with gzip.open(run/"frames.jsonl.gz") as stream:
        rows=[json.loads(s) for s in stream]
    if not rows or not all(r.get("in_training") and r.get("weapon_type")==0 for r in rows):
        raise ValueError("training scene or weapon mismatch")
    if not all(a["tick"]<b["tick"] and a["t"]<b["t"] for a,b in zip(rows,rows[1:])):
        raise ValueError("training telemetry out of order")
    return rows


def state(o):
    return (o["base_action"].split(".")[-1],o.get("motion_bank_id"),o.get("motion_id"))


def desc(q):
    name,bank,i=state(q)
    return f"{name} {bank}/{i}"


def compare_bits(motions, frames):
    totals=dict(frames=0,compared=0,positive=0,errors=0)
    routes=("guard","dodge","sheathe","strong","spirit","offset","tackle","strong_tackle","leap","focus_strike")
    for row in frames:
        if row.get("motion_bank_id")!=20:continue
        clip=motions[row["motion_id"]]
        channels={p["field"]:p["keys"] for t in clip["embedded_control"]
                  if t["track"].endswith("Wp00Cancel") for p in t["fields"]}
        totals["frames"]+=1
        for name in routes:
            item=row["gs_tracks"][name+"_bits"]
            for t,field in zip(("pre","open"),ROUTES[name]):
                state=False
                for k in channels.get(field,()):
                    if k[0] <= round(row["motion_frame"])-1:state=bool(int(k[2]) & 1)
                totals["compared"]+=1
                totals["positive"]+=int(item[t])
                totals["errors"]+=int(state!=item[t])
    return totals


def trials(run):
    frames=read_frames(run)
    actions=json.loads((run/"inputs.json").read_bytes())
    opened=None
    for entry in actions:
        if entry["event"]=="start":
            opened=entry["trial"]
            commands=[]
            missed=False
        elif entry.get("trial")==opened and opened is not None:
            if entry["event"]=="input":
                commands.append(entry)
            if entry["event"]=="source_frame_not_observed":
                missed=True
            if entry["event"]!="end":continue
            evidence=[]
            for j,item in enumerate(commands):
                source=item["before"]
                limit=commands[j+1]["before"]["tick"] if j+1<len(commands) else entry["before"]["tick"]
                first=next((r for r in frames if source["tick"]<r["tick"]<=limit and state(r)[0]!=state(source)[0]),None)
                step=ACT.get(item["action"],item["action"])
                if item.get("direction"):step+=" "+item["direction"]
                dt=round((first["t"]-source["t"])*1000) if first else None
                evidence.append(dict(source=desc(source),frame=round(source["motion_frame"],2),key=step,
                     duration=item["duration"],input_tick=source["tick"],next=desc(first) if first else None,
                     first_frame=round(first["motion_frame"],2) if first else None,
                     action_tick=first["tick"] if first else None,delay_ms=dt))
            yield dict(session=run.name,trial=opened,missing_source=missed,inputs=evidence)
            opened=None


def build():
    g=json.loads((HERE/"native/great_sword.json").read_bytes())
    m=json.loads((HERE/"native/motion.json").read_bytes())
    motions={c["id"]:c for b in m["banks"] if b["id"]==20 for c in b["motions"]}
    guide=g["authored_routes"]
    if sorted(r["row"] for r in guide)!=list(range(len(guide))):
        raise ValueError("unexpected guide rows")
    live=[row for name in TRAIN for row in trials(HERE/"runs"/name)]
    stats=compare_bits(motions,read_frames(HERE/"runs"/TRAIN[-1]))
    report=["# 大剑输入、衔接和取消全表","",
        "常用路线见[实战选择](大剑连段与攻防.md)。本表依据本机操作指南、20 号动作库和三组训练场采样生成。",
        "","## 实机键鼠验证","",
        "表内只列一组试验的第二次及后续按键。下一动作是下一条按键之前首次发生变化的动作，略过同动作的片段切换。"
        "它可能是中转动作。时差取游戏采样时钟，不能当作与怪物接触时的防御成功率。训练名中的方向以实际读取的片段为准。","",
        "| 训练 / 用例 | 当前动作 | 输入帧 | 按键 / 持续秒 | 首次变化 | 首帧 | 毫秒 | 输入 → 回读 tick |",
        "|---|---|---:|---|---|---:|---:|---|"]
    for row in live:
        name=row["session"][-6:]+" / "+row["trial"]
        for e in row["inputs"][1:]:
            report.append(f"| {name} | {e['source']} | {e['frame']:.1f} | {e['key']} / {e['duration']:.2f} | "
                          f"{e['next'] or '未确认'} | {e['first_frame'] or '—'} | {e['delay_ms'] or '—'} | "
                          f"{e['input_tick']} → {e['action_tick'] or '—'} |")
        if row["missing_source"]:
            report.append(f"| {name} | 未进入指定源动作 | — | 未派发后续键 | — | — | — | — |")
    report += ["","## 原生动作窗口","",
        f"训练 8f83f3 中有 {stats['frames']} 帧可逐位复核。总计 {stats['compared']} 个开放与预输入位，"
        f"其中 {stats['positive']} 项为真，{stats['errors']} 项与解码不一致。详见[实时窗口核查](native/大剑实时窗口.md)。","",
        "每格按“预输入首键 / 切换首键 / 关或末键”记录。没有独立预输入键时前两项相同。"
        "最后一项是明确的关闭键或轨道最后一个键。结束值仍为真的轨道可以延续到后续片段切换，需检查实时位。单键不表示只开放一帧。"
        "存在覆盖轨道或缺少明确字段时留空。大剑专用位和通用释放状态要分开。","",
        "相同数字必须同时匹配动作库和动作名。20/237 的肩撞位不能直接映射成右键。20/281 的覆盖轨道和 20/218 不可混用。","",
        "| 20 号库片段 | 防御 | 回避 | 肩撞 | 强肩撞 | 踏步 | 进攻及其他衔接 |","|---:|---|---|---|---|---|---|"]
    controls={}
    def cell(v):
        return " / ".join(f"{x:g}" for x in v) if v else "—"
    for i in CLIPS:
        if i not in motions:continue
        w=native_windows(motions[i])
        controls[i]=w
        core=" | ".join(cell(w.get(k)) for k in list(KEYS)[:5])
        rest="，".join(KEYS[k]+" "+cell(w[k]) for k in list(KEYS)[5:] if k in w)
        report.append(f"| {i} | {core} | {rest or '—'} |")
    report += ["",f"## 游戏指南中的 {len(guide)} 条转换","",
        "点按、按住、松开分别对应指南中的 LAGGED、ON、RELEASE。点按存在识别延迟。R 也可由默认鼠标侧键触发。"
        "集中模式的 Shift、常规移动的 Shift 和特定招式的组合键不能互换。条件触发包含怪物接触等外部条件。列表保留重复按键和引擎分支。"
        "这些是指南允许的输入关系，只有其中一部分已经在机器人实战中实现。","",
        "| 原行号 | 从 | 到 | 默认输入 | 条件 |","|---:|---|---|---|---|"]
    for r in guide:
        conditions=[]
        if r["charge_state"]!="INVALID":conditions.append(title(g,r["charge_state"]))
        if r["before_charge"]:conditions.append("蓄力前")
        if r["program_call"]:conditions.append("程序分支")
        report.append(f"| {r['row']} | {title(g,r['from'])} | {title(g,r['to'])} | {command(r)} | {'、'.join(conditions) or '—'} |")
    report += ["","原始表可查 [great_sword.json](native/great_sword.json) 和 [motion.json](native/motion.json)。"
               "训练原始数据位于以下目录。",""]
    report.extend(f"* [{s}](runs/{s}/inputs.json)" for s in TRAIN)
    return "\n".join(report)+"\n",dict(trials=live,windows=controls,guide_rows=len(guide),check=stats)


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--check",action="store_true")
    p.add_argument("--sessions",nargs="+",help="Training folders under calibration/runs, with the bit-index check last")
    a=p.parse_args()
    if a.sessions:TRAIN=tuple(a.sessions)
    md,doc=build()
    outputs={HERE/"大剑输入与取消全表.md":md,HERE/"gs_verified_routes.json":json.dumps(doc,ensure_ascii=False,indent=2)+"\n"}
    for file,text in outputs.items():
        if a.check:
            if file.read_text(encoding="utf-8")!=text:raise SystemExit(f"out of date {file}")
        else:file.write_text(text,encoding="utf-8")
    print(len(doc["trials"]),len(doc["windows"]),doc["guide_rows"])
