"""Index Rey Dau's physical attack geometry and MOT request keys, offline.

Use --game and --tools to read the installed .38 and .28 variants in memory,
or pass both exported RCOL paths. --review uses just the generated JSON + logs.
"""

import argparse
import base64
from collections import Counter, defaultdict
from hashlib import sha256
import json
import math
import mmap
import os
from pathlib import Path
import struct
import subprocess
from uuid import UUID


HERE = Path(__file__).resolve().parent
VIRTUAL = "natives/stm/gamedesign/enemy/em0156/00/collision/collider/em0156_00_attack.rcol."
KINDS = {1: "sphere", 3: "capsule", 4: "continuous_capsule"}
DEFAULT_FILTER = [-1, 0, 0, 0, 0, 0, 0]
MASK = 0xffffffff


def require(ok, message):
    if not ok:
        raise ValueError(message)


def joint_hash(name):
    """RE MurmurHash3 x86_32, UTF-16LE, case sensitive, seed 0xffffffff."""
    data = name.encode("utf-16-le")
    h = MASK
    for pos in range(0, len(data), 4):
        word = int.from_bytes(data[pos:pos+4], "little") * 0xcc9e2d51 & MASK
        h ^= ((word << 15) | (word >> 17)) * 0x1b873593 & MASK
        if pos + 4 <= len(data):
            h = (((h << 13) | (h >> 19)) * 5 + 0xe6546b64) & MASK
    h ^= len(data)
    h = (h ^ h >> 16) * 0x85ebca6b & MASK
    h = (h ^ h >> 13) * 0xc2b2ae35 & MASK
    return h ^ h >> 16


def at(raw, pos, fmt):
    size = struct.calcsize("<" + fmt)
    require(0 <= pos <= len(raw) - size, f"RCOL bounds at byte {pos}")
    return struct.unpack_from("<" + fmt, raw, pos)


def read(raw):
    """Read the common .28/.38 geometry. Do not infer enabled sides from status."""
    require(at(raw, 0, "4s7I") == (b"RCOL", 14, 250, 32, 16, 15, 1, 0),
            "unexpected Rey body RCOL header")
    group_base, data, requests, tags, strings = at(raw, 48, "5Q")
    cursor = group_base + 80 * 14
    size, = at(raw, 32, "I")
    require(group_base == 112 and cursor + 160 * 302 == data
            and requests == ((data + size + 15) & ~15)
            and requests + 16 * 48 + 14 * 6 * 16 == tags
            and tags + 16 == strings < len(raw), "unexpected RCOL offsets")

    def text(pointer, expected):
        require(strings <= pointer < len(raw) and not pointer % 2, "joint/tag pointer")
        end = pointer
        while end + 2 <= len(raw) and raw[end:end+2] != b"\0\0":
            end += 2
        require(end + 2 <= len(raw), "unterminated joint/tag")
        name = raw[pointer:end].decode("utf-16-le")
        require(joint_hash(name) == expected, f"joint/tag hash mismatch {name!r}")
        return name

    def shape(pos, slot, extra):
        name, index, layer, attr, skip, kind, ignore, reserved, a, b, ha, hb = at(
            raw, pos + 24, "8I2Q2I")
        require((index, layer, attr, skip, reserved) ==
                (int(extra), 0, MASK, 0, 0) and ignore in (0, 1),
                f"unexpected shape flags at {pos}")
        ja, jb = text(a, ha), text(b, hb)
        require(kind in KINDS and ja and bool(jb) == (kind != 1), "shape type or joint")
        # Nine significant digits round trip to the original binary32 values.
        d = [float(format(v, ".9g")) for v in at(raw, pos + 80, "20f")]
        radius = d[3] if kind == 1 else d[8]
        require(all(math.isfinite(x) for x in d) and 0 < radius < 30, "shape dimensions")
        if kind == 1:
            require(not any(d[4:]), "sphere padding")
        else:
            require(d[3] == d[7] == 0 and d[8:12] == [radius] * 4
                    and not any(d[12:]), "capsule layout")
        row = dict(slot=slot, kind=KINDS[kind], radius=radius, joint_a=ja, hash_a=ha,
                   offset_a=d[:3], dual_joint=bool(jb and ha != hb), ignore_tag_bits=ignore)
        if name != joint_hash(""):
            row["name_hash"] = name
        if jb:
            row.update(joint_b=jb, hash_b=hb, offset_b=d[4:7])
        return row

    tag_ptr, tag_hash = at(raw, tags, "QI")
    result = dict(ignore_tags=[text(tag_ptr, tag_hash)], requests={}, groups={})
    mask_base = requests + 16 * 48
    for group in range(14):
        offset = group_base + group * 80
        name_hash, count, extra, masks, start, reserved, mask, layer = at(
            raw, offset + 24, "4I3Q16s")
        require(start == cursor and count > 0 and extra in (0, count)
                and start + (count + extra) * 160 <= data and not reserved,
                f"group {group} shape span")
        require(masks == 6 and mask == mask_base, "group mask span")
        collision = dict(layer_guid=str(UUID(bytes_le=layer)), mask_guids=[
            str(UUID(bytes_le=bytes(raw[k:k+16]))) for k in range(mask, mask + 96, 16)])
        require(result.setdefault("collision", collision) == collision, "nonuniform masks")
        primary = [shape(start + k * 160, k, False) for k in range(count)]
        secondary = []
        for k in range(extra):
            first, second = start + k * 160, start + (count + k) * 160
            require(raw[first:first+16] == raw[second:second+16], "unpaired extra shape")
            secondary.append(shape(second, count+k, True))
        result["groups"][str(group)] = dict(name_hash=name_hash, primary=primary, extra=secondary)
        cursor += 160 * (count + extra)
    require(cursor == data, "unaccounted shapes")

    next_object = 0
    for slot in range(16):
        rid, gid, attack, first, status, index, _, _, name_hash, _ = at(
            raw, requests + 48 * slot, "6I2Q2I")
        require(rid < 16 and str(rid) not in result["requests"] and gid < 14
                and index == slot, "request identity")
        group = result["groups"][str(gid)]
        require(attack == next_object and first == attack + 1 and
                status == (2 if group["extra"] else 0), "request object span or flags")
        next_object = first + len(group["primary"])
        result["requests"][str(rid)] = dict(slot=slot, group=gid, status=status,
                                            name_hash=name_hash, attack_object=attack,
                                            first_shape_object=first)
    require(next_object == 266, "incomplete RSZ mapping")
    return result


