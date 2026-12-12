"""Extract the hunter's local damage capsules and sample unblended motion poses.

Requires a local ReWildTool batch build, its tools/meta files and a Wilds install.
Writes only the compact report. Temporary PAK exports are removed on exit.
"""
import argparse
import bisect
from contextlib import closing
import hashlib
import json
import math
import mmap
from pathlib import Path
import re
import struct
import subprocess
import tempfile


COLLISION = "natives/stm/gamedesign/player/actiondata/common/collision/collider/"
BANKS = {
    0: ("common/common", (0, 55, 56, 57, 58)),
    20: ("weapon/wp00/wp00", (0, 3, 30, 31, 60, 61, 62, 63)),
}
CHAIN = ("root", "COG", "Hip", "Spine_0", "Spine_1", "Spine_2", "Neck_0", "Neck_1")
EXPECTED = ("Push", "DamageTop", "DamageBottom", "HealDamageTop", "HealDamageBottom", "LaserGuard")
KINDS = ("plbody", "plphysics", "plattack", "plsensor")


def require(condition, label):
    if not condition:
        raise ValueError(label)


def unpack(data, offset, fmt):
    fmt = "<" + fmt
    require(0 <= offset <= len(data) - struct.calcsize(fmt), "structure outside resource")
    return struct.unpack_from(fmt, data, offset)


def wide(data, offset):
    require(0 <= offset < len(data) and offset % 2 == 0, "UTF-16 string offset")
    for end in range(offset, len(data) - 1, 2):
        if data[end:end + 2] == b"\0\0":
            return data[offset:end].decode("utf-16-le")
    raise ValueError("unterminated name")


def name_hash(name):
    """MurmurHash3 x86_32 of the exact UTF-16LE name with seed 0xffffffff."""
    data = name.encode("utf-16-le")
    mask = 0xffffffff
    h = mask
    for pos in range(0, len(data), 4):
        block = data[pos:pos + 4]
        k = int.from_bytes(block, "little") * 0xcc9e2d51 & mask
        h ^= ((k << 15 | k >> 17) & mask) * 0x1b873593 & mask
        if len(block) == 4:
            h = ((h << 13 | h >> 19) * 5 + 0xe6546b64) & mask
    h ^= len(data)
    h = (h ^ (h >> 16)) * 0x85ebca6b & mask
    h = (h ^ (h >> 13)) * 0xc2b2ae35 & mask
    return h ^ (h >> 16)


def capsule(data, group, first, stop, strings):
    offset = group[10]
    require(group[7] == 1 and group[11] == 0 and first <= offset <= stop - 160
            and (offset - first) % 160 == 0, "unexpected shape group")
    shape = unpack(data, offset, "20I")
    require(shape[11] == 3 and shape[15] == shape[17] == 0, "expected a capsule")
    joints = []
    for pointer, value in zip((shape[14], shape[16]), shape[18:20]):
        require(pointer >= strings, "joint name outside string table")
        joint = wide(data, pointer)
        require(name_hash(joint) == value, "joint hash mismatch")
        joints.append(joint)
    numbers = unpack(data, offset + 80, "12f")
    require(all(math.isfinite(x) for x in numbers) and 0 < numbers[8] < 5
            and len(set(numbers[8:])) == 1, "unexpected capsule parameters")
    return dict(joints=joints, a=[round(x, 6) for x in numbers[:3]],
                b=[round(x, 6) for x in numbers[4:7]], radius=round(numbers[8], 6))


def collision(data, kind, schema):
    magic, groups, _, _, count = unpack(data, 0, "4s4I")
    group_table, rsz, table, strings = unpack(data, 48, "4Q")
    first = group_table + 80 * groups
    require(magic == b"RCOL" and 112 <= group_table < first <= rsz < table
            and table + count * 48 <= strings < len(data), "RCOL layout")
    tag, version, nobj, ninst = unpack(data, rsz, "4s3I")
    info = rsz + unpack(data, rsz + 24, "Q")[0]
    require(tag == b"RSZ\0" and version == 16 and rsz + 48 + nobj * 4 <= info
            and info + ninst * 8 <= table, "RSZ instance layout")
    objects = unpack(data, rsz + 48, f"{nobj}I")

    def userdata(index):
        require(index < nobj and objects[index] < ninst, "RSZ object index")
        key = unpack(data, info + objects[index] * 8, "I")[0]
        return schema[format(key, "x")]["name"]

    rows, types = [], set()
    if kind == "plbody":
        require(groups == count == len(EXPECTED), "new hunter request layout")
    for i in range(count):
        req = unpack(data, table + 48 * i, "12I")
        require(req[1] < groups, "group index")
        parents = [userdata(index) for index in req[2:4]]
        types.update(parents)
        if kind not in ("plbody", "plphysics"):
            continue
        group = unpack(data, group_table + 80 * req[1], "20I")
        require(i == req[0] == req[1] == req[5], "request index mismatch")
        row = dict(index=i, userdata=parents[0], **capsule(data, group, first, rsz, strings))
        if kind == "plbody":
            # The direct text pointer can reference a stripped string. Bind the
            # surviving label to the request by its stored hash, not by order.
            require(req[6] >= strings and req[7] == 0, "request name offset")
            name = wide(data, req[6] + 2)
            require(name == EXPECTED[i] and name_hash(name) == req[11], "request hash mismatch")
            if i in (1, 2):
                require(group[6] == req[11], "damage group hash mismatch")
            row.update(name=name, name_hash=req[11])
        rows.append(row)
    return dict(groups=groups, requests=count, userdata_types=sorted(types), capsules=rows)


