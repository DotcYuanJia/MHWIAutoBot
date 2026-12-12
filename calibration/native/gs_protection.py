"""Read Wilds great-sword protection flags, costs and adjacent MOT keys offline.

--check rebuilds from local PAKs without writing. --review only reads hunter
observations in the supplied JSONL logs. No game process or automation needed.
"""

import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
import math
import os
from pathlib import Path
import subprocess

if __package__:
    from .motion import PAK_READER
else:
    from motion import PAK_READER


HERE = Path(__file__).resolve().parent
INDEX = HERE / "gs_protection.json"
MOTION = HERE / "motion.json"
ARMOR = ("_SuperArmor", "_HyperArmor", "_NoHit", "_TechnicalGuradFlag", "_ParryImmdiate")
STAMINA = ("_UseTrigger", "_TriggerTypeFixed", "_ContinuousTypeFixed", "_StopAutoRecover")
CONTEXT = ("_ActionFlag1", "_ActionFlag3", "_ActionTrg1", "_MotionPhase")
FOCUS = {*range(60, 64), *range(120, 133), 217, 279, 280, 319, 405, *range(474, 487),
         505, 510, 532}


# Retain all HunterBasic and HunterStamina keys of interest before summarizing.
# TrackData omits the Root node. Only attach a row when the counts agree.
SCRIPT = PAK_READER + r"""
$out = [ordered]@{sources=@();banks=@();stamina=@();params=@{}}
try {
    foreach($dir in 'weapon/wp00/wp00','common/common'){
        $bp='natives/stm/motion/player/'+$dir+'.motbank.4'
        $src='';$b=$paks.ReadFile($bp,[ref]$src)
        try {
            $bank=[ReeLib.MotbankFile]::new([ReeLib.FileHandler]::new($b,$bp))
            if(!$bank.Read()){throw $bp}
            $out.sources+=,@($bp,$src)
            foreach($u in $bank.MotlistItems){
                $path='natives/stm/'+$u.Path.ToLowerInvariant()+'.992'
                $s=$paks.ReadFile($path,[ref]$src)
                try {
                    $list=[ReeLib.MotlistFile]::new([ReeLib.FileHandler]::new($s,$path))
                    if(!$list.Read()){throw $path}
                    $types=@{}
                    $rows=@(foreach($e in $list.Motions){
                        $f=$e.MotFile
                        $kind=if(!$f){'empty'}else{$f.GetType().Name}
                        $types[$kind]++
                        if($kind -ne 'MotFile'){continue}
                        $tracks=@(foreach($source in 'embedded','override'){
                            $clips=if($source -eq 'embedded'){$f.Clips}else{$e.OverrideClips}
                            $clipIndex=-1
                            foreach($clip in $clips){
                                $clipIndex++
                                $all=$clip.ClipEntry.Tracks
                                $i=-1
                                foreach($t in $all){
                                    $i++
                                    if($t.Name -notin 'app.motion_track.HunterBasic','app.motion_track.HunterStamina'){continue}
                                    $props=@(foreach($p in $t.Properties){
                                        $field=$p.Info.FunctionName
                                        if($field -notin $wanted){continue}
                                        [ordered]@{field=$field;type="$($p.Info.DataType)"
                                            range=@($p.Info.startFrame,$p.Info.endFrame)
                                            keys=@(foreach($k in $p.Keys){
                                                ,@($k.frame,"$($k.value)",$k.uknByte,[int]$k.flags)
                                            })}
                                    })
                                    if(!$props.Count){continue}
                                    $filter=$null
                                    if($i -gt 0 -and $all[0].Name -eq 'Root' -and $clip.TrackData.Count -eq ($all.Count-1)){
                                        $d=$clip.TrackData[$i-1]
                                        $filter=@($d.id,$d.filter0,$d.filter1,$d.filter2,$d.invalidFilter0,$d.invalidFilter1,$d.invalidFilter2)
                                    }
                                    [ordered]@{source=$source;clip=$clipIndex;track=$i;class=$t.Name;filter=$filter;properties=$props}
                                }
                            }
                        })
                        if($tracks.Count -or $u.BankID -eq 20){
                            [ordered]@{id=$e.motNumber;name=$f.Name;frames=$f.Header.frameCount;fps=$f.Header.FrameRate;tracks=$tracks}
                        }
                    })
                    $out.banks+=[ordered]@{id=$u.BankID;path=$path;pak=$src;types=$types;motions=$rows}
                } finally {$s.Dispose()}
            }
        } finally {$b.Dispose()}
    }
    $base='natives/stm/gamedesign/player/actiondata/'
    $gs=read_rsz ($base+'wp00/globalparam/wp00globalactionparam.user.3')
    $player=read_rsz ($base+'common/globalparam/playerglobalparam.user.3')
    $status=read_rsz ($base+'common/globalparam/part/playerstatusparam.user.3')
    foreach($obj in $gs,$player,$status){$out.sources+=,@($obj.path,$obj.pak)}
    foreach($k in $gs.data.Keys){
        if($k -match '^(_TackleHyperArmor|_JustTackleHyperArmor|_ParryHyperArmor|_GuardKireajiReduce|_GuardDamageReduceRate|_GuardPower|_GuardDegree|_AimGuardDegree)'){
            $out.params[$k]=$gs.data[$k]
        }
    }
    foreach($k in '_DodgeNoHitTime_Normal','_DodgeNoHitTime_Step'){$out.params[$k]=$player.data[$k]}
    $out.params['_HyperArmor_DamageRedureRate']=$status.data['_HyperArmor_DamageRedureRate']
    foreach($kind in 'Trigger','Continuous'){
        $types=$enums['app.HunterStaminaUse'+$kind+'.TYPE_Fixed']
        foreach($r in $status.data._StaminaParam['_'+$kind+'Data']._ParamList){
            $id=[int64]$r.EnumValue
            $name=$types[$id]
            if(!$name){throw "Unknown $kind type $id"}
            if($name -match '^(GUARD_|WP00_|BASIC_DODGE|STEP_DODGE|ESCAPE_DODGE|BATTLE_RIDING$|BATTLE_RIDE_ATTACK_WP$)'){
                $out.stamina+=[ordered]@{kind=$kind;name=$name;fixed_id=$id;value=$r._Value}
            }
        }
    }
    [Console]::WriteLine(($out|ConvertTo-Json -Depth 20 -Compress))
} finally {$paks.Dispose()}
"""


