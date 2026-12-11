"""Fit one-step monster motion transitions, keeping entire hunts out of training."""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import json
from pathlib import Path
import statistics


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TRAIN = {"rathalos": ("b054e0", "1d496e", "d9dcf3"), "rey_dau": ("f7bbbb", "c5a2e1", "de485c")}
HOLDOUT = {"rathalos": ("99a139", "c92539"), "rey_dau": ("ecaab1", "24ae01")}
SPECIES = {"rathalos": "Em0002_00Action", "rey_dau": "Em0156_00Action"}


@dataclass(frozen=True)
class Edge:
    run: str
    origin: tuple
    target: tuple
    start: float
    end: float
    elapsed: float


def edges(species, run):
    path = Path(run)
    if not path.is_file():
        candidates = list((ROOT / "runs").glob(f"*-{run}.jsonl"))
        if len(candidates) != 1:
            raise SystemExit(f"Expected one log for {run}. Pass the path of a local hunt log.")
        path = candidates[0]
    last = None
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            row = json.loads(line)
            o = row.get("obs") or {}
            name = o.get("action_name") or ""
            frame = o.get("action_frame")
            key = (name.replace("+", ".").split(".")[-1], o.get("motion_bank_id"), o.get("motion_id"))
            uid = o.get("target_unique_index")
            if (not row.get("foreground") or row.get("phase") != "hunt" or not o.get("target_found")
                    or SPECIES[species] not in name or None in key or frame is None or uid is None):
                last = None
                continue
            now = row["elapsed"]
            if not last or uid != last_uid or not 0 < now - last_time <= .35:
                start, first_frame = now, frame
            elif last != key:
                # Count interruptions (damage, stun, death) as competing outcomes.
                # Estimate boundary from the actual last sample and half a tick.
                # Left/right turn clips both lead to the same claw parent.
                # Fit the action and bank only, without guessing handedness.
                successor = key
                if key[0] == "cScratchFly" and key[1] == 50 and key[2] in (64, 65):
                    successor = (key[0], 50, -1)
                yield Edge(run, last, successor, first_frame, last_frame + 30*(now-last_time), now-start)
                start, first_frame = now, frame
            elif frame + 5 < last_frame:
                start, first_frame = now, frame
            last_uid, last, last_frame, last_time = uid, key, frame, now


def semantic(origin, target, motions):
    current, bank, _ = origin
    name, next_bank, motion = target
    # Trigger times are from the target clip's native tracks, never from
    # the parent tree's blending frames. Ambiguous timelines stay unarmed.
    if bank == 50 and next_bank == 2:
        tracks = motions.get(f"2/{motion}", {}).get("timing", [])
        starts = [(t["range_keys"][0], t["kind"]) for t in tracks if t.get("range_keys")]
        if starts and not current.startswith("cDamage"):
            first, kind = min(starts)
            if first <= 44 or (current.startswith("cFireBurnerLandingStart") and motion == 306):
                return ("melee" if kind == "body_contact" else "projectile"), round(first)
    if current in {"cDamageFallDown", "cDamageWingFallDown"} and name == "cToDamageFallDown":
        return "topple", 0
    if current == "cMultiBiteFly" and name == "cRefreshFly":
        return "recover", 0
    if current.startswith("cShortAroundStep"):
        return None  # Can also branch to a bite or a ranged attack.
    if name != current and name in {"cToMultiBiteLStart", "cToMultiBiteRStart", "cScratchFly",
                "cToSlashLeftDoubleSecond", "cToSlashRightDoubleSecond", "cBladeSwingFly"}:
        return "follow_melee", 0
    if name in {"cRailgunShortRange", "cToRailgunShortRangeTakeOff", "cBreathAttack",
                "cToRailgunAttack", "cToRailgunFly", "cToRailgunBackStepAttack"}:
        return "follow_shot", 0
    if current == "cTurnQuick" and name == "cRoar":
        return "roar", 0


