"""Learn conditional next attacks from a single fixed landmark in each Rey Dau action.
A runtime landmark is prospective. A fitting label is acquired only at the next observed action.
"""
from collections import Counter,defaultdict
from pathlib import Path
import argparse,math,json
# family: bank, clips, earliest frame. Mirror actions share a model.
LANDMARKS={
 "sweep_end":(2,[86,87],195),
 "hook":(2,[225,226],31),
 "bite":(2,[128,129],30),
 "slam":(2,[301,302],10),
 "jab":(2,[78,79],12),
 "burst_end":(2,[367,368],8),
 "wing_end":(2,[96,99],139),
 "pass_end":(2,[153,154],12),
 "middle":(50,[246,247],109),
 "pair_air":(2,[136,137],110),
 "flight_end":(50,[159,160,161,162],12),
 "roar":(4,[1],148),
 "short_roar":(4,[63],82),
 "beam_air":(2,[64,65],107),
 "tail":(2,[256,257],146),
 "back_end":(2,[248,249],140),
 "takeoff":(1,[29],6),
 "dash":(50,[19,20,21,22],6),
}
CLASSES={
 "sweep_end":"cToSlashRightDoubleSecond cToSlashLeftDoubleSecond",
 "sweep":"cSlashRightDouble cSlashLeftDouble",
 "hook":"cHookLeftWing cHookRightWing",
 "bite":"cTurningBite","slam":"cBladeSlam","jab":"cStungun","burst_end":"cToRailgunShortRangeTakeOff",
 "wing_end":"cBladeSwingFly cBladeSwingFromGlide cBladeSwing",
 "pass_end":"cToBladeGlideFromGroundToGroundAttack cBladeGlideToGround cBladeGlideFromGlideToGround",
 "middle":"cRailgunMiddle","pair_air":"cRailgunPetitFly","flight_end":"cToBladeGlideFromGlideEnd",
 "roar":"cRoar","short_roar":"cRoarShort","beam_air":"cToRailgunFly","tail":"cTailSlam",
 "back_end":"cToRailgunBackStepAttack","takeoff":"cTakeOffDash","dash":"cDash",
 "beam":"cRailgun","shot":"cRailgunFly","burst":"cRailgunShortRange","back":"cRailgunBackStep",
 "pass":"cBladeGlideFromGroundToGround","glide":"cBladeGlideFromGlide","claw":"cHook",
 "turn":"cTakeOffDashTurn","air_down":"cBladeGlideToGround cBladeGlideFromGlideToGround",
}
FAMILY={m:k for k,v in CLASSES.items()for m in v.split()}
def label(m):return FAMILY.get(m,m)
def group(m):return 'pass_end' if label(m)=='air_down' else label(m)
def observations(frames):
    """One snapshot per action instance, with no bridge over an acquisition gap."""
    move=prev=last=owner=pending=None
    for r in frames:
        k=group(r['m'])
        if r['g']!=owner:
            move=prev=last=pending=None
        # The same middle beam can be selected repeatedly without a class change.
        repeat=(k=='middle' and move==r['m'] and last is not None and last>=140 and r['f']<40)
        if move!=r['m'] or repeat:
            if pending:
                yield pending,label(r['m']),r['t']-pending['t']
            pending=None;prev,move=move,r['m']
        owner,last=r['g'],r['f']
        if pending or k not in LANDMARKS:continue
        b,ids,start=LANDMARKS[k]
        if r['b']!=b or r['a'] not in ids or not start<=r['f']<=start+18:continue
        angle=r.get('angle')
        pending=dict(k=k,t=r['t'],prev=label(prev) if prev else '?',rage=r['angry'],player=r['pl'],distance=r['dist'],angle=angle,
                    side=r['a']%2,move=move,source=r.get('source',''))