def shape_for(table, request, slot):
    """Lookup a zero-based resource-1 collidable slot. Enabled is a separate check."""
    group = table["groups"][str(table["requests"][str(request)]["group"])]
    primary = group["primary"]
    if not 0 <= slot < len(primary) + len(group["extra"]):
        raise IndexError(slot)
    return primary[slot] if slot < len(primary) else group["extra"][slot-len(primary)]


def read_params(raw, schema, *, expected_counts=(266, 446)):
    """Walk only the .38 RSZ types using local field definitions and exact CRCs."""
    data, = at(raw, 56, "Q")
    size, = at(raw, 32, "I")
    buf = raw[data:data+size]
    magic, version, objects, count, external, types, values, _ = at(buf, 0, "4s3I4Q")
    require((magic, version, objects, count, external) == (b"RSZ\0", 16, *expected_counts, 0)
            and 48 + 4 * objects <= types and types + 8 * count <= values <= size,
            "unsupported collision RSZ")
    indices = at(buf, 48, f"{objects}I")
    require(len(set(indices)) == objects and min(indices) > 0 and max(indices) < count,
            "RSZ object index")
    ids = [at(buf, types + k*8, "II") for k in range(count)]
    require(ids[0] == (0, 0), "RSZ null instance")
    # Load just the matching entries of the large local RSZ schema.
    fields = {}
    with schema.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as meta:
        for key, crc in sorted(set(ids[1:])):
            start = meta.find(f'"{key:x}": {{'.encode())
            require(start >= 0, f"unknown class {key:x}")
            entry, _ = json.JSONDecoder().raw_decode(
                meta[start:start+65536].decode("utf8", errors="ignore").split(": ", 1)[1])
            require(int(entry["crc"], 16) == crc, f"RSZ schema CRC mismatch {key:x}")
            fields[key] = entry["name"], entry["fields"]
    rows = [None]
    pos = values
    for key, crc in ids[1:]:
        name, layout = fields[key]
        row = {"class": name}
        for field in layout:
            align, width, kind = field["align"], field["size"], field["type"]
            pos = (pos + align-1) // align * align
            if kind == "String" or field["array"]:
                n, = at(buf, pos, "I")
                pos += 4 + n * (2 if kind == "String" else width)
            else:
                fmt = {"Bool": "B", "F32": "f", "S32": "i", "U32": "I"}.get(kind)
                if fmt:
                    row[field["name"]], = at(buf, pos, fmt)
                pos += width
            require(pos <= size, "RSZ field outside data")
        rows.append(row)
    require(pos == size, "RSZ trailing data")
    return [rows[k] for k in indices]


