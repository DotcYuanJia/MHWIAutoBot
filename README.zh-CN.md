# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

《怪物猎人 荒野》Steam 版离线单人狩猎实验。大剑猎人带随从猫，自动接单、追踪、战斗、剥取和领奖。结算页关闭时停止输入。

| 历战王煌雷龙 | 任务编号 | 单人通关 |
| --- | --- | ---: |
| 10★ 沙之古城的睥睨者 | `650002` | **24:31.79** |
| 8★ 无言的闪光 | `600100` | [17:59.63](https://github.com/DotcYuanJia/MHWIAutoBot/commit/754ea9ef9fa38f9bae2d4782a3d888712e3252b2) |

猎人预判破绽提前蓄力，怪物变招时可以肩撞、防御、上捞相杀或翻滚。角部弱点露出时优先用集中贯穿斩。倒地后判断追击风险，安全时尽快起身。鹭鹰龙负责赶路、脱离、回血和磨刀。

<p align="center">
  <img src="docs/media/rey-roar-tackle.gif" width="49%" alt="肩撞顶吼" />
  <img src="docs/media/rey-perfect-guard.gif" width="49%" alt="精确格挡" />
  <img src="docs/media/rey-offset.gif" width="49%" alt="上捞相杀" />
  <img src="docs/media/rey-wake-up.gif" width="49%" alt="眠爆开眠" />
</p>

目前通过 [REFramework](https://github.com/praydog/REFramework) 读取游戏内存，Lua 决策，Python 驱动手柄。接单和部分道具操作仍调用游戏接口。最终目标是仅靠图像识别和手柄完成狩猎。

## 快速开始

准备 64 位 Windows、64 位 Python 3.10+、REFramework 和单人存档。手柄模式需单独安装 [ViGEmBus 1.22.0](https://github.com/nefarius/ViGEmBus/releases/tag/v1.22.0)，该驱动项目已归档。在仓库根目录运行以下命令。

```powershell
python gamepad_runtime.py
python bot.py install
```

游戏已启动时，在 REFramework 里选择 **ScriptRunner → Reset scripts** 并收起面板。进入离线营地，装备大剑，使用默认 Xbox 键位，集中模式设为按住。

双击 [开始狩猎.cmd](开始狩猎.cmd)，输入 `650002` 挑战十星，或直接回车选八星（`600100`），随后切回游戏。**F8 停止输入**，任务可能继续计时，狩猎会消耗道具。猫饭和增益需另行安排。

使用键鼠可跳过驱动和第一条命令，运行 `python bot.py run --quest 650002 --input keyboard`。

<details>
<summary>任务搜索、战报、录像与离线测试</summary>

可用英语、简体中文或日语搜索任务名和怪物名。当前重点调校上面两场活动。可用 `MH_WILDS_GAME_DIR` 指定游戏目录，运行 `check` 时需切回游戏。

```powershell
python bot.py list --quest "煌雷龙"
python bot.py check --quest 650002
python bot.py run --quest 650002
```

默认英文战报与日志保存在 `runs/`。将 `python analyze_hunt.py --lang zh-CN runs/<trace>.jsonl` 中的路径换成实际日志即可生成中文详细复盘。可选用[游戏录像](capture/README.md)。

```powershell
python -m pip install numpy lupa
python -B -X utf8 -m unittest discover -s tests
python -B -X utf8 tests/run_lua.py
```

</details>

[分发说明](NOTICE.md)