def frames(path):
    last=None;seq=0
    with path.open('rb') as trace:
        for line in trace:
            if not line.endswith(b'\n'):break
            row=json.loads(line);o=row.get('obs') or {}
            t=row.get('observed_at') or row.get('elapsed')
            m=(o.get('action_name') or '').replace('+','.').rsplit('.',1)[-1]
            player,target=o.get('player_position'),o.get('target_position')
            uid=o.get('target_unique_index')
            if (not row.get('foreground') or row.get('phase')!='hunt' or not o.get('playing')
                    or o.get('quest_id')!=450 or not o.get('target_found') or o.get('loading')
                    or o.get('target_profile')!='rey_dau' or o.get('target_legendary')!=2
                    or uid is None or uid<0 or not m or not player or not target
                    or (o.get('health') or 0)<=0 or (o.get('target_hp') or 0)<=0
                    or (o.get('distance') or 999)>42 or o.get('action_frame') is None
                    or o.get('motion_id') is None or o.get('motion_bank_id') is None):
                last=None
                continue
            who=(row.get('session'),row.get('boot'),uid,o.get('target_object_address'))
            if not last or who!=last[0] or not 0<t-last[1]<=.42:seq+=1
            last=who,t
            yield dict(g=seq,t=t,m=m,b=o['motion_bank_id'],a=o['motion_id'],f=o['action_frame'],
                       dist=math.hypot(player['x']-target['x'],player['z']-target['z']),
                       angry=(o.get('enemy_state')or {}).get('angry'),pl=o.get('hostile_target_is_player'),
                       angle=o.get('head_facing_player_deg'),source=path.stem[-6:])


def loss(rows):
    hist=Counter(v for _,v,_ in rows)
    return len(rows)-sum(x*x for x in hist.values())/max(1,len(rows))


def predicate(r,k,v):
    x=r.get(k)
    if x is None or x=='?':return None
    return x<=v if k in ('distance','angle') else x==v


