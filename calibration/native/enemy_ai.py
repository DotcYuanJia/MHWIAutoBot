"""Read authored Rathalos/Rey Dau behavior data from the installed Wilds PAKs."""
import argparse
from collections import Counter, defaultdict
import json
import os
from pathlib import Path
import subprocess
import tempfile

from motion import PAK_READER


ZERO = "00000000-0000-0000-0000-000000000000"
SOURCE = PAK_READER + r"""
try {
    $out=@{}
    foreach($em in 'em0002','em0156'){
        $root='natives/stm/gamedesign/enemy/'+$em+'/00/'
        $prefix=$em+'_00_'
        $data=@{}
        foreach($key in 'action/actionid','action/actionparam','data/param_actiondictionary',
            'data/param_unique','data/param_attackareaparam','btable/btable_combat',
            'btable/btable_commonattack','btable/btable_statesign'){
            $p=$key.Split('/')
            $data[$p[1]]=read_rsz ($root+$p[0]+'/'+$prefix+$p[1]+'.user.3')
        }
        $out[$em]=$data
    }
    [Console]::WriteLine('AI_DATA '+($out|ConvertTo-Json -Depth 45 -Compress))
} finally {$paks.Dispose()}
"""


def short(type_name):
    return type_name.rsplit(".",1)[-1]


def clean(obj):
    if isinstance(obj,dict):
        if "enum" in obj and "value" in obj:
            return obj["enum"]
        return {k:clean(v) for k,v in obj.items() if not k.startswith("$")}
    if isinstance(obj,list):
        return [clean(v) for v in obj]
    return obj


def component_data(action):
    return [row["Data"] for row in (action.get("_ActionComponentArray") or {}).get("_ElementList",[])
            if isinstance(row.get("Data"),dict)]


