"""Extract compact great-sword motion evidence from the installed Wilds PAKs."""

import argparse
import collections
import json
import os
from pathlib import Path
import subprocess
import tempfile


# The local ReWild tools already understand MOTLIST 992, embedded MOT 932,
# end clips, overrides, and RSZ. Read from the mounted game in memory.
PAK_READER = r"""
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$bin=Join-Path $env:ORANGE_MOTION_TOOLS 'tools/ReWildTool/bin/Release/net10.0'
foreach($f in 'ZstdSharp.dll','Standart.Hash.xxHash.dll','REE-Lib.dll','ReExtractor.Core.dll','ReWildTool.dll'){
    [void][Reflection.Assembly]::LoadFrom((Join-Path $bin $f))
}
$assembly=[Reflection.Assembly]::LoadFrom((Join-Path $bin 'ReWildTool.dll'))
$paks=[Activator]::CreateInstance($assembly.GetType('ReWildTool.WildsPakStack'),$true)
$paks.AddGameDir($env:ORANGE_MOTION_GAME,$false)
$meta=[IO.Path]::Combine($env:ORANGE_MOTION_TOOLS,'tools','meta')
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$program=$assembly.GetType('ReWildTool.Program')
$schema=$program.GetMethod('GetRszOption',$flags).Invoke($null,@($meta))
$enums=$program.GetMethod('GetEnumMaps',$flags).Invoke($null,@($meta))
$convert=$assembly.GetType('ReWildTool.RszJsonConverter').GetMethod('ConvertInstance')
function read_rsz($path){
    $src=''
    $s=$paks.ReadFile($path,[ref]$src)
    try {
        $u=[ReeLib.UserFile]::new($schema,[ReeLib.FileHandler]::new($s,$path))
        if(!$u.Read()){throw "Could not parse $path"}
        $v=$convert.Invoke($null,@($u.RSZ.ObjectList[0],$enums))
        return @{path=$path;pak=$src;data=($v.ToJsonString()|ConvertFrom-Json -AsHashtable)}
    } finally {$s.Dispose()}
}
"""

READER = PAK_READER + r"""
$root='natives/stm/motion/player/weapon/wp00/'
function read_tracks($clips) {
    foreach($clip in $clips){
        foreach($track in $clip.ClipEntry.Tracks){
            if(!$track.Name -or $track.Name -eq 'Root'){continue}
            $fields=@()
            if($track.Name -match 'Cancel|AttackCollision|Guard|HitStop|Tackle'){
                $fields=@(foreach($property in $track.Properties){
                    $info=$property.Info
                    $keys=@(foreach($key in $property.Keys){
                        ,@($key.frame,"$($key.value)","$($key.uknByte)",[int]$key.flags)
                    })
                    [ordered]@{field=$info.FunctionName;type="$($info.DataType)";start=$info.startFrame;end=$info.endFrame;keys=$keys}
                })
            }
            [ordered]@{track=$track.Name; fields=$fields}
        }
    }
}
try {
    $bp=$root+'wp00.motbank.4';$src='';$s=$paks.ReadFile($bp,[ref]$src)
    $mb=[ReeLib.MotbankFile]::new([ReeLib.FileHandler]::new($s,$bp))
    if(!$mb.Read()){throw 'MOTBANK parse failed'}
    $out=[ordered]@{bank_path=$bp;bank_pak=$src;banks=@()}
    foreach($item in $mb.MotlistItems){
        $stem=($item.Path -split '/')[-1].Split('.')[0]
        $dir=$root+$stem+'/'+$stem
        $path=$dir+'.motlist.992';$pak='';$stream=$paks.ReadFile($path,[ref]$pak)
        try {
            $list=[ReeLib.MotlistFile]::new([ReeLib.FileHandler]::new($stream,$path))
            if(!$list.Read()){throw "MOTLIST parse failed: $path"}
            $motions=@(foreach($e in $list.Motions){
                $f=$e.MotFile
                $row=[ordered]@{id=$e.motNumber;kind=$f.GetType().Name;name=$f.Name;flags=[int]$e.flags}
                if($row.kind -eq 'MotFile'){
                    $h=$f.Header
                    $row.header=@{version=[int]$h.version;frames=$h.frameCount;start=$h.startFrame;end=$h.endFrame;fps=$h.FrameRate}
                    $row.embedded=@(read_tracks $f.Clips)
                    $row.override=@(read_tracks $e.OverrideClips)
                    $row.end_clips=@(foreach($c in $f.EndClips){
                        @{type=$c.Header.type1;flag=$c.Header.endFlags1;data=@(foreach($v in $c.FrameValues){,@($v.frame,$v.value)})}
                    })
                }else{
                    $row.tree_remaps=@(foreach($r in $f.MotionIDRemaps){$r.ToString()})
                }
                $row
            })
            $out.banks+=@{id=$item.BankID;path=$path;pak=$pak;motions=$motions;mct=(read_rsz ($dir+'_mct.user.3'));mex=(read_rsz ($dir+'_mex.user.3'))}
        } finally {$stream.Dispose()}
    }
    [Console]::WriteLine(($out|ConvertTo-Json -Depth 30 -Compress))
} finally {$paks.Dispose()}
"""