def bind_params(table, rows):
    """RSZ has one object per primary slot per request, including shared groups."""
    for req in table["requests"].values():
        attack = rows[req["attack_object"]]
        require(attack["class"] == "app.col_user_data.AttackParamEm"
                and attack["RequestSetIndex"] == req["slot"], "attack RSZ identity")
        req["attack"] = {key: attack[key] for key in (
            "_Attack", "_GuardType", "_VersusGuardPower", "_MultiHitTimer",
            "_AttackFilterType", "_IsParryBreak", "_IsTechGuardBreak")}
        first = req["first_shape_object"]
        count = len(table["groups"][str(req["group"])]["primary"])
        req["enchant_parts"] = []
        for item in rows[first:first+count]:
            require(item["RequestSetIndex"] == req["slot"], "shape RSZ identity")
            if item["class"] == "app.col_user_data.ShapeParamEm0156":
                require(not any(item[k] for k in ("_IsCylinder", "_EnableDynamicShape",
                            "_AdjustRate", "_EnableAngleLimit")), "nonstatic shape settings")
                req["enchant_parts"].append(item["_EnchantParts"])
            else:
                require(item["class"] == "via.physics.RequestSetColliderUserData",
                        "unknown shape class")
                req["enchant_parts"].append(None)


def bind_motion(table, motions):
    """Pair observed MOT key patterns. Never bridge distinct pulses or infer tree states."""
    windows = defaultdict(list)
    for key, motion in motions.items():
        for track_id, track in enumerate(motion.get("timing", [])):
            if track["kind"] != "body_contact":
                continue
            keys = track["request_keys"]
            require(keys and len(keys) % 2 == 0 and motion["kind"] == "MotFile"
                    and [k[0] for k in keys] == track["range_keys"], f"range keys {key}")
            on = [(k[0], k[3]) for k in track["on_keys"] if k[3] != 2]
            masks = {str(i): mask for i, mask in enumerate(track["filters"])
                     if mask != DEFAULT_FILTER}
            require(len(on) == len(keys), f"on keys {key}")
            for k in range(0, len(keys), 2):
                (start, request), (end, close) = keys[k:k+2]
                require(request == close and str(request) in table["requests"]
                        and 0 <= start < end and (not k or keys[k-1][0] < start)
                        and on[k:k+2] == [(start, 3), (end, 7)], f"body span {key}")
                windows[key].append(dict(request=request, start_frame=start, end_frame=end,
                                         clip_frames=motion["frames"], fps=motion["fps"],
                                         source=track["source"], track=track_id,
                                         filter_count=len(track["filters"]), masks=masks))
    table["motion_windows"] = dict(windows)


def build(blobs, schema, motion_path):
    table = read(blobs[38])
    require(table == read(blobs[28]), ".28/.38 body geometry differs")
    bind_params(table, read_params(blobs[38], schema))
    motion_data = motion_path.read_bytes().replace(b"\r\n", b"\n")
    bind_motion(table, json.loads(motion_data)["motions"])
    return dict(schema=1, source=VIRTUAL, sha256={str(k): sha256(blobs[k]).hexdigest()
                for k in (38, 28)}, motion_sha256_lf=sha256(motion_data).hexdigest(),
                **table)


def load_game(game, tools):
    script = r"""
$ErrorActionPreference = 'Stop'
$bin = Join-Path $env:ORANGE_MOTION_TOOLS 'tools/ReWildTool/bin/Release/net10.0'
foreach($f in 'ZstdSharp.dll','Standart.Hash.xxHash.dll','REE-Lib.dll','ReExtractor.Core.dll','ReWildTool.dll'){
    $assembly = [Reflection.Assembly]::LoadFrom((Join-Path $bin $f))
}
$paks = [Activator]::CreateInstance($assembly.GetType('ReWildTool.WildsPakStack'),$true)
$paks.AddGameDir($env:ORANGE_MOTION_GAME,$false)
foreach($v in 38,28){
    $src = ''
    $s = $paks.ReadFile($env:ORANGE_BODY_PATH+$v,[ref]$src)
    $mem = [IO.MemoryStream]::new()
    try {
        $s.CopyTo($mem)
        [Console]::WriteLine([Convert]::ToBase64String($mem.ToArray()))
    } finally { $s.Dispose(); $mem.Dispose() }
}
"""
    env = dict(os.environ, ORANGE_MOTION_GAME=str(game), ORANGE_MOTION_TOOLS=str(tools),
               ORANGE_BODY_PATH=VIRTUAL)
    lines = subprocess.check_output(["pwsh", "-NoProfile", "-Command", script], env=env).splitlines()
    require(len(lines) == 2, "expected two game assets")
    return {v: base64.b64decode(line, validate=True) for v, line in zip((38, 28), lines)}


