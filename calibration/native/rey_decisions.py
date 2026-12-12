"""Rebuild the local em0156_00 decision evidence. Never starts or attaches to the game."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

if __package__:
    from .motion import PAK_READER
else:
    from motion import PAK_READER

ZERO = "00000000-0000-0000-0000-000000000000"

SOURCE = PAK_READER + r"""
function Get-ReyDigest($stream) {
    $stream.Position=0
    $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant()
    $stream.Position=0
    return $hash
}

function Read-ReyUserAsset($path) {
    $file=read_rsz $path
    $src=''
    $stream=$paks.ReadFile($path,[ref]$src)
    try {
        if($src -ne $file.pak){throw "Inconsistent asset source for $path"}
        $file.sha256=Get-ReyDigest $stream
        return $file
    } finally {$stream.Dispose()}
}

function Get-DecisionTracks($clips) {
    $ci=-1
    foreach($clip in $clips) {
        $ci++
        $ti=-1
        foreach($track in $clip.ClipEntry.Tracks){
            $ti++
            if (!$track.Name -or $track.Name -notmatch '^app\.motion_track\.Em(0156_00)?MotionTrack\.(TargetPosRefresh|DisableChain|RotAdjustTargetRange|MotSpeedScale|MotionTrimming|PosAdjustTargetDynamic|MotTransScaleTargetDynamic|EnchantFulgurite|ForceMaxRailgunCharge)$'){continue}
            $o=[ordered]@{clip=$ci;track=$ti;name=$track.Name;track_names=@($clip.ClipEntry.Tracks.Name);fields=@()}
            $o.filter=@(foreach($d in $clip.TrackData){
                ,@($d.id,$d.filter0,$d.filter1,$d.filter2,$d.invalidFilter0,$d.invalidFilter1,$d.invalidFilter2)
            })
            $o.fields=@(foreach($p in $track.Properties){
                $i=$p.Info
                [ordered]@{name=$i.FunctionName;type="$($i.DataType)";start=$i.startFrame;end=$i.endFrame;keys=@(foreach($k in $p.Keys){
                    ,@($k.frame,$k.value,[int]$k.flags,$k.uknByte)
                })}
            })
            $o
        }
    }
}
try {
    $bankPath='natives/stm/motion/enemy/em0156/00/em0156_00.motbank.4'
    $src='';$s=$paks.ReadFile($bankPath,[ref]$src)
    try {
        $bankSource=@{path=$bankPath;pak=$src;sha256=(Get-ReyDigest $s)}
        $bank=[ReeLib.MotbankFile]::new([ReeLib.FileHandler]::new($s,$bankPath))
        if(!$bank.Read()){throw 'Invalid MOTBANK'}
        $listEntries=@($bank.MotlistItems)
    } finally {$s.Dispose()}
    $out=@()
    foreach($entry in $listEntries){
        $file='natives/stm/'+$entry.Path.ToLowerInvariant()+'.992'
        $stream=$paks.ReadFile($file,[ref]$src)
        try {
            $hash=Get-ReyDigest $stream
            $list=[ReeLib.MotlistFile]::new([ReeLib.FileHandler]::new($stream,$file))
            if(!$list.Read()){throw "Invalid motion list $file"}
            $motions=@(foreach($e in $list.Motions) {
                $f=$e.MotFile
                $row=[ordered]@{id=$e.motNumber;kind=$f.GetType().Name;name=$f.Name;flags=[int]$e.flags}
                if($row.kind -eq 'MotFile'){
                    $row.frames=$f.Header.frameCount
                    $row.fps=$f.Header.FrameRate
                    $row.embedded=@(Get-DecisionTracks $f.Clips)
                }elseif($row.kind -eq 'MotTreeFile'){
                    $row.children=@(foreach($remap in $f.MotionIDRemaps){$remap.ToString()})
                }
                $row.override=@(Get-DecisionTracks $e.OverrideClips)
                if($row.embedded.Length -or $row.override.Length -or $row.children.Length){$row}
            })
            if ($motions.Length){$out+=@{bank=$entry.BankID;path=$file;pak=$src;sha256=$hash;motions=$motions}}
        }finally{$stream.Dispose()}
    }

    $assets=@{}
    $root='natives/stm/gamedesign/enemy/em0156/00/'
    foreach($key in 'action/actionid','action/actionparam','btable/btablevariable','btable/btable_combat',
        'btable/btable_commonattack','data/param_unique','data/param_uniqueleveledvalue','data/param_combat',
        'data/param_legendary','data/param_angry','data/param_stamina','data/param_attackareaparam',
        'data/param_actiondictionary','shell/shelllist'){
        $dir,$name=$key.Split('/')
        $assets[$name]=Read-ReyUserAsset ($root+$dir+'/em0156_00_'+$name+'.user.3')
    }
    foreach($spec in $assets.shelllist.data._DataList){
        $p='natives/stm/'+$spec._ShellPackage._MainParam.'$userdataPath'.ToLowerInvariant()+'.3'
        $name=($p.Split('/')[-1]).Replace('em0156_00_','').Replace('.user.3','')
        if(!$assets.ContainsKey($name)){$assets[$name]=Read-ReyUserAsset $p}
    }
    $data=@{assets=$assets;libraries=$out;bank=$bankSource}
    [Console]::WriteLine('REY_DATA '+($data|ConvertTo-Json -Depth 70 -Compress))
} finally {$paks.Dispose()}
"""


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def short(record):
    return record["$type"].rsplit(".", 1)[-1]


def walk(node):
    if isinstance(node, dict):
        yield node
        for child in node.values():
            yield from walk(child)
    elif isinstance(node, list):
        for child in node:
            yield from walk(child)


def native(value, enums):
    if isinstance(value, list):
        return [native(v, enums) for v in value]
    if not isinstance(value, dict):
        return value
    if "enum" in value:
        return value["enum"]
    if "_Value" in value and set(value) <= {"$type", "$index", "_Value"}:
        # Only typed field wrappers carry a reliable enum name. Quest rank
        # uses a custom cEditFieldEnumQuest and is intentionally left numeric.
        cls = value["$type"]
        if "cEditFieldEnum" in cls and "<" in cls:
            return enums[cls.split("<", 1)[1].removesuffix(">")][value["_Value"]]
        return native(value["_Value"], enums)
    return {k.lstrip("_"): native(v, enums) for k, v in value.items() if not k.startswith("$")}


def predicate(arg, enums, variables):
    cmd = short(arg)
    if cmd == "ConditionCommandArg":
        return [{"hash": str(item["_ArgumentCommandHash"]),
                 "command": short(item["_ArgumentCommandArgument"]),
                 "spec": predicate(item["_ArgumentCommandArgument"], enums, variables)}
                for item in arg["argumentCommands"]]
    if cmd == "cSetDestArg":
        return {"EditCategory": native(arg["_EditCategory"], enums)}
    if cmd in ("cCheckSelfTypeArg", "cCheckStatusArg"):
        # These records include *all* inactive editor defaults (angry, poison,
        # stage, etc.). Only the field named by EditCategory is a predicate.
        category = native(arg["_EditCategory"], enums)
        if category == "STAND_STATE":
            holder = native(arg["StandState"]["_EditState"], enums)
            return {category: [holder["STRUCT__Value_Type"], holder["STRUCT__Value_Value"]]}
        key = {"STATUS": "Status", "BAD_CONDITION": "BadConditions", "AI_STATE": "AIState",
               "LEGENDARY_ID": "LegendaryID", "QUEST_RANK": "QuestRank"}[category]
        return {category: native(arg[key]["_EditArg"], enums)}
    values = native(arg, enums)
    if "TargetVariableIndex" in values:
        guid = values.pop("TargetVariableIndex")
        values["variable"] = variables[guid]
    return values


def decision_tables(obj, enums, actions):
    variables = {}
    by_guid = {}
    for kind in ("Timer", "Bool"):
        for i, v in enumerate(obj["btablevariable"][kind+"ValueInfoList"]):
            name = kind.lower() + str(i)
            guid = v["InstanceGUID"]
            require(guid not in by_guid, "duplicate variable GUID")
            by_guid[guid] = name
            variables[name] = {"guid": guid, "default": v["_DefaultValue"], "life": v["_Life"]["enum"]}

    tables = {}
    for key in ("combat", "commonattack"):
        src = obj["btable_"+key]
        args = src["_CommandArgArray"]
        checks = defaultdict(dict)
        skipped = defaultdict(list)
        for index, arg in enumerate(args):
            cmd = short(arg)
            if cmd == "cSelectActionArg":
                select = native(arg, enums)
                require(select["EditAssetIndex"] == 0, "external action table")
                token = (select["EditActionGuid"], select["EditBranchedParamGuid"])
                actions[token]["selectors"].setdefault(key, []).append(index)
            elif cmd == "cSetSkipActionTblArg":
                imports = arg["_SkipActionTblList"]["_Value"]["_ImportTableIndexList"]
                block = []
                for ref in imports:
                    table, child = ref["_EditImportBTableGuid"].split("|")
                    require(table == obj["btable_commonattack"]["_ThisGuid"], "unexpected skip import")
                    block.append(child)
                skipped[tuple(block)].append(index)
            else:
                sig = predicate(arg, enums, by_guid)
                group = checks[cmd].setdefault(json.dumps(sig, sort_keys=True), {"spec": sig, "args": []})
                group["args"].append(index)

        table = {"export": src["_ExportBTableType"], "uses_export": src["_UseExportArgData"],
                 "rows": len(src["_Tables"]["_DataArray"]), "guid": src["_ThisGuid"],
                 "imports": [x["$userdataPath"] for x in src["_ImportBTableList"]],
                 "counts": dict(Counter(short(a) for a in args)),
                 "predicates": {k: list(v.values()) for k, v in checks.items()}}
        if skipped:
            # GUIDs here identify imported sub-tables, not actions.
            table["skips"] = [{"subtables": list(group), "args": ids} for group, ids in skipped.items()]
        tables[key] = table
    return variables, tables


def action_index(obj):
    names = {row["_InstanceGuid"]: row["_Class"] for row in obj["actionid"]["_ActionIDArray"]["_DataArray"]}
    params = obj["actionparam"]
    routes = {}
    end_distance = []
    pairs = zip(params["_ActionClassList"], params["_ActionInfoList"], params["_BranchedParamsList"], strict=True)
    for i, (base, info, variants) in enumerate(pairs):
        guid = info["_ActionGuid"]
        require(short(base) == names[guid], "action name mismatch")
        for branch, item in enumerate([None] + variants["_Params"], start=-1):
            action = item["_ActionClass"] if item else base
            variant = item["_Guid"] if item else ZERO
            require(short(action) == names[guid] and (guid, variant) not in routes, "ambiguous branch")
            parts = [s["Data"] for s in action["_ActionComponentArray"]["_ElementList"]]
            route = {"row": i, "class": names[guid], "action_guid": guid, "variant": branch,
                     "filters": [[f["STRUCT__ID_PageNo"], f["STRUCT__ID_FilterNo"]]
                                 for f in action["_MotionSequenceFilters"]],
                     "components": [short(p) for p in parts if short(p) in
                                    ("acRequestAction", "acComponentSequence", "acRailgun", "acSpark")],
                     "costs": {short(p): p["_Cost"] for p in parts if "_Cost" in p},
                     "sub_stamina": action["_SubStamina"], "sub_hate": action["_SubHate"],
                     "selectors": {}}
            if item:
                route["variant_guid"] = variant
            for s in walk(action):
                if "_ActionEndThresholdDist" in s:
                    end_distance.append({"row": i, "class": names[guid], "component": short(s),
                                         "threshold": s["_ActionEndThresholdDist"]})
            routes[(guid, variant)] = route
    return names, routes, end_distance


def stage_data(obj, enums):
    level_names = enums["app.Em0156Def.UniqueLeveledValueCategory_Fixed"]
    resources = {}
    for index, item in enumerate(native(obj["param_uniqueleveledvalue"], enums)["ValueDataList"]):
        resources[level_names[item["CategoryID"]]] = {
            "row": index, "id": item["CategoryID"], "max": item["MaxValue"],
            "thresholds": [t["Threshold"] for t in item["LevelDataList"]],
            "initial": item["InitValueLotData"], "sub_level_diff": item["SubLebelDiffValue"]}
    unique = native(obj["param_unique"], enums)
    require(unique["GenusInfo"] == unique["SpeciesInfo"], "different unique parameter banks")
    combat = native(obj["param_combat"]["CombatValue"], enums)
    rates = {k: v for k, v in obj["param_legendary"].items() if any(s in k for s in
             ("MotionSpeed", "StaminaSubRate", "AttackRate", "AddVersusGuardPower"))}
    return {"resources": resources, "unique": unique["SpeciesInfo"], "legendary": rates,
            "angry": native(obj["param_angry"], enums), "stamina": native(obj["param_stamina"], enums),
            "hate": {k: v for k, v in combat.items() if k.endswith("RangeHateDatas")}}

def shell_data(obj, enums):
    raw = obj["shelllist"]["_DataList"]
    ids = {r["_ShellPackage"]["_ShellNameHash"]: r["_FixedID"] for r in raw}
    require(len(raw) == len(ids) == len(set(ids.values())), "shell identity collision")
    shells = {}
    for i, row in enumerate(raw):
        shell_id = row["_FixedID"]
        pkg = row["_ShellPackage"]
        ref = Path(pkg["_MainParam"]["$userdataPath"]).stem.lower().removeprefix("em0156_00_")
        params = native(obj[ref], enums)["ShellMiniParams"]
        common, = [p for p in params if p["MiniParamtype"] == "COMMON"]
        entry = {"index": i, "source": ref, "name": enums["app.Em0156_00Shell.FixedID"].get(shell_id),
                 "hash": pkg["_ShellNameHash"], "collision": pkg["_AttackCollisionID"],
                 "life_s": common["LifeSec"], "hit_on_s": common["HitOnSec"], "children": []}
        for j, param in enumerate(params):
            for field in ("TerrainHitShell", "DelayShell", "LifespanShell"):
                if field not in param:
                    continue
                child = param[field]
                edge = {"mini": j, "trigger": field, "id": ids[child["ShellNameHash"]],
                        "passes_hit_id": child["IsPassingHitID"], "count": param["CreateNum"]}
                if field == "DelayShell":
                    edge["delay_s"] = param["DelayTime"]
                    offsets = param["ChildOverrideParam"]["OffsetArray"]
                    edge["local_offsets"] = [p["Value"] if p["HasValue"] else None for p in offsets]
                entry["children"].append(edge)
        shells[shell_id] = entry
    return shells


def terrain_candidates(shells):
    """Only follow explicit terrain -> delay(s) -> lifespan -> collision chains."""
    def after_hit(fixed, path, elapsed, offsets):
        require(fixed not in path, "cyclic shell relation")
        node = shells[fixed]
        path = [*path, fixed]
        for link in node["children"]:
            if link["trigger"] == "DelayShell":
                yield from after_hit(link["id"], path, elapsed + link["delay_s"],
                                     link["local_offsets"] or offsets)
            elif link["trigger"] == "LifespanShell":
                effect = shells[link["id"]]
                if effect["collision"] >= 0:
                    yield {"ids": [*path, link["id"]], "warning_s": round(elapsed, 5),
                           "attack_s": round(elapsed + node["life_s"] + effect["hit_on_s"], 5),
                           "local_offsets": offsets}

    return [wave for source, node in sorted(shells.items()) for link in node["children"]
            if link["trigger"] == "TerrainHitShell"
            for wave in after_hit(link["id"], [source], 0, [])]


def area_bindings(obj, names, shells):
    # AttackArea's shell value indexes the array. ShellCreatorInfo's ShellListNo
    # instead names a FixedID. In particular, array index 25 points to ID 28.
    by_index = {s["index"]: fixed for fixed, s in shells.items()}
    result = []
    for i, pack in enumerate(obj["param_attackareaparam"]["attackAreaDataList"]):
        joined = defaultdict(set)
        for group_no, group in enumerate(pack["DataPack"]):
            for box in group["_DataList"]:
                if not box["STRUCT_ShellIndex__HasValue"]:
                    continue
                slot = box["STRUCT_ShellIndex__Value"]
                fixed = by_index[slot]
                request = box["STRUCT_RequestSetID__Value"]
                require(box["STRUCT_RequestSetID__HasValue"] and shells[fixed]["collision"] == request,
                        "shell request does not match listed collision")
                joined[slot, fixed, request].add(group_no)
        if joined:
            result.append({"row": i, "class": names[pack["ActionGuid"]],
                           "valid_bit": pack["ActionValidAdditionalBit"]["enum"],
                           "this_bit": pack["ThisAdditionalBit"]["enum"],
                           "shells": [{"slot": slot, "id": fixed, "collision": req, "groups": sorted(groups)}
                                      for (slot, fixed, req), groups in joined.items()]})
    return result


def spans(fields, *keys):
    """Pair identical numeric property endpoints only, independent of Bool decoding."""
    columns = [fields[k] for k in keys]
    times = [row[0] for row in columns[0]]
    require(len(times) % 2 == 0 and all([r[0] for r in c] == times for c in columns), "unpaired motion keys")
    for j in range(0, len(times), 2):
        require(times[j] < times[j+1] and all(c[j][1] == c[j+1][1] for c in columns), "curved motion keys")
        yield [times[j], times[j+1], *(c[j][1] for c in columns)]


def motion_evidence(libraries):
    motions = {}
    counts = Counter()
    tail_tags = Counter()
    for lib in libraries:
        for motion in lib["motions"]:
            key = f"{lib['bank']}/{motion['id']}"
            require(key not in motions, "duplicate motion")
            out = {"refresh": [], "turn": [], "shift": [], "speed": [], "tracks": []}
            for source in ("embedded", "override"):
                for track in motion.get(source, []):
                    kind = track["name"].rsplit(".", 1)[-1]
                    counts[kind] += 1
                    fields = {f["name"]: f["keys"] for f in track["fields"]}
                    if kind == "DisableChain":
                        tail_tags.update(v[1] for v in fields["_TagHash"])
                        continue
                    # Preserve all non-zero masks for this clip. The ordinal among
                    # non-root tracks is a locator, not evidence of live activation.
                    ordinal = track["track"] - 1
                    filters = track["filter"]
                    names = track["track_names"]
                    require(names[0] == "Root" and len(names) == len(filters)+1 and
                            names[ordinal+1] == track["name"] and ordinal >= 0, "motion clip layout")
                    codes = [[k[0], k[3]] for k in fields["_IsInRange"]]
                    record = {"kind": kind, "at": [source, track["clip"], ordinal], "range_codes": codes}
                    masks = [[i, *v] for i, v in enumerate(filters) if any(v[1:])]
                    if masks:
                        record["clip_masks"] = masks
                    if kind == "TargetPosRefresh":
                        out["refresh"].extend(f for f, code in codes if code in (3, 33))
                    elif kind == "RotAdjustTargetRange" and "_MaxAngle" in fields:
                        out["turn"].extend(spans(fields, "_MaxAngle"))
                        record["pass_target"] = fields["_PassTargetAction"][0][1]
                    elif kind in ("PosAdjustTargetDynamic", "MotTransScaleTargetDynamic"):
                        slot = "shift" if kind == "PosAdjustTargetDynamic" else "travel_scale"
                        out.setdefault(slot, []).extend(spans(fields, "_MinDist", "_MaxDist"))
                        if "_MoveMode" in fields:
                            record["mode"] = fields["_MoveMode"][0][1]
                    elif kind == "MotSpeedScale":
                        out["speed"].extend([a, b, scale, filters[ordinal][1:]]
                                            for a, b, scale in spans(fields, "_Scale"))
                    elif kind == "EnchantFulgurite":
                        # A pair of boundary keys is not two resource grants.
                        record["keys"] = {name: [r[:2] for r in values] for name, values in fields.items()
                                          if name in ("_Parts", "_Value", "_RailgunChargeValue")}
                    elif kind == "MotionTrimming":
                        record["action_guids"] = sorted({k[1] for k in fields["_ActionGuid"] if k[1] != ZERO})
                    out["tracks"].append(record)
            if out["tracks"]:
                motions[key] = out
    return motions, dict(counts), dict(tail_tags)


def tree_evidence(libraries, motions):
    """Keep only values shared by every direct leaf. Do not choose a child."""
    trees = {}
    for lib in libraries:
        for motion in lib["motions"]:
            children = []
            for pair in motion.get("children", []):
                child, bank = pair.split(" => ")
                children.append(f"{bank}/{child}")
            if not any(c in motions for c in children):
                continue
            common = {}
            if all(c in motions for c in children):
                for field in ("refresh", "turn", "shift", "speed"):
                    values = motions[children[0]][field]
                    if values and all(motions[c][field] == values for c in children[1:]):
                        common[field] = values
            trees[f"{lib['bank']}/{motion['id']}"] = {"children": children, "common": common}
    return trees


def build(raw, enums):
    assets = raw["assets"]
    obj = {k: v["data"] for k, v in assets.items()}
    names, routes, end_distance = action_index(obj)
    variables, tables = decision_tables(obj, enums, routes)
    shells = shell_data(obj, enums)
    areas = area_bindings(obj, names, shells)
    needed = {r["class"] for r in areas}
    needed.update(r["class"] for r in routes.values() if r["selectors"])
    needed.update(names[p["ActionGuid"]] for p in obj["param_attackareaparam"]["attackAreaDataList"])
    motions, counts, tail_tags = motion_evidence(raw["libraries"])
    sources = {**assets, "bank": raw["bank"], **{"bank_"+str(lib["bank"]): lib for lib in raw["libraries"]}}
    return {
        "schema": 1, "monster": "em0156_00",
        "sources": {k: {f: v[f] for f in ("path", "pak", "sha256")} for k, v in sources.items()},
        "tables": tables, "variables": variables, "stages": stage_data(obj, enums),
        "action_routes": [v for v in routes.values() if v["class"] in needed],
        "end_distance": end_distance,
        "attack_hit_rows": [len(p["_ConditionalActionDataList"]) for p in
                            obj["param_actiondictionary"]["_AttackHitParam"]["_ParamList"]],
        "shells": {str(k): v for k, v in shells.items()}, "area_shells": areas,
        "terrain_candidates": terrain_candidates(shells),
        "motions": motions, "trees": tree_evidence(raw["libraries"], motions),
        "track_counts": counts, "disable_chain_tags": tail_tags,
        "limits": [
            "All source array indices are zero-based. Variant -1 denotes the base action.",
            "Export predicates, timer defaults and action references do not reveal control flow or odds.",
            "Refresh frames derive from range format bytes 3 and 33. Turn and shift use paired property keys.",
            "Tree common fields must agree across all direct candidates. The active leaf and phase are unknown.",
            "Filter masks are retained in file order. A potential motion track may be inactive or interrupted.",
            "Terrain candidates are relative to terrain contact and require each child creation to succeed.",
            "Offset vectors are local. Shell lifetime is not a continuous damage window."
        ]}


def read(game, tools):
    env = dict(os.environ, ORANGE_MOTION_GAME=str(game), ORANGE_MOTION_TOOLS=str(tools))
    with tempfile.TemporaryDirectory(prefix="orange-rey-decisions-") as temp:
        script = Path(temp, "read.ps1")
        script.write_text(SOURCE, encoding="utf-8-sig")
        result = subprocess.run(["pwsh", "-NoProfile", "-File", str(script)], env=env, check=True,
                                stdout=subprocess.PIPE, encoding="utf8")
    raw = json.loads(next(line[9:] for line in result.stdout.splitlines() if line.startswith("REY_DATA ")))
    cache = (tools / "tools/meta/il2cpp_cache.json").read_bytes()
    enums = {k: {e["value"]: e["name"] for e in v["Items"]}
             for k, v in json.loads(cache)["Enums"].items()}
    data = build(raw, enums)
    data["enum_cache_sha256"] = hashlib.sha256(cache).hexdigest()
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--tools", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path(__file__).with_suffix(".json"))
    parser.add_argument("--check", action="store_true", help="Compare the complete local extraction without writing.")
    args = parser.parse_args()
    data = read(args.game, args.tools)
    if args.check:
        require(data == json.loads(args.output.read_bytes()), "extraction differs from the saved evidence")
    else:
        args.output.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True,
                                          allow_nan=False) + "\n", encoding="utf-8")
    print(len(data["sources"]), "sources,", len(data["action_routes"]), "routes,",
          len(data["motions"]), "motions,", len(data["terrain_candidates"]), "conditional waves")


if __name__ == "__main__":
    main()
