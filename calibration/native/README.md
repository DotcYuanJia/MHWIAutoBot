# 重建动作与任务索引

日常安装、狩猎与训练回放可直接使用包内的 `orange/quests.json`、`orange/gs_windows.lua` 和 `orange/attack_routes.lua`。本目录供研究游戏版本变化时使用。

## 额外依赖

重建静态数据需要自己的游戏安装、PowerShell 7（`pwsh`）、.NET 10 运行环境以及兼容的 ReWildTool 工具树。作者使用的外部工具树和元数据需另行准备，本包只有调用脚本。程序按以下位置寻找依赖。

- `tools/ReWildTool/bin/Release/net10.0/` 包含 ReWildTool.exe、ReWildTool.dll、REE-Lib.dll、ReExtractor.Core.dll、ZstdSharp.dll 和 Standart.Hash.xxHash.dll。
- `tools/meta/` 包含匹配游戏版本的 MHWS_STM.list、rszmhwilds.json 和 il2cpp_cache.json。
- 静态解析依赖 ReWildTool 的 WildsPakStack、RszJsonConverter 及 Program 中的 GetRszOption 和 GetEnumMaps。工具版本变化时，请先核对方法签名。

以下命令在项目根目录执行。生成物只供本地校准，默认由 Git 忽略。

```powershell
$gameDir = Read-Host "游戏安装目录"
$toolsDir = Read-Host "包含 tools 文件夹的 ReWildTool 项目根目录"
python calibration/native/motion.py --game "$gameDir" --tools "$toolsDir"
python calibration/native/extract_actions.py --game "$gameDir" --tools-root "$toolsDir"
python calibration/native/rey_motion.py --enemy em0156 --game "$gameDir" --tools "$toolsDir"
python calibration/native/rey_motion.py --enemy em0002 --game "$gameDir" --tools "$toolsDir"
python calibration/native/enemy_ai.py --game "$gameDir" --tools "$toolsDir"
python calibration/native/extract_quests.py --game "$gameDir" --tools "$toolsDir" --output quests.candidate.json
```

## 战斗策略校准

`build_policy_timing.py` 需要上一节的 `motion.json` 和实机训练目录。在训练场运行 `calibrate.py measure` 后，将自己的训练目录作为位置参数传入，另用 `--output` 指定候选文件。

`fit_branches.py` 读取 `rathalos.json`、`rey_motion.json`、`enemy_ai.json` 和由控制器产生的 JSONL 日志。每条拟合规则至少要有来自两场的三次同向转换，历史一致比例至少 80%。对比时使用不同整场日志，避免在同一场内拆分近似片段。以下文件名代表各自的实战记录，需替换为你自己的文件。

```powershell
python calibration/native/fit_branches.py --rathalos-train r1.jsonl r2.jsonl r3.jsonl --rathalos-eval r4.jsonl --rey_dau-train d1.jsonl d2.jsonl d3.jsonl --rey_dau-eval d4.jsonl --output attack_routes.candidate.lua
```

脚本输出的命中数表示动作衔接预测与后续观测相符。实际是否击中猎人还受距离、朝向、地形及取消动作影响。动作选择的 GUID 出现次数不能用来推断抽选概率。常规攻击的部分条件跳转保存在已编译逻辑中，现有解析覆盖有显式证据的分支。