def motion_path(bank, bank_id):
    version, magic = unpack(bank, 0, "I4s")
    start = unpack(bank, 16, "Q")[0]
    count = unpack(bank, 40, "I")[0]
    require(version == 4 and magic == b"mbnk" and start + count * 24 <= len(bank), "MOTBANK")
    for i in range(count):
        pointer, key = unpack(bank, start + i * 24, "QI")
        if key == bank_id:
            path = wide(bank, pointer).lower()
            require(path.startswith("motion/player/") and path.endswith(".motlist"), "motion path")
            return "natives/stm/" + path + ".992"
    raise ValueError(f"missing bank {bank_id}")


def read_clips(path, wanted):
    """Read just the requested top-level clips from ReWildTool's large JSON file."""
    with path.open("rb") as source, mmap.mmap(source.fileno(), 0, access=mmap.ACCESS_READ) as data:
        delimiter = b'"key": "natives/stm/motion/'
        pos = data.find(delimiter, data.find(b'"clips": ['))
        seen = set()
        while pos >= 0:
            start = data.rfind(b"{", 0, pos)
            end = data.find(b"\n    }", pos)
            require(start >= 0 and end > pos, "invalid motion export boundaries")
            match = re.search(rb'"motionNumber": (\d+),', data[pos:pos + 600])
            if match and int(match[1]) in wanted:
                clip = json.loads(data[start:end + 6])
                require(clip["motionNumber"] not in seen, "duplicate motion number")
                seen.add(clip["motionNumber"])
                yield clip
            pos = data.find(delimiter, end)
        require(seen == set(wanted), "missing requested motion")


def unit(q):
    length = math.hypot(*q)
    require(0.9 < length < 1.1, "invalid rotation")
    return [x / length for x in q]


def sample(channel, frame, fallback, rotation=False):
    if not channel:
        return unit(fallback) if rotation else fallback
    frames, values = channel["frames"], channel["values"]
    require(channel["status"] == "decoded" and len(frames) == len(values) > 0, "motion channel")
    i = bisect.bisect_right(frames, frame)
    if i == 0 or i == len(frames):
        result = values[0 if i == 0 else -1]
        return unit(result) if rotation else result
    a, b = values[i - 1], values[i]
    t = (frame - frames[i - 1]) / (frames[i] - frames[i - 1])
    left, right = 1 - t, t
    if rotation:
        a, b = unit(a), unit(b)
        dot = sum(x * y for x, y in zip(a, b))
        if dot < 0:
            dot, b = -dot, [-x for x in b]
        if dot < 0.9995:
            angle = math.acos(dot)
            left, right = (math.sin(s * angle) / math.sin(angle) for s in (left, right))
    result = [left * x + right * y for x, y in zip(a, b)]
    return unit(result) if rotation else result


def rotate(q, point):
    x, y, z, w = q
    a, b, c = point
    i, j, k = 2 * (y * c - z * b), 2 * (z * a - x * c), 2 * (x * b - y * a)
    return (a + w * i + y * k - z * j, b + w * j + z * i - x * k, c + w * k + x * j - y * i)


