"""Sample the native Rey motion of RCOL endpoints relative to the motion root.

Use the local ReWildTool batch export for motion bank 2. Only a small subset
of collision trajectories is emitted. The export and all game files stay local.
"""
import argparse
from pathlib import Path
import json
import math
import subprocess
import tempfile
if __package__:
    from .hunter_volume import name_hash, read_clips, require, rotate, sample
else:
    from hunter_volume import name_hash, read_clips, require, rotate, sample

HERE = Path(__file__).resolve().parent
# Unmirrored clip -> mirrored clip, offset between their enabled slot numbers.
# 2/95 and 98 lead into the corresponding 2/96 and 99, at local frame 0.
LEAVES = {24: (25, 0), 26: (27, 0), 28: (29, 0), 86: (87, 16), 96: (99, 14),
          106: (107, 2), 108: (110, 2), 128: (129, 0), 151: (152, 0),
          187: (188, 2), 225: (226, 2), 256: (257, 0), 301: (302, 24)}
# Horn/fang slots on the mirrored pose exchange sides, so prediction
# for bites uses the actually mirrored attachment, not a reflected index.
BITS = {128: (0, 3, 2, 1, 5, 4)}


def sample_rig(clip, points, frame):
    bones = {b["name"]: b for b in clip["bones"]}
    tracks = {t["boneName"]: t for t in clip["tracks"] if t.get("boneName")}
    require(clip["transformSemantics"] == "absolute_local" and clip["header"]["frameRate"] == 60, "motion time base")
    require(0 <= frame <= clip["header"]["endFrame"], "outside clip")
    pose = {}

    def transform(name, position):
        for _ in range(60):
            if name is None:
                return position
            if name not in pose:
                b = bones[name]
                require(b["hash"] == name_hash(name), f"unmatched bone {name}")
                t = tracks.get(name, {})
                require(not t or t["boneHash"] == b["hash"] and t["weight"] == 1, "joint track")
                if t.get("scale"):
                    scale = sample(t["scale"], frame, (1,1,1))
                    require(max(abs(v-1) for v in scale) < 1e-5, f"non-unit animation scale on {name}")
                translation = sample(t.get("translation"), frame, b["translation"])
                rot = sample(t.get("rotation"), frame, b["rotation"], True)
                pose[name] = translation, rot, b["parentName"]
            translation, rot, name = pose[name]
            position = tuple(a+b for a, b in zip(translation, rotate(rot, position)))
        raise ValueError("invalid parent chain")

    xyz = {}
    for name, offset in points:
        xyz[name, tuple(offset)] = transform(name, offset)
    return xyz