def extract(game, tools):
    env = dict(os.environ, ORANGE_MOTION_GAME=str(game), ORANGE_MOTION_TOOLS=str(tools))
    fields = "$wanted=@(" + ",".join("'" + k + "'" for k in ARMOR + STAMINA + CONTEXT) + ")\n"
    return json.loads(subprocess.check_output(
        ["pwsh", "-NoProfile", "-Command", fields + SCRIPT], env=env))


def edges(keys):
    """Odd/even format bytes give a *candidate* state, not an engine callback.

    Keep an unmatched open key open. In particular, a final odd key is not a
    reliable end frame. No-hit events and one-shot triggers use separate logic.
    """
    result = []
    # Some authored keys precede the nominal clip (20/481 starts at -20).
    last = -math.inf
    for frame, _, code, _ in keys:
        if code not in (2, 3, 7, 28, 29, 30, 31) or not math.isfinite(frame) or frame < last:
            raise ValueError("unsupported bool key sequence")
        last = frame
        if code & 1:
            if not result or result[-1][1] is not None:
                result.append([frame, None])
        elif result and result[-1][1] is None:
            result[-1][1] = frame
    return result


def contact_and_cancel(motion):
    """Reference the project's existing attack/cancel tracks without merging variants."""
    attacks, cancels = defaultdict(list), {}
    for source in ("embedded", "override"):
        for track in motion[source + "_control"]:
            fields = {p["field"]: p for p in track["fields"]}
            if "Cancel" in track["track"]:
                selected = {name: p["start"] for name, p in fields.items()
                            if name in ("_Guard", "_Dodge")}
                if selected:
                    cancels.setdefault(source, []).append(selected)
            if "AttackCollision" not in track["track"] or "_RequestSetID" not in fields:
                continue
            ids = fields["_RequestSetID"]["keys"]
            pairs = edges([[f, v, int(code), flags] for f, v, code, flags in fields["_On"]["keys"]])
            if len(ids) != 2 or ids[0][1] != ids[1][1] or len(pairs) != 1 or pairs[0][0] != ids[0][0]:
                raise ValueError(f"unexpected attack pulse in {motion['id']}")
            attacks[(source, track["track"], *pairs[0], ids[1][0])].append(int(ids[0][1]))
    return dict(cancel_first_key=cancels, attack_keys=[
        dict(source=src, track=track, start=first, last_request=last, off=off, requests=sorted(ids))
        for (src, track, first, off, last), ids in attacks.items()])


