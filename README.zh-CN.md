# MHWIAutoBot

**[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md)**

《怪物猎人 荒野》大剑自动狩猎实验 · Windows Steam 版 · 离线单人＋随从猫 · [MIT](LICENSE)

**最终目标是只看游戏画面，用图像识别驱动手柄，全程自主、高效地完成狩猎。** 玩家选定任务后，机器人自己接单、备药、赶路、找怪、战斗、剥取和领奖。战斗中要能读懂怪物的起手，抓住输出窗口，在危险到来前取消动作。

**目前完全没有达到这个目标。** 现有原型通过 REFramework（REF）读取游戏内存，用 Lua 规则做决策，主要靠 Python 发送键鼠输入。部分任务和道具操作还直接调用游戏接口。纯画面识别和手柄控制都尚未实现。

[实机结果](#实机结果) · [技术栈](#技术栈) · [视觉与手柄路线](#视觉与手柄路线) · [第一次运行](#第一次运行) · [训练与复盘](#训练与复盘)

## 实机演示

<p align="center">
  <img src="docs/media/rey-roar-tackle.gif" width="49%" alt="" />
  <img src="docs/media/rey-perfect-guard.gif" width="49%" alt="" />
</p>
<p align="center">
  <img src="docs/media/rey-offset.gif" width="49%" alt="" />
  <img src="docs/media/rey-wake-up.gif" width="49%" alt="" />
</p>

### 肩撞顶住龙吼，接真蓄力斩

![火龙抬头吼叫。猎人在蓄力中肩撞，接真蓄力斩](docs/media/roar-tackle.gif)

火龙抬头时，猎人正在真蓄力。控制器在吼叫动作第 17 帧请求肩撞，发声帧前后游戏都回读到肩撞动作。猎人没有捂耳，体力维持 150，随后重新蓄力，第二击打出 516。后续场次还验证了举剑精准防御龙吼。

### 连续翻滚躲开爪击和连咬

![火龙俯冲，猎人向右后方翻滚，再向左避开第二次前扑，随后回身追击。](docs/media/claw-bite.gif)

先向右后方滚出爪击范围，再向左避开空中连咬。游戏两次回读到翻滚，两个窗口内都没有掉血。第二次翻滚结束，猎人立刻转入追击。

### 横向避开连续吐息

![火龙从空中连续喷火。猎人两次向右翻滚，远离地面的火焰。](docs/media/fire-dodge.gif)

三张火龙动图均来自 NVIDIA 显卡录制的同一场「龙吼奏碧落」。原录像中三段分别从 01:08.65、02:14.05、02:53.03 开始。动图加了动作字幕，关键片段放慢播放。该场机器人完成讨伐，领奖由人接手。

## 技术栈

| 环节 | 当前实现 |
| --- | --- |
| 状态读取 | [REFramework 与 Lua](orange/sensors.lua) 读取猎人、怪物、动作帧、关节、体力和道具信息。[碰撞观测](orange/threats.lua) 计算距离与朝向。 |
| 战斗决策 | [大剑策略](orange/combat.lua) 根据招式、[动作衔接预测](orange/anticipation.lua)、取消窗口和距离，决定继续攻击、肩撞、格挡、翻滚或收刀跑动。 |
| 任务流程 | [Lua 主循环](orange/runtime.lua) 协调接单、营地补给、任务追踪、战斗与结算。任务、补给和领奖等环节依赖游戏内部接口。 |
| 输入执行 | [Python 控制器](bot.py) 通过本地 JSON 与 Lua 交换状态和指令。[Win32 执行器](orange_input.py) 使用 SendInput 向前台游戏发送键鼠输入。 |
| 实战验证 | [命中回调](orange/hits.lua) 和 [战报工具](analyze_hunt.py) 分别核对发出的指令、实际采用的动作、伤害和结算。 |

## 视觉与手柄路线

1. **先做离线对照。** 将录像与 REF 观测按时间对齐，用画面识别怪物起手、猎人姿态、体力、耐力和道具。误报、漏报和识别延迟都要按招式统计。
2. **再换掉战斗输入。** 将走位、镜头、蓄力、肩撞和翻滚映射到手柄。先用训练场校准摇杆与按键时序，再验证战斗中能否赶上取消窗口。
3. **最后移除运行时内存依赖。** 让接单、地图导航、战斗和领奖都只依赖画面反馈。关闭 REF 后，从营地出发，完成指定任务并返回营地，统计通关率、耗时、力尽次数和人工接管次数。

以上是开发计划。现有代码只实现了依赖游戏内部状态的原型。试点「无言的闪光」（600100，历战王煌雷龙）仍未实现完整自主通关。

## 第一次运行

需要 Windows、已安装的游戏和 Python 3.10 或更高版本。控制器使用 Python 标准库。请自行从 [REFramework 上游](https://github.com/praydog/REFramework) 获取适用于《荒野》的版本。

1. 在 Steam 库中右键游戏，选择「管理 → 浏览本地文件」，找到包含 `MonsterHunterWilds.exe` 的目录。按 REFramework 的安装说明把对应的 `dinput8.dll` 放在该目录，启动一次游戏，确认已生成 `reframework\autorun`。
2. 在**包含 `bot.py` 的项目目录**打开 PowerShell，执行下列命令，按提示粘贴刚才的游戏目录。安装命令会复制 Lua 脚本和任务目录。

   ```powershell
   $gameDir = Read-Host "游戏目录（包含 MonsterHunterWilds.exe）"
   python bot.py install --game "$gameDir"
   ```

3. 如果游戏已经打开，在 REFramework 面板选择 **ScriptRunner → Reset scripts**，然后收起面板。进入自己的**离线存档**，装备大剑、使用默认键鼠绑定，在营地待命。
4. 在同一个 PowerShell 窗口中检查任务并启动狩猎，然后切回游戏。机器人使用存档中实际携带或可从道具箱补给的药品。

   ```powershell
   python bot.py list --quest 火龙
   python bot.py check --quest 620011 --game "$gameDir"
   python bot.py run --quest 620011 --game "$gameDir"
   ```

也可给 `run --quest` 传入完整中文任务名。要试「无言的闪光」，将上面的编号换成 `600100`。每次 `run` 处理一场。切离游戏会暂停输入。**按 F8 可停止机器人并接手当前任务。** 若启动时提示缺少心跳，确认游戏已加载脚本，用 `python bot.py status --game "$gameDir"` 查看最近状态。

控制器会自动查找 Steam 游戏库，也可设置环境变量 `MH_WILDS_GAME_DIR`。安装脚本后双击 `Start Hunt.cmd`（原来的 `开始狩猎.cmd` 仍可用）可按关键词筛选任务，输入完整中文任务名或编号开始。直接回车选「无言的闪光」。启动器的提示默认使用英文；任务和怪物名称仍来自原中文任务目录，也可直接用任务编号。`python bot.py restock` 只做营地补给，`python bot.py run --quest 620011 --resume` 只接管正在进行的指定任务。使用 `python bot.py drill --quest 620011` 会承接实际的龙谷火龙委托、消耗药品，在运行结束时生成同名 Markdown 复盘。

## 实机结果

下表采用游戏结算时间。标为全自动的场次都回读到三次剥取、奖励领取和结算关闭。

| 场次 | 游戏用时 | 力尽 | 完成情况 |
| --- | ---: | ---: | --- |
| `f06b5a` · `600100` | 25 分 00.75 秒 | 0 | 全自动 |
| `99a139` | 6 分 18.45 秒 | 0 | 全自动 |
| `c92539` | 7 分 36.88 秒 | 0 | 全自动 |
| `e04d54` · 动图来源 | 5 分 32.94 秒 | 0 | 自动讨伐，人工领奖 |
| `8c726e` | 8 分 12.62 秒 | 1 | 修正胜利状态判断后全自动结算 |

各场采用的策略版本和怪物体力不同，样本不足以估计通关率。任务目录只表示程序认识这些任务，承接条件取决于本机存档。

## 训练与复盘

要测自己装备的节奏，先在游戏中进入训练场，装备大剑并站到木桶靶附近。以下命令会实发连段输入，记录猎人动作、动画帧、蓄力等级和靶上命中。启动后切回游戏。

```powershell
python calibrate.py measure --suite combo --condition dummy --game "$gameDir"
python calibration/analyze.py
```

逐帧采样保存到 `calibration/runs`，报告生成在 `calibration`。正式狩猎的逐条记录保存在 `runs`。完成一场后，可在项目目录回看最近一场的接敌、用药、受击和命中。

```powershell
$huntLog = Get-ChildItem .\runs\*.jsonl | Sort-Object LastWriteTime -Descending | Select-Object -First 1
python -X utf8 analyze_hunt.py "$($huntLog.FullName)"
```

看日志时，`intent` 是决策，`dispatch=sent` 表示 Windows 已提交输入。猎人是否真正翻滚或出刀要看实际动作，是否打中则看命中回调。道具请求被接受后，还可用背包数量或增益计时验证消耗。对于狩猎，最终 `phase=complete` 表示已完成胜利结算，`failed` 表示游戏判负，`unconfirmed` 表示证据不足以确认完整结算。

## 动作预测

战斗策略采用本机脚本。传感器读取已锁定怪物的动作名、动作库、帧、可见状态与下一动作请求。大部分帧没有下一动作 ID，此时用 `orange/attack_routes.lua` 中观测到的衔接和攻击轨道决定是否先横移、避开吐息方向或预留连段。被打断、换目标、倒地或进入新动作后重新判断。即将命中时由当前动作、距离、方向及猎人取消窗口决定格挡、肩撞或回避。日志中 `enemy_intent` 是原生读数，`combat_plan` 是预测，`intent` 是实际决策。

录像场次中，35 个可核对的动作转换有 31 个与预期一致，匹配样本的提前量中位数约 0.94 秒。该场只有 3 次采到原生的下一动作请求，实际提前约 53 至 85 毫秒。预测统计只覆盖有规则且前台观测连续的片段，不能用作全部招式的预判率或躲避率。

## 开发与许可

测试使用 Python 3.10+ 及独立的 Lua 5.4 环境。可在根目录执行 `python -m unittest discover -s tests`，并在 PowerShell 中运行 `Get-ChildItem tests/*.lua | ForEach-Object { lua $_.FullName }`。

运行所需的任务与动作索引已随源码提供。只有重新提取游戏数据或重新拟合时才需要 [校准工具及其额外依赖](calibration/native/README.md)。原始日志含游戏内状态、会话标识和运行时地址，默认由 Git 忽略。

MHWIAutoBot 是项目暂定名。为兼容已有安装，脚本入口仍为 `OrangeAutoBot.lua`，数据仍写入 `reframework/data/OrangeAutoBot/`。

原创代码采用 [MIT 许可证](LICENSE)。游戏画面及第三方内容的权利归各自权利人，详见 [分发说明](NOTICE.md)。本项目为独立的非官方工具，仅用于离线单人实验。
