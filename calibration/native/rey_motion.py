"""Rebuild Rey Dau or Rathalos attack and projectile timing from the local game."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import subprocess
import tempfile

from motion import PAK_READER


SCRIPT = PAK_READER + r"""
function timing($clips) {
    foreach($clip in $clips){
        foreach($track in $clip.ClipEntry.Tracks){
            if(!$track.Name -or $track.Name -eq 'Root'){ continue }
            $o=@{class=$track.Name}
            if($track.Name -in 'app.motion_track.AttackCollision_Em','app.motion_track.ShellCreate'){
                $o.fields=@{}
                $o.filters=@(foreach($d in $clip.TrackData){
                    ,@($d.id,$d.filter0,$d.filter1,$d.filter2,$d.invalidFilter0,$d.invalidFilter1,$d.invalidFilter2)
                })
                foreach($p in $track.Properties){
                    if($p.Info.FunctionName -in '_IsInRange','_On','_RequestSetID'){
                        $o.fields[$p.Info.FunctionName]=@(foreach($k in $p.Keys){
                            ,@($k.frame,$k.value,[int]$k.flags,$k.uknByte)
                        })
                    }
                }
            }
            $o
        }
    }
}
try {
    $bankPath='natives/stm/motion/enemy/em0156/00/em0156_00.motbank.4'
    $src='';$s=$paks.ReadFile($bankPath,[ref]$src)
    $bank=[ReeLib.MotbankFile]::new([ReeLib.FileHandler]::new($s,$bankPath))
    if(!$bank.Read()){throw 'Invalid MOTBANK'}
    $out=@{bank_source=@($bankPath,$src);libraries=@()}
    foreach($entry in $bank.MotlistItems){
        $file='natives/stm/'+$entry.Path.ToLowerInvariant()+'.992'
        $stream=$paks.ReadFile($file,[ref]$src)
        try {
            $list=[ReeLib.MotlistFile]::new([ReeLib.FileHandler]::new($stream,$file))
            if(!$list.Read()){throw "Invalid motion list $file"}
            $motions=@(foreach($e in $list.Motions){
                $f=$e.MotFile
                $row=@{id=$e.motNumber;kind=$f.GetType().Name;name=$f.Name;flags=[int]$e.flags}
                if($row.kind -eq 'MotTreeFile'){
                    $row.remaps=@(foreach($r in $f.MotionIDRemaps){$r.ToString()})
                }elseif($row.kind -eq 'MotFile'){
                    $row.frames=$f.Header.frameCount; $row.fps=$f.Header.FrameRate
                    $row.embedded=@(timing $f.Clips)
                }
                $row.override=@(timing $e.OverrideClips)
                $row
            })
            $out.libraries+=@{bank=$entry.BankID;path=$file;pak=$src;motions=$motions}
        }finally{$stream.Dispose()}
    }
    $prefix='natives/stm/gamedesign/enemy/em0156/00/shell/em0156_00_'
    $out.creators=read_rsz ($prefix+'shellcreatorinfo.user.3')
    $out.shells=read_rsz ($prefix+'shelllist.user.3')
    $out.params=@{}
    foreach($entry in $out.shells.data._DataList){
        $p=$entry._ShellPackage._MainParam.'$userdataPath'
        if($p -and !$out.params.ContainsKey($p)){
            $out.params[$p]=read_rsz ('natives/stm/'+$p.ToLowerInvariant()+'.3')
        }
    }
    [Console]::WriteLine(($out | ConvertTo-Json -Depth 35 -Compress))
} finally {$paks.Dispose()}
"""


def shell_params(data):
    packages = {}
    for spec in data["shells"]["data"]["_DataList"]:
        p = spec["_ShellPackage"]
        ref = p["_MainParam"]["$userdataPath"]
        source = data["params"][ref]
        minis = source["data"]["_ShellMiniParams"]
        common = next((m for m in minis if m["MiniParamtype"]["enum"]=="COMMON"),{})
        children = []
        for m in minis:
            for k,v in m.items():
                if isinstance(v,dict) and "_ShellNameHash" in v:
                    children.append({"when":k,"hash":v["_ShellNameHash"],"count":m.get("_CreateNum")})
        packages[str(spec["_FixedID"])] = {
            "name":Path(ref).stem, "source":[source["path"],source["pak"]],
            "hash":p["_ShellNameHash"], "attack_collision_id":p["_AttackCollisionID"],
            "life_s":common.get("_LifeSec"), "hit_on_s":common.get("_HitOnSec"),
            "components":[m["$type"].split(".")[-1] for m in minis],
            "has_collision_component":any(m["MiniParamtype"]["enum"]=="COLLISION" for m in minis),
            "children":children,
        }
    by_hash={p["hash"]:k for k,p in packages.items()}
    for p in packages.values():
        for child in p["children"]:
            child["fixed_id"]=by_hash.get(child["hash"])
    creators={}
    for e in data["creators"]["data"]["_ShellCreatorInfos"]:
        creators[str(e["_UniqueID"])]={
            "name":e["_Name"],"fixed_id":e["_ShellListNo"],"start_joint":e["_StartJointName"],
            "owner_attach":e["_OwnerAttachType"]["enum"], "offset":e["_Offset"],
        }
    return packages,creators


def build(raw):
    packages,creators=shell_params(raw)
    table={}
    libraries=[]
    for lib in raw["libraries"]:
        libraries.append({"bank":lib["bank"],"path":lib["path"],"pak":lib["pak"],"count":len(lib["motions"])})
        for motion in lib["motions"]:
            key=f"{lib['bank']}/{motion['id']}"
            if key in table:
                raise ValueError(f"Ambiguous bank and motion {key}")
            row={k:motion[k] for k in ("name","kind","frames","fps","flags") if k in motion}
            if motion.get("remaps"):
                row["tree_candidates"]=[]
                for pair in motion["remaps"]:
                    child,bank=pair.split(" => ")
                    row["tree_candidates"].append(f"{bank}/{child}")
            counts=Counter()
            timing=[]
            for source in ("embedded","override"):
                for track in motion.get(source,[]):
                    counts[track["class"]]+=1
                    if "fields" not in track: continue
                    f=track["fields"]
                    record={"source":source,"kind":"body_contact" if track["class"].endswith("AttackCollision_Em") else "shell_create",
                            "range_keys":[k[0] for k in f.get("_IsInRange",[])],
                            "on_keys":f.get("_On",[]), "request_keys":[k[:2] for k in f.get("_RequestSetID",[])],
                            "filters":track["filters"]}
                    timing.append(record)
            row["classes"]=dict(counts)
            row["timing"]=timing
            table[key]=row
    return {"schema":1,"bank_source":raw["bank_source"],"libraries":libraries,
            "creator_source":[raw["creators"]["path"],raw["creators"]["pak"]],
            "shell_source":[raw["shells"]["path"],raw["shells"]["pak"]],
            "notes":[
                "Keys are exact bank/motion IDs. tree_candidates are possible children; active child and local phase need runtime observation.",
                "range_keys are _IsInRange change points, not one continuous hit window. on_keys store native frame, raw value, flags, format byte. request_keys store frame, native request ID.",
                "Shell request IDs join creators by _UniqueID and shell packages by _ShellListNo/_FixedID. A creation request is not evidence of contact; children may require lifespan expiry or terrain contact.",
                "Embedded and per-list override tracks are listed separately. Track filters and their invalid masks are retained in source order; no assumption about which stance, rank, or environment enables them.",
                "Enemy action classes, local projectile travel times, hunter position, collision damage, and ground conduction require separate observations. Empty timing does not establish safety."
            ], "creators":creators,"shells":packages,"motions":table}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game",type=Path,required=True)
    parser.add_argument("--tools",type=Path,required=True)
    parser.add_argument("--enemy", choices=["em0156", "em0002"], default="em0156")
    parser.add_argument("--output",type=Path)
    args=parser.parse_args()
    output = args.output or Path(__file__).with_name("rathalos.json" if args.enemy=="em0002" else "rey_motion.json")
    env=dict(os.environ,ORANGE_MOTION_GAME=str(args.game),ORANGE_MOTION_TOOLS=str(args.tools))
    with tempfile.TemporaryDirectory(prefix="orange-rey-motion-") as temp:
        f=Path(temp,"read.ps1")
        f.write_text(SCRIPT.replace("em0156", args.enemy),encoding="utf-8-sig")
        proc=subprocess.run(["pwsh","-NoProfile","-File",str(f)],env=env,stdout=subprocess.PIPE,check=True,encoding="utf-8")
    data=build(json.loads(proc.stdout))
    text=json.dumps(data,ensure_ascii=False,separators=(",",":"),allow_nan=False)
    # Each individual motion remains searchable without a multi-MB single line.
    import re
    text=re.sub(r',("(?:\d+/\d+)":\{)',r',\n\1',text)
    output.write_text(text+"\n",encoding="utf-8")
    print(f"{len(data['libraries'])} banks, {len(data['motions'])} motions, {len(data['creators'])} shell creators")


if __name__=="__main__":
    main()