def compile_bank(bank):
    mct = bank.pop("mct")
    mex = bank.pop("mex")
    bank["connect_source"] = [mct["path"], mct["pak"]]
    bank["extend_source"] = [mex["path"], mex["pak"]]
    connections = {v["_MotionID"]: v for v in mct["data"]["_DataList"]}
    extensions = {v["_MotionID"]: v for v in mex["data"]["_DataList"]}
    for motion in bank["motions"]:
        for kind in ("embedded", "override"):
            if kind not in motion:
                continue
            tracks = motion.pop(kind)
            motion[kind + "_classes"] = dict(collections.Counter(t["track"] for t in tracks))
            motion[kind + "_control"] = [t for t in tracks if t["fields"]]
        c = connections.get(motion["id"])
        if c:
            motion["connect"] = {
                "end_frame": c["_MotionEndFrame"], "end_type": c["_MotionEndType"]["enum"],
                "redirect": c["_RedirectMotionID"] if c["_IsRedirect"] else None,
                "transitions": [
                    [p["_MotionListName"], p["_MotionID"], p["_StartFrame"], p["_InterpolationFrame"],
                     p["_InterpolationMode"]["enum"], p["_ExpireFrame"]]
                    for p in c["_ChangeParamList"]],
            }
        e = extensions.get(motion["id"])
        if e:
            motion["extend"] = [e["_LR"]["enum"], e["_BeginStance"]["enum"], e["_EndStance"]["enum"],
                                str(e["_MotionGroupSetID"])]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--tools", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path(__file__).with_name("motion.json"))
    args = parser.parse_args()
    env = dict(os.environ, ORANGE_MOTION_GAME=str(args.game), ORANGE_MOTION_TOOLS=str(args.tools))
    with tempfile.TemporaryDirectory(prefix="orange-motion-") as temp:
        script = Path(temp, "read.ps1")
        script.write_text(READER, encoding="utf-8-sig")
        result = subprocess.run(["pwsh", "-NoProfile", "-File", str(script)], env=env,
                                stdout=subprocess.PIPE, check=True, encoding="utf-8")
    data = json.loads(result.stdout)
    for bank in data["banks"]:
        compile_bank(bank)
    data["schema"] = {
        "keys": ["native_frame", "raw_value", "format_byte_if_present", "raw_flags"],
        "connect.transitions": ["motion_list", "motion_id", "start_frame", "interpolation_frames", "mode", "expire_frame"],
        "extend": ["left_right", "begin_stance", "end_stance", "motion_group_id"],
        "end_clips.data": ["native_frame", "raw_word"],
        "scope": "Embedded and entry override tracks are separate. Property spans are native key bounds. "
                 "Boolean encoding, override precedence, live input acceptance, and hit timing are not inferred.",
    }
    # One motion per line keeps the table compact while retaining searchable entries.
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    text = text.replace('},{"id":', '},\n{"id":')
    args.output.write_text(text + "\n", encoding="utf-8")
    for bank in data["banks"]:
        print(f"Bank {bank['id']}: {len(bank['motions'])} motions")


if __name__ == "__main__":
    main()