def review(table, paths):
    """Count observations, not hits. Keep transition frames and partial reads visible."""
    stats, sides = Counter(), defaultdict(Counter)
    timing = Counter(before=0, within=0, after=0, unavailable=0)
    max_lag = 0
    for path in paths:
        with path.open("rb") as f:
            for line in f:
                if b'"body_attack_set"' not in line:
                    continue
                obs = json.loads(line)["obs"]
                diag = obs.get("body_attack_diag") or {}
                if (obs.get("target_id") != 23 or obs.get("body_attack_resource") != 1
                        or diag.get("state") != "enabled" or diag.get("tracked") != 1):
                    continue
                stats["rows"] += 1
                key = f"{obs.get('motion_bank_id')}/{obs.get('motion_id')}"
                req, idx = obs.get("body_attack_set"), obs.get("body_attack_index")
                matches = [w for w in table["motion_windows"].get(key, []) if w["request"] == req]
                if not matches:
                    stats["request_not_in_motion"] += 1
                    continue
                stats["request_in_motion"] += 1
                frame = obs.get("action_frame")
                if frame is None or len(matches) != 1:
                    timing["unavailable"] += 1
                elif frame < matches[0]["start_frame"]:
                    timing["before"] += 1
                elif frame > matches[0]["end_frame"]:
                    timing["after"] += 1
                    max_lag = max(max_lag, frame - matches[0]["end_frame"])
                else:
                    timing["within"] += 1
                group = table["groups"][str(table["requests"][str(req)]["group"])]
                n, extra = len(group["primary"]), len(group["extra"])
                if diag.get("candidates") != n + extra or diag.get("readable") != n + extra:
                    stats["candidate_count_mismatch"] += 1
                    continue
                if obs.get("body_attack_shapes") != n:
                    stats["active_count_differs"] += 1
                if idx is None or not 0 <= idx < n + extra:
                    stats["unknown_index"] += 1
                elif extra:
                    sides[f"{key} request {req}"]["primary" if idx < n else "extra"] += 1
    return {"observations": dict(stats), "action_frame": dict(timing),
            "max_frames_past_end_key": round(max_lag, 3), "nearest_slot": dict(sides)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", type=Path)
    parser.add_argument("--game", type=Path, default=None)
    parser.add_argument("--tools", type=Path, default=None)
    parser.add_argument("--motion", type=Path, default=HERE/"rey_motion.json")
    parser.add_argument("--output", type=Path, default=HERE/"rey_body_geometry.json")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--review", nargs="+", type=Path)
    args = parser.parse_args()
    if args.review:
        print(json.dumps(review(json.loads(args.output.read_bytes()), args.review), indent=2))
        return
    if not args.tools or not args.paths and not args.game:
        parser.error("Provide --tools and either --game or both local RCOL paths")
    if args.paths:
        require(len(args.paths) == 2 and {p.suffix for p in args.paths} == {".28", ".38"},
                "pass one .38 and one .28 file")
        blobs = {int(p.suffix[1:]): p.read_bytes() for p in args.paths}
    else:
        blobs = load_game(args.game, args.tools)
    table = build(blobs, args.tools/"tools/meta/rszmhwilds.json", args.motion)
    if args.check:
        require(table == json.loads(args.output.read_bytes()), "geometry index differs")
    else:
        text = json.dumps(table, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
        text = text.replace('{"slot":', '\n{"slot":').replace('{"request":', '\n{"request":')
        args.output.write_text(text+"\n", encoding="utf-8")
    shapes = [row for g in table["groups"].values() for row in g["primary"] + g["extra"]]
    print(len(table["requests"]), "requests,", len(table["groups"]), "groups,",
          Counter(row["kind"] for row in shapes),
          sum(len(v) for v in table["motion_windows"].values()), "motion windows")


if __name__ == "__main__":
    main()