def fit(species, runs):
    filename = "rathalos.json" if species == "rathalos" else "rey_motion.json"
    native = json.loads((HERE / filename).read_text(encoding="utf-8"))
    observations = defaultdict(list)
    for run in runs:
        for edge in edges(species, run):
            observations[edge.origin].append(edge)
    model = {}
    for origin, all_edges in sorted(observations.items()):
        target, hits = Counter(e.target for e in all_edges).most_common(1)[0]
        good = [e for e in all_edges if e.target == target]
        if hits < 3 or hits/len(all_edges) < .80 or len({e.run for e in good}) < 2:
            continue
        label = semantic(origin, target, native["motions"])
        if not label:
            continue
        end = statistics.median(e.end for e in good)
        error = statistics.median(abs(e.end-end) for e in good)
        if not 10 <= end <= 300 or error > 14:
            continue
        model[origin] = dict(kind=label[0], next=target[0], bank=target[1], motion=target[2],
                             boundary=round(end), trigger=label[1], mad=round(error, 1),
                             matches=hits, total=len(all_edges))
    return model


def validate(species, model, runs):
    counts = defaultdict(list)
    for run in runs:
        for edge in edges(species, run):
            rule = model.get(edge.origin)
            if rule is None or edge.start > rule["boundary"] - 6:
                continue
            correct = edge.target == (rule["next"], rule["bank"], rule["motion"])
            counts[rule["kind"]].append((correct, edge.elapsed, abs(rule["boundary"] - edge.end)))
    for kind, values in sorted(counts.items()):
        leads = [t for ok,t,_ in values if ok]
        errors = [e for ok,_,e in values if ok]
        print(species, kind, f"{len(leads)}/{len(values)}",
              f"median lead {statistics.median(leads):.2f}s, boundary error {statistics.median(errors):.1f}f"
              if leads else "no matching successor")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for species in TRAIN:
        parser.add_argument(f"--{species}-train", nargs="+", default=TRAIN[species], metavar="LOG")
        parser.add_argument(f"--{species}-eval", nargs="+", default=HOLDOUT[species], metavar="LOG")
    parser.add_argument("--output", type=Path, default=ROOT / "orange" / "attack_routes.lua")
    args = parser.parse_args()
    ai = json.loads((HERE / "enemy_ai.json").read_text(encoding="utf-8"))["monsters"]
    lines = ["-- Generated by calibration/native/fit_branches.py. Keys are action/bank/motion.",
             "-- boundary = fitted transition frame, trigger = first native event in successor.",
             "return {"]
    for species in TRAIN:
        runs = getattr(args, species + "_train")
        evaluation = getattr(args, species + "_eval")
        if set(runs) & set(evaluation):
            parser.error("Use separate hunt logs for training and evaluation")
        model = fit(species, runs)
        if not model:
            raise SystemExit(f"No sufficiently supported transitions for {species}. Keep the existing policy.")
        print(species, len(model), "rules. Evaluation logs:", ", ".join(evaluation))
        validate(species, model, evaluation)
        lines.append(f"    {species} = {{")
        monster = ai[SPECIES[species].removesuffix("Action").upper() + "_0"]
        for sign in ("COMBAT_BEGIN", "ANGRY_BEGIN"):
            air, ground = monster["state_sign"][sign]
            if air["when"] != {"StandState": [1]} or ground["when"]:
                raise ValueError(f"Unexpected state-sign conditions for {species} {sign}")
            lines.append(f'        {sign} = {{air="{air["action"]}", ground="{ground["action"]}"}},')
        if species == "rathalos":
            values = monster["unique_parameters"]["SpeciesInfo"]["values"]
            lines.append("        double_kick = {range=%s, slow=%s, fast=%s}," % (
                values["DoubleKickFlyChangeMoveSpeedRange"], values["DoubleKickFlyShortRangeMoveSpeed"],
                values["DoubleKickFlyLongRangeMoveSpeed"]))
        for (move, bank, motion), rule in model.items():
            fields = ", ".join(f"{name}={json.dumps(value)}" for name, value in rule.items())
            lines.append(f'        ["{move}/{bank}/{motion}"] = {{{fields}}},')
        lines.append("    },")
    lines.append("}")
    args.output.write_text("\n".join(lines)+"\n", encoding="utf-8")


if __name__ == "__main__":
    main()
