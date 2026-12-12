"""Count visible interpreter transitions, keeping action phases distinct from selection rows.

Use only timestamps in the recording. Nothing is injected into a running game.
"""
from dataclasses import dataclass
from pathlib import Path
from collections import Counter,defaultdict
from statistics import median
import json
import argparse
if __package__:
    from .roll_review import samples,short
    from .exchange_review import groups
    from .rey_branches import label
else:
    from roll_review import samples,short
    from exchange_review import groups
    from rey_branches import label

ROOT=Path(__file__).resolve().parent
def mapping(path=ROOT/"native/rey_decisions.json"):
    rows=json.loads(path.read_bytes())["action_routes"]
    return {(x['row'],x['variant']):x for x in rows}


@dataclass(frozen=True)
class Slot:
    runtime:int
    index:int
    row:int
    arg:int
    branch:int
    name:str

    def text(self):
        return f"{self.index}/{self.row} · {self.name} [{self.arg},{self.branch}]"


def identify(o,now):
    a=o.get("rey_ai") or {}
    m=a.get("main") or {}
    q=o.get("enemy_intent") or {}
    if (a.get("state")!=2 or a.get("table_id")!=1 or a.get("arg_category")!=0
            or a.get("move")!=o.get("action_name") or a.get("interrupt")!=-1
            or a.get("argument") not in (None,"current")
            or q.get("current_category")!=0 or q.get("current_index")!=a.get("arg_index")
            or q.get("change_requested") or q.get("end_requested") or q.get("next_name")
            or a.get("at") is None or not 0<=now-a["at"]<=.17
            or q.get("sample_at") is None or not 0<=now-q["sample_at"]<=.11):
        return
    values=(m.get("runtime"),m.get("index"),m.get("row"),a.get("arg_index"),a.get("branch"))
    if all(type(x)==int for x in values) and min(values[1:4])>=0:
        return Slot(*values,short(o["action_name"]))


def spans(rows):
    # Never connect a subsequent action across an unreadable action.
    # A zero-length/unconfirmed action still breaks the previous group.
    prev=state=None
    for r,seg in groups(rows):
        o=r["obs"];now=r["observed_at"]
        m=short(o.get("action_name"))
        f=o.get("action_frame")
        signature=(o.get("motion_bank_id"),o.get("motion_id"))
        again=(m=="cRailgunMiddle" and state and m==state["name"] and prev is not None and prev>=140
               and f is not None and f<=45 and signature[0]==50)
        if not state or state["seg"]!=seg or state["name"]!=m or again:
            if state:yield state
            state=dict(seg=seg,line=r["line"],t=now,elapsed=r["elapsed"],name=m,slot=None,rows=set(),hint=None)
        prev=f
        a=o.get("rey_ai") or {}
        if a:
            ai_pos=identify(o,now)
            if ai_pos:
                if not state["slot"]:
                    state.update(slot=ai_pos,found=now,at_frame=f,at_bank=signature[0],at_clip=signature[1],
                        role=(a.get("main") or {}).get("category"),angry=(o.get("enemy_state") or {}).get("angry"),
                        player=o.get("hostile_target_is_player"),distance=o.get("distance"))
                state["rows"].add(ai_pos)
            hint=o.get("rey_selection")
            if hint and not state["hint"] and ai_pos and ai_pos==state["slot"]:
                state.update(hint=hint["next"],hint_at=now)
    if state:yield state


def review(path,native=None):
    native=mapping() if native is None else native
    c=Counter();types=Counter();positions=Counter();same=Counter()
    for r,seg in groups(samples(path)):
        o=r["obs"];a=o.get("rey_ai")or{};main=a.get("main") or {}
        t=a.get("at")
        if not main or not t:continue
        p=(seg,t)
        if positions.get(p):continue
        positions[p]=1
        c["snapshots"]+=1
        if main.get("command") is not None:c["command"]+=1
        if main.get("argument") is not None:c["command_args"]+=1
        types[(a.get("table_id"),main["runtime"])]+=1
        c["arg_"+str(a.get("argument")or "unknown")]+=1
        if main.get("category") is not None and o.get("enemy_target_category") is not None:
            matches=main["category"]==o["enemy_target_category"]
            same[matches]+=1
            if matches and a.get("table_id")==1 and a.get("state")==2 and a.get("interrupt")==-1:
                v,h=o.get("targeting_player"),o.get("hostile_target_is_player")
                if type(h)==bool and type(v)==bool:
                    c["three"]+=1
                    if v and not h:c["missed"]+=1
                    if not v and h:c["extra"]+=1
    history=list(spans(samples(path)))
    edges=defaultdict(Counter);hits=defaultdict(Counter);example=[];hints=[]
    newest=None
    for step in history:
        pos=step['slot']
        if pos:
            c["identified"]+=1
            if len(step['rows'])!=1:c["multi"]+=1
            n=native.get((pos.arg,pos.branch))
            if n and n["class"]==pos.name:c["authored"]+=1
            elif pos.name.startswith("cTo"):c["unbound_phase"]+=1
            else:c["unbound"]+=1
        if newest and newest["seg"]==step["seg"] and newest["slot"]:
            q=newest["slot"]
            v=label(step["name"])
            if len(newest["rows"])==1:
                edges[q][v]+=1
                example.append((q,v,newest["elapsed"],step["t"]-newest["found"],newest['line']))
            if newest['hint']:
                h=newest['hint'];d=step["t"]-newest["hint_at"]
                hints.append((newest['elapsed'],q,h,v,d))
                hits[h].update(total=1,ok=int(h==v))
        newest=step
    return dict(name=path.stem[-6:],counts=c,types=types,targets=same,rows=len(history),edges=edges,
                examples=example,hints=hints,hits=hits)

