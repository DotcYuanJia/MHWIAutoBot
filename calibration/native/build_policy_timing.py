"""Join local training action identities to the Great Sword's authored timing tracks."""
import argparse
import collections
import gzip
import json
from pathlib import Path


# Names include the game's spelling in Wp00Cancel.
ROUTES = {
    "dodge": ("_PreDodge", "_Dodge"), "guard": ("_Pre_Guard", "_Guard"),
    "sheathe": ("_PreWpOff", "_WpOff"),
    "charge": ("_Pre_CHARGE", "_CHARGE"),
    "strong": ("_Pre_STORNG_CHARGE", "_STORNG_CHARGE"),
    "spirit": ("_Pre_SPIRIT_CHARGE", "_SPIRIT_CHARGE"),
    "side": ("_Pre_SIDE_SLASH", "_SIDE_SLASH"),
    "offset": ("_Pre_PARRY_CHARGE", "_PARRY_CHARGE"),
    "tackle": ("_Pre_TACKLE", "_TACKLE"),
    "focus_strike": ("_Pre_PENETRATE_SLASH", "_PENETRATE_SLASH"),
    "strong_tackle": ("_Pre_STRONG_TACKLE", "_STRONG_TACKLE"),
    "leap": ("_Pre_SPIRIT_SIDE_SLASH", "_SPIRIT_SIDE_SLASH"),
    "step": ("_Pre_ATTACK_TO_WALK", "_ATTACK_TO_WALK"),
    "strong_side": ("_Pre_STRONG_SIDE_SLASH", "_STRONG_SIDE_SLASH"),
    "strike": ("_Pre_STRIKE", "_STRIKE"),
    "close": ("_Pre_CLOSE_MOVE", "_CLOSE_MOVE"),
    "cross": ("_Pre_CLOSE_SLASH", "_CLOSE_SLASH"),
    "finish": ("_Pre_PENETRATE_SLASH_FINISH", "_PENETRATE_SLASH_FINISH"),
}
TRACKED = {
    "cVerticalSlash", "cStrongVerticalSlash", "cSpiritVerticalSlash", "cSpiritVerticalSlash2",
    "cIdleToCharge", "cCharge", "cStrongCharge", "cSpiritCharge", "cSideSlash", "cStrongSideSlash",
    "cUpSlash", "cParrySlash", "cParryCharge", "cParrySlashForward", "cIdleToParryCharge",
    "cTackle", "cPenetrateSlash", "cPenetrateSlashHigh", "cPenetrateSlashHighHit",
    "cGuard", "cGuardEnd", "cDodge", "cDodgeFront", "cDodgeBack", "cDodgeLeft", "cDodgeRight", "cWpOff",
    "cSpiritSideSlash", "cAttackToWalk", "cAttackToWalkLater", "cStrike", "cGuardReaction_Tech",
    "cGuardReaction_Large", "cGuardReaction_Middle", "cGuardReaction_Small", "cGuardReaction_TechMiddle", "cWpSpOn",
    "cCloseMove", "cCloseSlash", "cParrySlashHitM", "cParrySlashHitS", "cParrySlashHitL",
    "cPenetrateSlashHighHitFinish", "cPenetrateSlashHighHitWeakGround", "cPenetrateSlashHighHitWeakGroundR",
    "cPenetrateSlashHitWeak", "cWpMoveOff", "cWpDodgeOff", "cStealthAttack", "cKick",
    "cDownFaceUpStandUp", "cDownFaceDownStandUp", "cDownFaceUpToMove", "cDownFaceDownToMove",
    "cSlidingSlash", "cSlidingSlashLand", "cSlidingSlash2", "cSlidingSlash2Land",
}


def identities(training):
    observed = collections.defaultdict(set)
    for path in training:
        with gzip.open(path / "frames.jsonl.gz", "rt", encoding="utf-8") as frames:
            for line in frames:
                row = json.loads(line)
                action = (row.get("base_action") or "").removeprefix("app.Wp00Action.")
                if (row.get("in_training") is True and row.get("weapon_type") == 0
                        and row.get("motion_bank_id") == 20 and action in TRACKED):
                    observed[row["motion_id"]].add(action)
    return observed