def data(bank):
    raw = json.loads((HERE/"rey_body_geometry.json").read_bytes())
    mot = json.loads((HERE/"rey_motion.json").read_bytes())
    clips = {c["motionNumber"]: c for c in read_clips(bank, set(LEAVES) | {95})}
    result = {}
    for cid, (mirrored, offset) in LEAVES.items():
        key = f"2/{cid}"
        other = mot["motions"][f"2/{mirrored}"]
        c = clips[cid]
        require(other["name"] == c["name"] and other["flags"] == 1, "mirror pair")
        for row in raw["motion_windows"][key]:
            req = row["request"]
            group = raw["groups"][str(raw["requests"][str(req)]["group"])]
            shapes = list(group["primary"])
            require(all(s["slot"]==i for i,s in enumerate(shapes)), "slot order")
            remap = BITS.get(cid, ())
            if req==0:
                # Right-wing slot 19 is an additional segment between the
                # outer digits. It has no corresponding left-hand collider.
                right = raw["groups"][str(raw["requests"]["7"]["group"])]["primary"]
                require(len(shapes)==23 and len(right)==24, "wing layout")
                extra = dict(right[19])
                for k in ("a", "b"):
                    extra["joint_"+k] = "L_" + extra["joint_"+k].removeprefix("R_")
                    x,y,z = extra["offset_"+k]
                    extra["offset_"+k] = [-x,y,z]
                shapes.append(extra)
                remap = [*range(19),23,*range(19,23)]
                for i,k in enumerate(remap):
                    require(all(right[i]["joint_"+n].replace("R_", "L_")==shapes[k]["joint_"+n]
                                for n in ("a","b")), "wing remap")
            ends = [(s["joint_"+k], s["offset_"+k]) for s in shapes for k in ("a", "b")]
            start = int(max(0, row["start_frame"]-20)) if cid != 96 else -13
            last = int(min(c["header"]["endFrame"], row["end_frame"]+3))
            delta = 1 if cid in (96, 301, 225, 128, 106, 108) else 2
            if (last-start)%delta:
                start += 1
            series = []
            for frame in range(start, last+1, delta):
                source, phase = (clips[95], frame+13) if frame < 0 else (c, frame)
                coords = sample_rig(source, ends, phase)
                series.append([round(x, 4) for n, t in ends for x in coords[n, tuple(t)]])
            if cid==96:
                end_pose = sample_rig(clips[95], ends, 13)
                begin_pose = sample_rig(c, ends, 0)
                require(max(math.dist(v, begin_pose[k]) for k,v in end_pose.items())<.1, "blade entry seam")
            k = cid*100+req
            result[k] = dict(clip=cid, mirror=mirrored, offset=offset, start=start, last=last, step=delta,
                             mirror_request=7 if req==0 else req, request=req, remap=remap,
                             radii=[round(s["radius"], 5) for s in shapes], frames=series)
    return result


def export(game, tools, scratch):
    source = json.loads((HERE/"rey_motion.json").read_bytes())
    path = next(q["path"] for q in source["libraries"] if q["bank"]==2)
    exe = tools/"tools/ReWildTool/bin/Release/net10.0/ReWildTool.exe"
    bank = scratch/"motion.json"
    batch = scratch/"commands.json"
    batch.write_text(json.dumps([dict(op="mot", path=path, output=str(bank))]), encoding="utf8")
    subprocess.run([str(exe),"batch",str(batch),"--game",str(game),"--workspace",str(tools)],check=True)
    return data(bank)


def lua_table(curves):
    def array(a):
        return "{"+",".join(f"{x:g}" for x in a)+"}"
    lines = ["-- Numeric motion samples for local collision prediction. See calibration/native/rey_segments.py.",
             "local curves={}"]
    for key, d in sorted(curves.items()):
        lines.append("do")
        lines.append(f"local data={{start={d['start']},last={d['last']},step={d['step']},radii={array(d['radii'])},frames={{")
        lines.extend(array(a)+"," for a in d["frames"])
        lines.append("}}")
        lines.append(f"curves[{key}]={{path=data,sign=1,offset=0}}")
        second = d["mirror"]*100+d["mirror_request"]
        remap = ",map="+array(d["remap"]) if d["remap"] else ""
        lines.append(f"curves[{second}]={{path=data,sign=-1,offset={d['offset']}{remap}}}")
        lines.append("end")
    lines.append("return curves")
    return "\n".join(lines)+"\n"


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--bank", type=Path)
    p.add_argument("--game", type=Path, default=None)
    p.add_argument("--tools", type=Path, default=None)
    p.add_argument("--lua", type=Path)
    p.add_argument("--json", type=Path)
    args = p.parse_args()
    if not args.bank and not (args.game and args.tools):
        p.error("Provide --bank or both --game and --tools")
    if args.bank:
        curves = data(args.bank)
    else:
        with tempfile.TemporaryDirectory(prefix="orange-trajectory-") as folder:
            curves = export(args.game, args.tools, Path(folder))
    if args.lua:
        args.lua.write_text(lua_table(curves), encoding="utf8", newline="\n")
    if args.json:
        args.json.write_text(json.dumps(curves,separators=(",",":"),allow_nan=False), encoding="utf8")
    print(len(curves),"unmirrored paths",sum(len(d["frames"]) for d in curves.values()),"poses")