def pose_range(clip, radius):
    """Sample upper endpoints in the current root's local coordinates, excluding root motion."""
    require(clip["transformSemantics"] == "absolute_local", "motion requires blending")
    bones = {b["name"]: b for b in clip["bones"]}
    tracks = {t["boneName"]: t for t in clip["tracks"]}
    for parent, name in zip(CHAIN, CHAIN[1:]):
        bone, track = bones[name], tracks[name]
        require(bone["parentName"] == parent and bone["hash"] == track["boneHash"] == name_hash(name)
                and not track.get("scale") and track["weight"] == 1, "unexpected spine rig")
        for channel in (track.get("rotation"), track.get("translation")):
            if channel:
                frames = channel["frames"]
                require(channel["frameRate"] == 60 and frames == sorted(frames),
                        "unsorted keys or different time base")
        if name not in ("Hip", "COG"):
            require(not track.get("translation"), "changing spine length")
    spine_length = sum(math.hypot(*bones[name]["translation"]) for name in CHAIN[3:])
    header = clip["header"]
    start, end = int(header["startFrame"]), int(header["endFrame"])
    require(0 <= start < end <= 2000 and header["frameRate"] == 60, "motion frame range")
    series = []
    for frame in range(start, end + 1):
        neck, hip = (0, 0, 0), None
        for name in reversed(CHAIN[1:]):
            bone, track = bones[name], tracks[name]
            t = sample(track.get("translation"), frame, bone["translation"])
            q = sample(track.get("rotation"), frame, bone["rotation"], True)
            neck = [a + b for a, b in zip(t, rotate(q, neck))]
            if name == "Hip":
                hip = t
            elif name == "COG":
                hip = [a + b for a, b in zip(t, rotate(q, hip))]
        require(0 < math.dist(hip, neck) <= spine_length + 1e-5, "invalid reconstructed torso")
        series.append((hip[1], neck[1], max(hip[1], neck[1]) + radius,
                       max(math.hypot(p[0], p[2]) for p in (hip, neck)) + radius))
    ranges = {}
    for name, values in zip(("hip_y", "neck_y", "top_y", "horizontal_reach"), zip(*series)):
        ranges[name] = [round(min(values), 4), round(max(values), 4)]
    heights = [p[2] for p in series]
    return dict(name=clip["name"], native_frames=[start, end],
                lowest_top_frame=start + heights.index(min(heights)), **ranges,
                unapplied=[x.split(":", 1)[0] for x in clip["issues"]])


def compile_report(work, game, scratch):
    tool = work / "tools/ReWildTool/bin/Release/net10.0/ReWildTool.exe"
    meta = work / "tools/meta"
    enums = json.loads((meta / "il2cpp_cache.json").read_bytes())["Enums"]
    def enum(key):
        return {x["name"]: x["value"] for x in enums["app.HunterDef." + key]["Items"]}

    indices = enum("BODY_REQUEST_SET_COLLIDER_INDEX")
    require(indices["PRESS_DAMAGE"] == 0, "new PRESS_DAMAGE index")
    flags = {k: v for k, v in enum("STATUS_FLAG").items()
             if k in ("NO_DAMAGE", "NO_DAMAGE_REACTION", "GUARD", "GUARD_POINT", "LASER_GUARD", "DODGE")}
    schema = json.loads((meta / "rszmhwilds.json").read_bytes())

    def batch(items):
        manifest = scratch / "manifest.json"
        manifest.write_text(json.dumps(items), encoding="utf-8")
        subprocess.run([str(tool), "batch", str(manifest), "--game", str(game), "--workspace", str(work)],
                       check=True)

    bank_paths = {k: f"natives/stm/motion/player/{stem}.motbank.4" for k, (stem, _) in BANKS.items()}
    paths = [f"{COLLISION}{kind}.rcol.{v}" for kind in KINDS for v in (28, 38)] + list(bank_paths.values())
    batch([dict(op="raw", path=p, output=str(scratch)) for p in paths])
    raw = {p: (scratch / p).read_bytes() for p in paths}
    report = dict(scope="Local authoring geometry and unblended poses only. No active state or iframe inference.",
                  sha256={p: hashlib.sha256(v).hexdigest() for p, v in raw.items()},
                  resource_indices=indices, status_flags=flags, normal_damage_sets=[1, 2], collision={},
                  poses_root_local={})
    for kind in KINDS:
        a, b = (collision(raw[f"{COLLISION}{kind}.rcol.{v}"], kind, schema) for v in (28, 38))
        require(a == b, f"RCOL version mismatch for {kind}")
        report["collision"][kind] = a
    del schema
    top = report["collision"]["plbody"]["capsules"][1]
    require(top["joints"] == ["Neck_1", "Hip"] and top["a"] == top["b"] == [0, 0, 0],
            "upper volume changed, cannot apply pose ranges")
    for key, (_, ids) in BANKS.items():
        path = motion_path(raw[bank_paths[key]], key)
        output = scratch / f"bank-{key}.json"
        batch([dict(op="mot", path=path, output=str(output))])
        with output.open("rb") as source:
            pak = re.search(rb'"sourcePak": "([^"]+)"', source.read(4096))
        require(pak is not None, "missing source PAK")
        with closing(read_clips(output, ids)) as clips:
            poses = {str(c["motionNumber"]): pose_range(c, top["radius"]) for c in clips}
        report["poses_root_local"][str(key)] = dict(path=path, pak=pak[1].decode(), motions=poses)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tools", type=Path, required=True, help="ReWild workspace containing tools/")
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path(__file__).with_suffix(".json"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="orange-hunter-volume-") as tmp:
        report = compile_report(args.tools, args.game, Path(tmp))
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n",
                           encoding="utf-8")
    print(args.output)


if __name__ == "__main__":
    main()