def build(raw, motion_file=MOTION):
    source = motion_file.read_bytes().replace(b"\r\n", b"\n")
    wp = next(b for b in json.loads(source)["banks"] if b["id"] == 20)
    catalog = {m["id"]: m for m in wp["motions"]}
    result = dict(schema=1, sources=raw["sources"], motion_sha256_lf=sha256(source).hexdigest(),
                  parameters=dict(sorted(raw["params"].items())), stamina={}, banks={}, motions={})
    for entry in raw["stamina"]:
        result["stamina"][entry["name"]] = {k: entry[k] for k in ("kind", "fixed_id", "value")}
    costs = {(e["kind"], e["fixed_id"]): name for name, e in result["stamina"].items()}
    for bank in raw["banks"]:
        bid = bank["id"]
        summary = dict(path=bank["path"], pak=bank["pak"], types=dict(sorted(bank["types"].items())))
        found = defaultdict(set)
        result["banks"][str(bid)] = summary
        for item in bank["motions"]:
            mid = item["id"]
            fields = [p for track in item["tracks"] for p in track["properties"]]
            names = {p["field"] for p in fields}
            for name in names.intersection(ARMOR):
                found[name].add(mid)
            if not (bid == 20 and (mid in FOCUS or "_HyperArmor" in names)
                    or bid == 0 and "_UseTrigger" in names):
                continue
            key = f"{bid}/{mid}"
            if key in result["motions"]:
                raise ValueError(f"duplicate MOT {key}")
            row = {k: item[k] for k in ("name", "frames", "fps", "tracks")}
            result["motions"][key] = row
            for p in fields:
                if p["type"] == "Bool" and p["field"] in ARMOR + ("_StopAutoRecover", "_ActionFlag1", "_ActionFlag3"):
                    p["candidate_edges"] = edges(p["keys"])
                elif p["field"] in ("_TriggerTypeFixed", "_ContinuousTypeFixed"):
                    kind = "Trigger" if p["field"] == "_TriggerTypeFixed" else "Continuous"
                    p["cost_names"] = sorted({costs[kind, int(k[1])] for k in p["keys"]})
            if bid == 20:
                old = catalog[mid]
                if (row["name"], row["frames"], row["fps"]) != (
                        old["name"], old["header"]["frames"], old["header"]["fps"]):
                    raise ValueError(f"stale motion.json entry {key}")
                if mid in (217, 279, 280, 476) or 120 <= mid <= 132 or 60 <= mid <= 63:
                    row.update(contact_and_cancel(old))
                if mid in (217, 279, 280, 319):
                    row["connect"] = old.get("connect")
        summary["fields"] = {k: sorted(v) for k, v in sorted(found.items())}
    if not all(f"20/{number}" in result["motions"] for number in FOCUS):
        raise ValueError("missing focus motion")
    return result


