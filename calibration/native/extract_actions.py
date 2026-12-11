"""Extract authored Great Sword input and action facts from the installed game archives."""

import argparse
import json
import subprocess
import tempfile
from collections import Counter
from pathlib import Path


ROOT = "natives/stm/gamedesign/"
WP = ROOT + "player/actiondata/wp00/"
GUIDE = ROOT + "common/player/actionguide/actionguidedata_wp00"
ZERO_GUID = "00000000-0000-0000-0000-000000000000"
ASSETS = {
    "ids": WP + "action/wp00_actionid.user.3",
    "wp_common_ids": ROOT + "player/actiondata/wpcommon/action/wpcommon_actionid.user.3",
    "player_ids": ROOT + "player/actiondata/common/action/plcommon_actionid.user.3",
    "actions": WP + "action/wp00_actionparam.user.3",
    "common_actions": WP + "action/wp00common_actionparam.user.3",
    "weapon": WP + "globalparam/wp00globalactionparam.user.3",
    "player": ROOT + "player/actiondata/common/globalparam/playerglobalparam.user.3",
    "btable": WP + "btable/wp00.user.3",
    "btable_pack": WP + "btable/wp00_pack.user.3",
    "routes": GUIDE + ".user.3",
    "always": GUIDE + "always.user.3",
    "names": GUIDE + "name.user.3",
    "names_msg": ROOT + "text/excel_action/actionguidedatanametext_wp00.msg.23",
    "combo_steps": GUIDE + "combodetail.user.3",
    "commands": ROOT + "player/commandlist/pcplayercommandlist.user.3",
    "keys": ROOT + "input/player/player_gamekey_mkb.user.3",
    "raw_keys": ROOT + "input/rawkeydefinition_mkb.user.3",
}


def extract(game, tools_root, scratch):
    manifest = []
    for key, path in ASSETS.items():
        target = scratch / (key + ".json")
        manifest.append({"op": "msg" if path.endswith(".23") else "rsz", "path": path, "output": str(target)})
    manifest_path = scratch / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")
    binary = tools_root / "tools/ReWildTool/bin/Release/net10.0/ReWildTool.exe"
    subprocess.run([str(binary), "batch", str(manifest_path), "--game", str(game),
                    "--workspace", str(tools_root)], check=True)
    return {key: json.loads((scratch / (key + ".json")).read_bytes()) for key in ASSETS}


def enum_map(enums, name):
    return {row["value"]: row["name"] for row in enums[name]["Items"]}


