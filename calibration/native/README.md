# Rebuilding action and quest indexes

For everyday installation, hunting, and replay, use the bundled `orange/quests.json`, `orange/gs_windows.lua`, and `orange/attack_routes.lua`. This directory is only needed when investigating changes between game versions.

## Additional requirements

Rebuilding static data requires your own game installation, PowerShell 7 (`pwsh`), .NET 10, and a compatible ReWildTool checkout. Supply the external tool and metadata separately; this repository contains only the scripts that call them.

[Rey Dau decision evidence](rey_decisions.py) is optional. The extraction reads local archives, computes the motion and decision indexes, and writes `rey_decisions.json` in this directory. Use `--check` to compare with your own previous extraction. Keep the resulting game data local.

- `tools/ReWildTool/bin/Release/net10.0/` contains ReWildTool.exe, ReWildTool.dll, REE-Lib.dll, ReExtractor.Core.dll, ZstdSharp.dll, and Standart.Hash.xxHash.dll.
- `tools/meta/` contains MHWS_STM.list, rszmhwilds.json, and il2cpp_cache.json for the installed game version.
- Static parsing depends on ReWildTool's WildsPakStack, RszJsonConverter, and the GetRszOption and GetEnumMaps methods in Program. Check the signatures when changing versions.

Run the following from the repository root. The candidate catalog uses English for display and keeps Simplified Chinese and Japanese aliases. Review the quest IDs and target conditions before replacing the bundled catalog. Keep the generated indexes local.

```powershell
$gameDir = Read-Host "Game installation directory"
$toolsDir = Read-Host "ReWildTool project root containing the tools directory"
python calibration/native/motion.py --game "$gameDir" --tools "$toolsDir"
python calibration/native/extract_actions.py --game "$gameDir" --tools-root "$toolsDir"
python calibration/native/rey_motion.py --enemy em0156 --game "$gameDir" --tools "$toolsDir"
python calibration/native/rey_motion.py --enemy em0002 --game "$gameDir" --tools "$toolsDir"
python calibration/native/enemy_ai.py --game "$gameDir" --tools "$toolsDir"
python calibration/native/rey_decisions.py --game "$gameDir" --tools "$toolsDir"
python calibration/native/extract_quests.py --game "$gameDir" --tools "$toolsDir" --output quests.candidate.json
```

## Combat policy calibration

`build_policy_timing.py` needs the `motion.json` from the preceding step and the recorded session directory. Run `calibrate.py measure` in the Training Area, then pass the directory as a positional argument and use `--output` to name the candidate file.

`fit_branches.py` reads `rathalos.json`, `rey_motion.json`, `enemy_ai.json`, and the controller's JSONL logs. A fitted rule requires at least three transitions in the same direction from at least two hunts, and at least 80% agreement in the historical data. Use separate complete hunts for training and evaluation instead of splitting nearly identical clips from the same hunt. Replace the sample file names below with your own hunt logs.

```powershell
python calibration/native/fit_branches.py --rathalos-train r1.jsonl r2.jsonl r3.jsonl --rathalos-eval r4.jsonl --rey_dau-train d1.jsonl d2.jsonl d3.jsonl --rey_dau-eval d4.jsonl --output attack_routes.candidate.lua
```

A hit in the script output means a predicted action transition matched a later observation. It does not mean the attack hit the hunter; that also depends on range, bearing, terrain, and cancel actions. Counts of action-selection GUIDs are not estimates of selection probability. Some conditional branches for normal attacks live in compiled logic; the current parser covers only branches backed by explicit evidence.