def observations(stream):
    """Compare adjacent samples only. A new file or missing motion breaks continuity."""
    prev = prev_time = None
    for line in stream:
        if b'"hunter_motion_id"' not in line:
            prev = None
            continue
        data = json.loads(line)
        obs, elapsed = data.get("obs") or {}, data.get("elapsed")
        if obs.get("weapon_type") != 0 or obs.get("hunter_action_frame") is None:
            prev = None
            continue
        if elapsed is None or prev_time is None or not 0 <= elapsed - prev_time < 0.16:
            prev = None
        yield prev, obs
        prev, prev_time = obs, elapsed


def review(paths):
    """Native trajectory and cost observations. Health deltas are not damage multipliers."""
    rows = 0
    states, transitions, drops = defaultdict(Counter), defaultdict(list), []
    frames = defaultdict(list)
    tackle_cost = Counter()
    routes = {(120, 129), (125, 129), (120, 127), (125, 127), (60, 217),
              (61, 319), (62, 319), (63, 319), (319, 217)}

    def delta(a, b, name):
        if a.get(name) is not None and b.get(name) is not None:
            return round(a[name] - b[name], 3)

    for path in paths:
        with path.open("rb") as stream:
            for a, b in observations(stream):
                rows += 1
                bank, mid = b.get("hunter_motion_bank_id"), b.get("hunter_motion_id")
                if bank == 20 and mid in FOCUS:
                    state = states[str(mid)]
                    frames[str(mid)].append(b["hunter_action_frame"])
                    state["rows"] += 1
                    state["guard"] += b.get("guard_active") is True
                    state["just"] += b.get("just_guard_action") is True
                    state[(b.get("hunter_action_name") or "unknown").split(".")[-1]] += 1
                if not a or a.get("hunter_motion_bank_id") != 20:
                    continue
                prior = a["hunter_motion_id"]
                start, end = a["hunter_action_frame"], b["hunter_action_frame"]
                cost = delta(a, b, "stamina")
                if bank == 20 and (prior, mid) in routes:
                    transitions[f"{prior}->{mid}"].append((start, end, cost, delta(a, b, "sharpness")))
                if bank == 20 and prior == mid == 217 and cost is not None and cost > 3:
                    tackle_cost[cost] += 1
                loss = delta(a, b, "health")
                if prior in (217, 319, 476) and loss is not None and loss > 1:
                    drops.append(dict(before=[prior, round(start, 3)], after=[f"{bank}/{mid}", round(end, 3)],
                                      loss=loss, enemy_motion=a.get("motion_id"),
                                      body_request=a.get("body_attack_set")))

    def span(values):
        return [round(min(values), 3), round(max(values), 3)]

    route_stats = {}
    for route, samples in transitions.items():
        start, end, cost, sharp = zip(*samples)
        route_stats[route] = dict(count=len(samples), last_observed=span(start), first_observed=span(end),
                                  stamina=dict(Counter(cost)), sharpness=dict(Counter(sharp)))
    return dict(rows=rows, states=dict(states), observed_frames={k: span(v) for k, v in frames.items()},
                transitions=route_stats,
                within_217_stamina_drops_over_3=dict(tackle_cost), health_drops_over_1=drops)


def print_summary(table):
    print(f"{len(table['banks'])} banks, {len(table['motions'])} detailed motions, "
          f"{len(table['stamina'])} stamina parameters")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, default=None)
    parser.add_argument("--tools", type=Path, default=None)
    parser.add_argument("--motion", type=Path, default=MOTION)
    parser.add_argument("--output", type=Path, default=INDEX)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--review", type=Path, nargs="+")
    args = parser.parse_args()
    if args.review:
        print(json.dumps(review(args.review), indent=2, allow_nan=False))
        return
    if not args.game or not args.tools:
        parser.error("Provide --game and --tools to rebuild the index")
    table = build(extract(args.game, args.tools), args.motion)
    if args.check:
        if table != json.loads(args.output.read_bytes()):
            raise ValueError("protection index differs")
    else:
        text = json.dumps(table, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
        text = text.replace('{"name":', '\n{"name":').replace('{"path":', '\n{"path":')
        args.output.write_text(text + "\n", encoding="utf-8")
    print_summary(table)


if __name__ == "__main__":
    main()