def read_facts(data, enums):
    def root(key):
        return data[key]["objects"][0]

    def enum_name(value):
        return value.get("enum", value["value"]) if isinstance(value, dict) else value

    mkb = enum_map(enums, "app.PlayerKey.MKB")
    mkb_fixed = enum_map(enums, "app.PlayerKey.MKB_Fixed")
    pad_fixed = enum_map(enums, "app.PlayerKey.PAD_Fixed")
    command = enum_map(enums, "app.PlayerCommand.TYPE")
    command_fixed = enum_map(enums, "app.PlayerCommand.TYPE_Fixed")
    raw = {row["_InstanceGuid"]: row["_Name"] for row in root("raw_keys")["_Values"]["_DataArray"]}
    keys = {mkb[row["_Define"]]: [raw.get(guid, guid) for guid in row["_Key"] if guid != ZERO_GUID]
            for row in root("keys")["_Values"] if row["_Define"] in mkb}
    messages = {row["guid"]: row for row in data["names_msg"]["entries"]}
    labels = {}
    by_id = {}
    for row in root("names")["_Values"]:
        symbol = enum_name(row["_Action"])
        msg = messages.get(row["_ActionName"], {})
        labels[symbol] = {"id": row["_Action"]["value"], "zh_CN": msg.get("zh_CN"), "en": msg.get("en")}
        by_id[row["_Action"]["value"]] = symbol

    def inputs(row, input_field, type_field, mapping):
        values = []
        for key, kind in zip(row[input_field], row[type_field], strict=True):
            name = mapping[key["_Value"]]
            if name != "INVALID":
                values.append([name, enum_name(kind)])
        return values

    def guide(row):
        output = {"row": row["_Index"], "buttons": inputs(row, "_Input", "_InputType", pad_fixed),
                  "mkb_override": inputs(row, "_MkbInput", "_MkbInputType", mkb_fixed)}
        fields = {"_Action": "from", "_TransitionAction": "to", "_BeforeChargeAction": "charge_state",
                  "_LStickInput": "left_stick", "_MultiInputType": "combiner",
                  "_IsProgramCall": "program_call", "_IsBeforeCharge": "before_charge",
                  "_ComboID": "combo", "_DetailNo": "step"}
        for field, key in fields.items():
            if field in row:
                output[key] = enum_name(row[field])
        return output

    id_lookup = {}
    for key in ("ids", "wp_common_ids", "player_ids"):
        for row in root(key)["_ActionIDArray"]["_DataArray"]:
            id_lookup[row["_InstanceGuid"]] = row["_Class"]

    classes = []
    for key in ("actions", "common_actions"):
        action_table = root(key)
        for row, info in zip(action_table["_ActionClassList"], action_table["_ActionInfoList"], strict=True):
            name = row["$type"].split(".")[-1]
            if key == "common_actions" and not name.startswith(("cGuard", "cWpOff", "cDodge", "cWpOn")):
                continue
            action_id = info["_ActionGuid"]
            classes.append({"class": row["$type"], "action_guid": action_id, "source": key,
                            "id_asset_class": id_lookup.get(action_id), "rsz_index": row["$index"],
                            "guide": by_id.get(row.get("_ActionGuideID")),
                            "components": [entry["Data"]["$type"] for entry in row["_ActionComponentArray"]["_ElementList"]]})

    tables = {}
    for key in ("btable", "btable_pack"):
        obj = root(key)
        entries = []
        for index, row in enumerate(obj["_CommandArgArray"]):
            if row["$type"] != "app.btable.PlCommand.cPlayerCommandAndRequestActionArg":
                continue
            guid = row["_EditActionGuid"]["_Value"]
            fix = row["_EditArg_1"]["_Value"]
            entries.append({"arg_index": index, "command": command_fixed.get(fix, fix),
                            "asset_index": row["_EditAssetIndex"]["_Value"],
                            "action_guid": guid, "target_class": id_lookup.get(guid)})
        tables[key] = {"uses_exported_arguments": obj["_UseExportArgData"],
                       "export_type": obj["_ExportBTableType"], "explicit_tables": len(obj["_Tables"]["_DataArray"]),
                       "argument_types": dict(Counter(i["$type"].split(".")[-1] for i in obj["_CommandArgArray"])),
                       "combined_command_and_request_rows": entries}

    checkers = {}
    for row in root("commands")["_DataList"]:
        entry = row["_FactoryParam"]
        params = {}
        for field, value in entry.items():
            if field.endswith("_FixID"):
                params[field] = mkb_fixed.get(value, value)
            elif field == "_ThresholdType":
                params[field] = enum_name(value)
        checkers[command.get(row["_CommandType"], str(row["_CommandType"]))] = {
            "factory": entry["$type"].split(".")[-1], "parameters": params}
    weapon = root("weapon")
    charges = {key: {"level_times": value["_Time"], "overheat_time": value["_OverheatTime"],
                     "overheat_level": enum_name(value["_OverheatLevel"])}
               for key, value in weapon.items() if key.startswith("_ChargeParam") and isinstance(value, dict)}
    weapon_fields = {key: value for key, value in weapon.items() if isinstance(value, (int, float))
                     and any(term in key for term in ("Charge", "Guard", "Tackle", "Parry", "KeyLag", "Penetrate"))}
    player_fields = {key: value for key, value in root("player").items()
                     if isinstance(value, (int, float)) and key.startswith(("_KeyLagTime", "_ButtonKeepTime"))}
    return {
        "source": {key: {"path": value["path"], "pak": value["sourcePak"]} for key, value in data.items()},
        "charge_profiles": charges, "weapon_fields": weapon_fields, "shared_player_input_fields": player_fields,
        "guide_names": labels, "authored_routes": [guide(row) for row in root("routes")["_Values"]],
        "always_guide": [guide(row) for row in root("always")["_Values"]],
        "guide_combo_steps": [guide(row) for row in root("combo_steps")["_Values"]],
        "default_pc_bindings": keys, "command_recognizers": checkers, "actions": classes, "btables": tables,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--tools-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path(__file__).with_name("great_sword.json"))
    args = parser.parse_args()
    enums = json.loads((args.tools_root / "tools/meta/il2cpp_cache.json").read_bytes())["Enums"]
    with tempfile.TemporaryDirectory(prefix="orange-gs-native-") as directory:
        facts = read_facts(extract(args.game.resolve(), args.tools_root.resolve(), Path(directory)), enums)
    args.output.write_text(json.dumps(facts, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{len(facts['authored_routes'])} guide routes; {len(facts['actions'])} action rows; {args.output.resolve()}")


if __name__ == "__main__":
    main()