def summarize_monster(files,enums):
    obj={k:v["data"] for k,v in files.items()}
    id_rows=obj["actionid"]["_ActionIDArray"]["_DataArray"]
    names={r["_InstanceGuid"]:r["_Class"] for r in id_rows}
    action_data=obj["actionparam"]
    branches={}
    sequences={}
    for act,meta,variants in zip(action_data["_ActionClassList"], action_data["_ActionInfoList"],
                                 action_data["_BranchedParamsList"],strict=True):
        guid=meta["_ActionGuid"]
        if not isinstance(act,dict): continue
        for branch in variants.get("_Params",[]):
            variant=branch["_ActionClass"]
            if not isinstance(variant,dict): continue
            route=branch["_Guid"]
            branches[(guid,route)]=short(variant["$type"])
        for component in component_data(act):
            if short(component["$type"])=="acComponentSequence":
                sequence=[e["_Component"]["$type"] for e in component.get("_Elements",[])
                          if isinstance(e.get("_Component"),dict)]
                sequences.setdefault(names.get(guid,short(act["$type"])),[]).append(sequence)

    def conditions(param):
        rows={}
        enum_type=param["$type"].split("<",1)[1].split(",",1)[0]
        for source in param["_ParamList"]:
            key=enums.get(enum_type,{}).get(source["EnumValue"],str(source["EnumValue"]))
            entries=[]
            for r in source["_ConditionalActionDataList"]:
                guid=r["_ActionGuid"]
                if guid==ZERO: continue
                cond={k.removeprefix("_").removesuffix("List"):v for k,v in r.items() if k.endswith("List") and v}
                entries.append({"when":cond,"action":names.get(guid),"guid":guid})
            if entries: rows[key]=entries
        return rows

    dictionary=obj["param_actiondictionary"]
    reactions=conditions(dictionary["_DamageParam"])
    reactions={k:v for k,v in reactions.items() if any(t in k for t in
               ("FLASH","PARRY","LEGENDARY_SCAR","STUN","TRAP","SLEEP","PARALY","WING","OFFSET"))}
    pred_keys={"cCheckDistanceArg","cCheckAngleArg","cCheckRailgunChargeArg","cCommandArgumentRandomType"}
    tables={}
    for key in ("btable_combat","btable_commonattack","btable_statesign"):
        tab=obj[key]
        args=tab["_CommandArgArray"]
        commands=Counter(short(a["$type"]) for a in args if isinstance(a,dict))
        selects={}
        checks=defaultdict(dict)
        for index,a in enumerate(args):
            if not isinstance(a,dict):continue
            command=short(a["$type"])
            if command=="cSelectActionArg":
                guid=a["_EditActionGuid"]["_Value"]
                variant=a["_EditBranchedParamGuid"]["_Value"]
                asset=a["_EditAssetIndex"]["_Value"]
                token=(guid,variant,asset)
                if token not in selects:
                    selects[token]={"action":names.get(guid),"guid":guid,"asset":asset,"arg_indices":[]}
                    if variant!=ZERO:
                        selects[token].update(variant_guid=variant,variant_class=branches.get((guid,variant)))
                selects[token]["arg_indices"].append(index)
            elif command in pred_keys:
                spec={}
                for attr,field in a.items():
                    if not isinstance(field,dict) or "_Value" not in field:continue
                    value=field["_Value"]
                    td=field.get("$type","")
                    if "cEditFieldEnum" in td:
                        et=td.split("<",1)[1].removesuffix(">")
                        value=enums.get(et,{}).get(value,value)
                    spec[attr.lstrip("_")]=value
                signature=json.dumps(spec,sort_keys=True)
                rec=checks[command].setdefault(signature,{"parameters":spec,"arg_indices":[]})
                rec["arg_indices"].append(index)
        imports=[i.get("$userdataPath") for i in tab["_ImportBTableList"] if i.get("$userdataPath")]
        tables[key.removeprefix("btable_")]={
            "export_type":tab["_ExportBTableType"],"use_export_arg_data":tab["_UseExportArgData"],
            "editable_rows":len(tab["_Tables"]["_DataArray"]),"table_guid":tab["_ThisGuid"],
            "imports":imports,"argument_class_counts":dict(commands),"selectors":list(selects.values()),
            "predicates":{k:list(v.values()) for k,v in checks.items()}}

    # These are attack-area envelopes attached to action IDs. They do not
    # define the range at which the monster's AI selects that action.
    geometry={}
    wanted={"cDashBite","cMultiBiteLStart","cMultiBiteRStart","cDoubleKickFly","cVerticalKickFly",
            "cFireBurnerLandingStart","cFireBurnerLandingStartFly","cRoarDiscover","cRailgun",
            "cToRailgunAttack","cRailgunMiddle","cRailgunShortRange","cBladeSlam","cSlashLeftDouble",
            "cToSlashLeftDoubleSecond","cBladeGlideFromGlide"}
    for index,pack in enumerate(obj["param_attackareaparam"]["attackAreaDataList"]):
        name=names.get(pack["ActionGuid"])
        if name not in wanted: continue
        groups=[]
        for i,g in enumerate(pack["DataPack"]):
            per_set=defaultdict(list)
            for a in g["_DataList"]:
                request=a["STRUCT_RequestSetID__Value"] if a["STRUCT_RequestSetID__HasValue"] else None
                shell=a["STRUCT_ShellIndex__Value"] if a["STRUCT_ShellIndex__HasValue"] else None
                per_set[(request,shell)].append(a)
            groups.append({"group":i,"envelopes":[{
                "request_set":request,"shell_index":shell,"box_count":len(boxes),
                "span":[min(b["AttackStartFrame"] for b in boxes),max(b["AttackEndFrame"] for b in boxes)],
                "offset_example":boxes[0]["OffsetLen"],"obb_example":boxes[0]["Obb"]}
                for (request,shell),boxes in per_set.items()]})
        geometry.setdefault(name,[]).append({"row":index,"guid":pack["ActionGuid"],"groups":groups})
    unique={}
    for key in ("_SpeciesInfo","_GenusInfo"):
        model=obj["param_unique"][key]
        keep={k:clean(v) for k,v in model.items() if any(s in k for s in
              ("WingDownNextAction","DoubleKickFly","RailgunCharge","LightningSlinger","LegendaryKingDisableEnchant"))}
        if keep:unique[key.lstrip("_")]={"type":model["$type"],"values":keep}
    return {
        "sources":{k:{"path":f["path"],"pak":f["pak"]} for k,f in files.items()},
        "state_sign":conditions(dictionary["_StateSignParam"]),"damage_reactions":reactions,
        "lead_chase_phase":conditions(dictionary["_LeadChaseParam"]),
        "obstacle":conditions(dictionary["_ObstacleParam"]),
        "component_sequences":sequences,"unique_parameters":unique,"tables":tables,
        "action_area_examples":geometry}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game",type=Path,required=True)
    parser.add_argument("--tools",type=Path,required=True)
    parser.add_argument("--output",type=Path,default=Path(__file__).with_suffix(".json"))
    args=parser.parse_args()
    env=dict(os.environ,ORANGE_MOTION_GAME=str(args.game),ORANGE_MOTION_TOOLS=str(args.tools))
    with tempfile.TemporaryDirectory(prefix="orange-enemy-ai-") as root:
        p=Path(root,"read.ps1");p.write_text(SOURCE,encoding="utf-8-sig")
        run=subprocess.run(["pwsh","-NoProfile","-File",str(p)],env=env,stdout=subprocess.PIPE,
                           encoding="utf8",check=True)
    raw=json.loads(next(line[8:] for line in run.stdout.splitlines() if line.startswith("AI_DATA ")))
    meta=json.loads((args.tools/"tools/meta/il2cpp_cache.json").read_text(encoding="utf-8-sig"))["Enums"]
    enums={k:{i["value"]:i["name"] for i in data["Items"]} for k,data in meta.items()}
    result={"schema":1,"limits":{
        "state_sign":"Ordered condition/response rows. Empty conditions are the authored default. A live event must actually be selected; a persistent state flag is insufficient.",
        "damage_reactions":"Rows require the named native damage reaction to be accepted. Requesting a flash or an offset does not establish this.",
        "tables":"Command-argument indices are zero-based. Selectors join by action GUID. Occurrences are not probabilities. Geometry and charge predicates are real, but their edges to specific selectors are in compiled export methods and are not recovered here.",
        "component_sequences":"Ordered components within one action instance, not guaranteed edges to the next action.",
        "action_area_examples":"Authored attack-area envelopes per source group. Spans cover boxes, not every tick of damage. These are not preconditions for selection; runtime motion and collision take priority.",
        "unique_parameters":"Native values only. Array order need not mean random weighting or an encounter counter."},
        "monsters":{k.upper()+"_00_0":summarize_monster(v,enums) for k,v in raw.items()}}
    args.output.write_text(json.dumps(result,ensure_ascii=False,separators=(",",":"),allow_nan=False)+"\n",encoding="utf8")
    for symbol,m in result["monsters"].items():
        print(symbol,len(m["state_sign"]),"state signs,",len(m["damage_reactions"]),"damage reactions")


if __name__=="__main__":
    main()