def decode(field):
    """Return the first contiguous on interval. The final marker may
    retain an on bit (3). A previous explicit off (28) wins over it."""
    keys = field.get("keys")
    if not keys:
        return field["start"], field["end"]
    first, last = None, None
    for key in keys:
        t, flag = key[0], int(key[2])
        if flag not in (2, 3, 28, 29):
            raise ValueError(f"unexpected WP00 boolean key {flag}")
        if flag & 1:
            if last is not None:  # do not bridge a closed interval
                return None
            if first is None:
                first = t
        elif first is not None and last is None:
            last = t
    if first is not None:
        return first, last if last is not None else field["end"]


def native_windows(motion):
    embedded = {field["field"]: field for track in motion["embedded_control"]
                if track["track"] == "app.motion_track.Wp00Cancel" for field in track["fields"]}
    overrides = {field["field"] for track in motion["override_control"]
                 if track["track"] == "app.motion_track.Wp00Cancel" for field in track["fields"]}
    windows = {}
    for name, (pre, actual) in ROUTES.items():
        if pre in overrides or actual in overrides or actual not in embedded:
            continue
        field = embedded[actual]
        enabled = decode(field)
        ready = decode(embedded[pre]) if pre in embedded else enabled
        if not ready or not enabled or pre in embedded and ready[1]+1 < enabled[0]:
            continue
        window = (ready[0], enabled[0], enabled[1])
        if window[0] <= window[1] <= window[2]:
            windows[name] = window
    return windows


def hunt_identities(paths):
    result = collections.defaultdict(set)
    for path in paths:
        with path.open("rb") as f:
            for line in f:
                if b'"hunter_motion_bank_id"' not in line:
                    continue
                row = json.loads(line)
                o = row.get("obs") or {}
                name = (o.get("hunter_action_name") or "").split(".")[-1]
                if (row.get("foreground") and o.get("weapon_type")==0 and o.get("hunter_motion_bank_id")==20
                        and name in TRACKED and isinstance(o.get("hunter_motion_id"),int)):
                    result[o["hunter_motion_id"]].add(name)
    return result


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("training", type=Path, nargs="+", help="Completed training run directories")
    parser.add_argument("--motion", type=Path, default=here / "motion.json")
    parser.add_argument("--output", type=Path, default=here.parents[1] / "orange/gs_windows.lua")
    parser.add_argument("--hunts", type=Path, nargs="*", default=[])
    args = parser.parse_args()
    bank = next(bank for bank in json.loads(args.motion.read_bytes())["banks"] if bank["id"] == 20)
    motions = {row["id"]: row for row in bank["motions"]}
    observed = identities(args.training)
    for clip, names in hunt_identities(args.hunts).items():
        observed[clip].update(names)
    out = [
        "-- Generated by calibration/native/build_policy_timing.py.",
        "-- Samples: " + ", ".join(path.name for path in args.training),
        "-- Hunts: " + ", ".join(path.stem[-6:] for path in args.hunts),
        "-- Bank 20. Each route contains candidate pre-input first key, action first key, action last key.",
        "-- End is the explicit off key, or the last authored key when the track stays on.",
        "-- This is a timing index, never a keyboard map. Require a legal source and action readback.",
        "return {",
    ]
    count = 0
    class_rows = collections.defaultdict(list)
    for motion_id, actions in sorted(observed.items()):
        windows = native_windows(motions[motion_id]) if motion_id in motions else {}
        if not windows:
            continue
        for action in sorted(actions):
            attrs = [key + " = {" + ", ".join(f"{n:g}" for n in values) + "}"
                     for key, values in windows.items()]
            class_rows[action].append(f"        [{motion_id}] = {{" + ", ".join(attrs) + "},")
            count += 1
    for name, rows in sorted(class_rows.items()):
        out.extend(["    " + name + " = {", *rows, "    },"])
    out.append("}")
    args.output.write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
    print(f"{count} Great Sword motion/class pairs with applicable control tracks")


if __name__ == "__main__":
    main()