def fit(rows,depth=0):
    """A compact tree per landmark. Missing values stay at the parent."""
    counts=Counter(v for _,v,_ in rows)
    best=sorted(counts.items(),key=lambda p:(-p[1],p[0]))[:2]
    result={'count':len(rows),'sources':len(set(r['source'] for r,_,_ in rows)),
            'next':best[0][0],'votes':best[0][1],
            'lead':round(sorted(t for _,_,t in rows)[(len(rows)-1)//10],3)}
    if len(best)>1:result.update(second=best[1][0],votes2=best[1][1])
    if depth>=2 or len(rows)<18:return result
    prior=Counter(r['prev'] for r,_,_ in rows)
    cases=[('prev',v) for v,n in sorted(prior.items()) if n>=8 and v!='?']
    cases+=[('rage',True),('player',True)]
    cases+=[('distance',v)for v in (7,10,14,22)]+[('angle',v)for v in (35,80,130)]
    choice=None;best_gain=max(1.8,.036*len(rows))
    for k,v in cases:
        groups=defaultdict(list)
        for sample in rows:groups[predicate(sample[0],k,v)].append(sample)
        l,r=groups[True],groups[False]
        if min(len(l),len(r))<8 or len(groups[None])>len(rows)*.32:continue
        if any(len({s[0]['source']for s in g})<2 for g in (l,r)):continue
        gain=loss(l+r)-loss(l)-loss(r)
        if gain>best_gain:best_gain,choice=gain,(k,v,l,r)
    if choice:
        k,v,l,r=choice
        result.update(key=k,value=v,yes=fit(l,depth+1),no=fit(r,depth+1))
    return result


def predict(tree,sample):
    while 'key' in tree:
        v=predicate(sample,tree['key'],tree['value'])
        if v is None:break
        tree=tree['yes' if v else 'no']
    return tree


def learn(rows):
    table=defaultdict(list)
    for r in rows:table[r[0]['k']].append(r)
    return {k:fit(g) for k,g in sorted(table.items()) if len(g)>=12}


def lua(obj):
    if isinstance(obj,dict):
        return '{'+','.join(str(k)+'='+lua(v) for k,v in obj.items())+'}'
    if isinstance(obj,(list,tuple)):return '{'+','.join(lua(x) for x in obj)+'}'
    return json.dumps(obj,ensure_ascii=False)


def render(model,paths):
    out=['-- Generated by calibration/rey_branches.py. Diagnostic priors only.',
         '-- Training hunts: '+', '.join(p.stem[-6:] for p in paths),
         'return {','  family='+lua(FAMILY)+',','  rules={']
    for k,tree in model.items():
        bank,ids,first=LANDMARKS[k]
        out.append('    '+k+'='+lua(dict(bank=bank,ids=ids,first=first,tree=tree))+',')
    return '\n'.join(out+['  }','}',''])


def report(train,check,train_paths,check_paths):
    base=learn(train)
    lines=['# 煌雷龙的条件选招与分段回放','',
           '拟合使用 '+'、'.join(p.stem[-6:] for p in train_paths)+'。对照使用 '+
           '、'.join(p.stem[-6:] for p in check_paths)+'。','',
           '每次出招只在指定动作片段和起始帧之后 18 帧内取一次快照。按上招、怒态、目标、水平距离和头部角度分层。'
           '左右镜像合并。中雷炮在末段重新起手时单独计数。失去目标、切出游戏、力尽、离开 42 米、采样间隔超过 420 毫秒均截断。'
           '硬直、相杀和睡眠中断计入真实结果。分支每侧至少 8 次且至少来自两局。缺读回退到父节点。','',
           '这是在已有录像上探索后的按场分组回放。候选覆盖率按下一动作族计算，预测只用来预留反制和选择走位。'
           '实际碰撞、地面雷暴、实时换招或动作中断都有优先权。','',
           '| 当前段 | 拟合量 | 对照量 | 不分条件首选命中 | 分条件首选命中 | 前两项覆盖 | 预测距换招 P10（秒） |',
           '|---|---:|---:|---:|---:|---:|---:|']
    full=Counter()
    for k,tree in base.items():
        tests=[s for s in check if s[0]['k']==k]
        if not tests:continue
        c=Counter()
        for sample,v,t in tests:
            p=predict(tree,sample)
            c['total']+=1;c['base']+=v==tree['next'];c['top']+=v==p['next'];c['two']+=v in (p['next'],p.get('second'))
        full.update(c)
        lines.append(f"| {k} | {tree['count']} | {len(tests)} | {c['base']} | {c['top']} | {c['two']} | {tree['lead']:.2f} |")
    lines.append(f"| 合计 | {sum(r['count'] for r in base.values())} | {full['total']} | {full['base']} | {full['top']} | {full['two']} | — |")
    lines+=['','## 条件分支','']
    def visit(node,path):
        if 'key' in node:
            op='≤' if node['key'] in ('distance','angle') else '='
            visit(node['yes'],path+[f"{node['key']}{op}{node['value']}"])
            visit(node['no'],path+[f"{node['key']}{'>' if op=='≤' else '≠'}{node['value']}"])
        else:
            lines.append(f"- {' / '.join(path)} → {node['next']} {node['votes']}/{node['count']}，来自 {node['sources']} 场。")
    for k,tree in base.items():
        if 'key'in tree:visit(tree,[k])
    return '\n'.join(lines)+'\n'


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('logs',nargs='+',type=Path)
    ap.add_argument('--check',nargs='+',required=True,type=Path)
    ap.add_argument('--lua',type=Path)
    ap.add_argument('--report',type=Path)
    args=ap.parse_args()
    if len({p.resolve()for p in args.logs+args.check})!=len(args.logs+args.check):ap.error('overlapping data')
    def read(paths):
        return [item for p in paths for item in observations(frames(p))]
    tr,te=read(args.logs),read(args.check)
    if not tr or not te:ap.error('need comparable train and check observations')
    if args.lua:args.lua.write_text(render(learn(tr),args.logs),encoding='utf-8')
    doc=report(tr,te,args.logs,args.check)
    if args.report:args.report.write_text(doc,encoding='utf-8')
    else:print(doc)


if __name__=='__main__':main()
