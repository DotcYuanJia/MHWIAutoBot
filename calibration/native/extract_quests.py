"""Build the single-target quest catalog from the local Wilds PAK stack."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

from motion import PAK_READER


READER = PAK_READER + r"""
function messages($path){
    $src='';$stream=$paks.ReadFile($path,[ref]$src)
    try {
        $msg=[ReeLib.MsgFile]::new([ReeLib.FileHandler]::new($stream,$path))
        if(!$msg.Read()){throw "Invalid MSG $path"}
        foreach($e in $msg.Entries){
            [pscustomobject]@{
                key=$e.Header.entryName; guid=$e.Header.guid.ToString()
                en=$e.GetMessage('English'); zh=$e.GetMessage('SimplifiedChinese'); ja=$e.GetMessage('Japanese')
            }
        }
    } finally {$stream.Dispose()}
}
$g='natives/stm/gamedesign/'
$names=@{}
$speciesNames=@{}
foreach($e in (messages ($g+'text/excel_data/enemytext.msg.23'))){
    if($e.key -match '^EnemyText_NAME_(EM\d+_\d+_\d+)$'){ $names[$matches[1]]=$e }
    if($e.key -match '^EnemyText_JP_NAME_(EM\d+_\d+_\d+)$'){ $speciesNames[$matches[1]]=$e }
}
$missionIds=$enums['app.MissionIDList.ID_Fixed'];$stageIds=$enums['app.FieldDef.STAGE_Fixed']
$questTypes=$enums['app.MissionTypeList.TYPE_Fixed']
$records=@()
$paths=[IO.File]::ReadLines((Join-Path $meta 'MHWS_STM.list'))
foreach($p in $paths){
    if($p -notmatch '/ms(\d{6})_questdata\.user\.3$'){continue}
    $asset=$matches[1]
    $event=$p.Contains('/streamquest/')
    $stem=if($event){$p.Replace('_questdata.user.3','')}else{$g+"mission/mission$asset/ms$asset"}
    $layout=if($event){$stem+'_bosszakolayout.user.3'}else{$g+"mission/mission$asset/bosszakolayout_$asset.user.3"}
    $missionPath=if($event){$stem+'_streamquestdata.user.3'}else{$stem+'_msdata.user.3'}
    $q=(read_rsz $p).data
    $stage=$stageIds[[long]$q._Stage._Value]
    $mission=(read_rsz $missionPath).data
    $kind=$questTypes[[long]$mission._MissionTypeSerial._Value]
    $targets=@($q._ClearCondition._TargetInfoArray)
    $condition=$q._ClearCondition._TargetType.enum
    if($kind -notin 'STREAM_EVENTQUEST','FREEQUEST' -and $stage -ne 'ST401'){continue}
    $titles=@{}
    if($event){
        $msg=(read_rsz ($stem+'_streamquesttextdata.user.3')).data
        $pos=[array]::IndexOf($msg._IDList,("Mission"+$asset+"_100"))
        if($pos -ge 0){
            $titles=@{en=$msg._EnglishList[$pos];zh=$msg._SimplelifiedChineseList[$pos];ja=$msg._JapaneseList[$pos]}
        }
    }else{
        $texts=messages ($g+"text/mission/mission$asset.msg.23")
        $entry=$texts|Where-Object {$_.guid -eq $q._QuestMsg._TitleMsg}
        foreach($lang in 'en','zh','ja'){
            $title=$entry.$lang
            if($title -match '^<REF (Mission(\d{6})_\d+)>$'){
                $key=$matches[1];$other=$matches[2]
                $refs=messages ($g+"text/mission/mission$other.msg.23")
                $title=($refs|Where-Object {$_.key -eq $key}).$lang
            }
            $titles[$lang]=$title
        }
    }
    foreach($lang in 'en','zh','ja'){
        if(!$titles[$lang]){continue}
        $titles[$lang]=[regex]::Replace($titles[$lang],'<(?:EMID |REF EnemyText_(JP_)?NAME_)(EM\d+_\d+_\d+)>',{
            param($match)
            $lookup=if($match.Groups[1].Success){$speciesNames}else{$names}
            $word=$lookup[$match.Groups[2].Value].$lang
            if($word){$word}else{$match.Value}
        })
    }
    $title=$titles.en
    $mismatch=$missionIds[[long]$q._MissionId._Value] -ne "MISSION_$asset"
    $row=[ordered]@{asset_id=$asset;title=$title;title_zh=$titles.zh;title_ja=$titles.ja;
        stage_symbol=$stage;stage_type=$kind;quest_type=$q._QuestType.enum;
        target_condition=$condition;stars=$q._QuestLv;hr=$q._OrderCondition._OrderHR;target_count=$targets.Count;
        category=$(if($event){'event'}else{'optional'});eligible=$false}
    $drill=($asset -eq '109005' -and $stage -eq 'ST401' -and $q._QuestType.enum -eq 'BOSSRUSH' -and
        $condition -eq 'EM_BOSS_KILL' -and $targets.Count -eq 4 -and $q._BossRushParams.Count -eq 4 -and
        $q._BossRushParams[0]._PopType.enum -eq 'BEGINNING')
    $normal=($q._QuestType.enum -in 'HUNTING','KILL' -and $targets.Count -eq 1)
    if(!$mismatch -and $kind -in 'STREAM_EVENTQUEST','FREEQUEST' -and $q._QuestAttribute.enum -eq 'NORMAL' -and
       ($normal -or $drill) -and $condition -in 'EM_BOSS_HUNTING','EM_BOSS_KILL' -and
       $targets[0]._TargetValue -eq 1 -and $title -and $title -notmatch '[<>]' -and
       $titles.zh -and $titles.zh -notmatch '[<>]' -and $titles.ja -and $titles.ja -notmatch '[<>]'){
        $boss=(read_rsz $layout).data
        $main=@($boss._MainTargetDataList); $t=$targets[0]
        if($main.Count -eq $targets.Count){
            $m=$main[0];$symbol=$m._EmID.enum
            if($symbol -and $names[$symbol] -and $m._EmID.value -eq $t._TargetIDValue -and
                $m._LegendaryID.enum -eq $t._LegendaryID.enum -and $m._RoleID.enum -eq $t._RoleID.enum -and
                $m._StoryTargetID -eq $t._EmTargetID){
                $row.enemy_symbol=$symbol;$row.enemy_name=$names[$symbol].en
                $row.enemy_name_zh=$names[$symbol].zh;$row.enemy_name_ja=$names[$symbol].ja
                $row.role=$m._RoleID.enum
                $row.legendary=$m._LegendaryID.enum;$row.story_target_id=$m._StoryTargetID;$row.area=$m._SetAreaNo
                $row.objective=if($condition -eq 'EM_BOSS_HUNTING'){'hunt'}else{'slay'}
                $row.eligible=$true
                if($drill){
                    $row.eligible=($symbol -eq 'EM0156_00_0' -and $row.legendary -eq 'KING' -and $row.story_target_id -eq 101)
                    $row.training_only=$true
                    $row.quest_target_count=4
                }
            }
        }
    }
    $records+=$row
}
$paks.Dispose()
[Console]::WriteLine('QUEST_JSON '+($records|ConvertTo-Json -Compress -Depth 6))
"""


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--game",type=Path,required=True)
    p.add_argument("--tools",type=Path,required=True)
    p.add_argument("--output",type=Path,default=Path(__file__).resolve().parents[2]/"orange"/"quests.json")
    args=p.parse_args()
    env=dict(os.environ,ORANGE_MOTION_GAME=str(args.game),ORANGE_MOTION_TOOLS=str(args.tools))
    with tempfile.TemporaryDirectory(prefix="orange-quests-") as folder:
        f=Path(folder,"read.ps1");f.write_text(READER,encoding="utf-8-sig")
        result=subprocess.run(["pwsh","-NoProfile","-File",str(f)],env=env,check=True,
                              stdout=subprocess.PIPE,encoding="utf-8")
    rows=json.loads(next(s.removeprefix("QUEST_JSON ") for s in result.stdout.splitlines() if s.startswith("QUEST_JSON ")))
    keep=[{k:v for k,v in row.items() if k not in {"eligible","stage_type","quest_type","target_condition","target_count"}}
          for row in rows if row["eligible"]]
    keep.sort(key=lambda row:row["asset_id"])
    assert len({q["asset_id"] for q in keep})==len(keep)
    assert any(q["asset_id"]=="600100" and q["title"]=="A Silent Flash" for q in keep)
    for q in keep:
        for key in ("title", "title_zh", "title_ja", "enemy_name", "enemy_name_zh", "enemy_name_ja"):
            value=q.get(key)
            if not value or "<" in value or ">" in value:
                raise ValueError(f"Missing or unresolved {key} for quest {q['asset_id']}")
    args.output.write_text(json.dumps({"schema":1,"quests":keep},ensure_ascii=False,indent=2)+"\n",encoding="utf8")
    for row in rows:
        if row.get("stage_symbol")=="ST401":
            print(row["asset_id"],row["title"],row["stage_type"],row["quest_type"],row["target_count"],row["eligible"])
    drills=sum(bool(q.get("training_only")) for q in keep)
    print(f"Extracted {len(keep)-drills} single-target quests and {drills} drill-only quest")


if __name__=="__main__":
    main()