def report(data):
    out=["# 煌雷龙运行时行为表与出招路径","",
         "只读本机历战王煌雷龙的主行为表。位置包含运行编号、表号、行号、当前动作索引和参数分支。"
         "表号与行号只在同一份游戏数据中有意义。一次换行可能保持动作，一次动作切换也可能沿用同一行。"
         "换招请求、硬直和丢帧均不能作为提前命中的证据。","",
         "仅匹配战斗态 2、表类型 1、动作类别 0，无当前中断，且行为表与当前控制器索引一致的前台样本。"
         "相同实例的相邻快照间隔至多 420 毫秒。转入硬直、睡眠或另一招按实际后继计。"
         "同一中雷炮回到起手帧重新计次。读不到的动作打断统计，不跨过它拼接两招。","",
         "| 记录 | 独立游标样本 | 动作段 | 确认可定位 | 匹配资源中的分支 | 承接型动作无同号分支 | 同段有多处位置 |",
         "|---|---:|---:|---:|---:|---:|---:|"]
    all_edges=defaultdict(Counter);sources=defaultdict(set)
    cmd_total=0
    for result in data:
        n=result["name"];c=result["counts"]
        out.append(f"| {n} | {c['snapshots']} | {result['rows']} | {c['identified']} | {c['authored']} | {c['unbound_phase']} | {c['multi']} |")
        cmd_total+=c["command_args"]
        for pos,v in result["edges"].items():
            all_edges[pos].update(v);sources[pos].add(n)
    out+=["","## 当前目标与仇恨字段","",
          "按主表采样时刻去重。后两项要求处于战斗表、无当前中断、当前目标与命令类别一致且可读到仇恨字段。"
          "两处一致可以帮助选择朝向，无法确认最终碰撞对象。","",
          "| 记录 | 目标与命令类别一致 / 可核对 | 三字段可比 | 目标为猎人但旧字段为否 | 目标为其他角色但旧字段为是 |",
          "|---|---:|---:|---:|---:|"]
    for r in data:
        c=r["counts"];match=r["targets"]
        out.append(f"| {r['name']} | {match[True]}/{sum(match.values())} | {c['three']} | {c['missed']} | {c['extra']} |")
    out+=["",f"记录到带上一条命令参数编号的样本 {cmd_total} 条。没有完整的执行边，不用相邻资源参数代替运行路径。"
          "动作参数名只用于对照。承接型动作会继承父动作的分支编号，例如折返的 138/4。不会因此读取不存在的本地子分支。","",
          "## 运行时发出的提示","",
          "每段只计第一个通过当时控制器与表位置核对的提示。提前量从决策发出到首次看到新动作，"
          "不等于距受击的时间。提示没有出现的动作不纳入命中率。",""]
    for r in data:
        hints=r["hints"]
        if not hints:
            out.append(f"- {r['name']} 没有记录到实时提示。")
            continue
        matches=sum(p==v for _,_,p,v,_ in hints)
        lead=median(t for *_,t in hints)
        out.append(f"- {r['name']} 命中 {matches}/{len(hints)}，提前量中位数 {lead:.2f} 秒。")
        for k,c in sorted(r['hits'].items()):
            out.append(f"  - {k} 命中 {c['ok']}/{c['total']}。")
    out+=["","## 观测重复出现的执行路径","",
          "以下是观测分布，每一行至少出现两次。只展示同一次动作内游标位置稳定的片段。"
          "后继按动作族合并左右镜像，普通钩爪、双翼钩和双扫分别计数。","",
          "| 运行编号 | 表号/行号 · 动作 [索引,分支] | 实际下一动作族与次数 | 记录数 |",
          "|---:|---|---|---:|"]
    for pos,counts in sorted(all_edges.items(),key=lambda x:(x[0].runtime,x[0].index,x[0].row,x[0].arg)):
        if counts.total()<2:continue
        desc="，".join(f"{k} × {n}" for k,n in counts.most_common())
        out.append(f"| {pos.runtime} | {pos.text()} | {desc} | {len(sources[pos])} |")
    for result in data:
        if not result["hints"]:continue
        out+=["",f"## {result['name']} 实时提示逐次核对","",
              "| 秒 | 当前位置与分支 | 提示 | 实际 | 提前量（秒） |",
              "|---:|---|---|---|---:|"]
        out.extend(f"| {t:.2f} | {q.text()} | {hint} | {v} | {lead:.2f} |" for t,q,hint,v,lead in result["hints"])
    return "\n".join(out)+"\n"


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("logs",type=Path,nargs="+")
    p.add_argument("--out",type=Path)
    args=p.parse_args()
    if len({f.resolve() for f in args.logs})!=len(args.logs):p.error("duplicate source")
    result=report([review(f)for f in args.logs])
    if args.out:args.out.write_text(result,encoding="utf8")
    else:print(result,end="")


if __name__=="__main__":main()
