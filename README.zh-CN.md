# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

《怪物猎人 荒野》Steam 版离线单人狩猎机器人。大剑猎人带随从猫，自动接单、补给、赶路、战斗、剥取、领奖并回营。

**无言的闪光 · 历战王煌雷龙 · 18 分 30.40 秒 · 零力尽** · [实测版本](https://github.com/DotcYuanJia/MHWIAutoBot/commit/20bca911998cb9a5fed4af51aae50c32855328b8)

默认使用虚拟 Xbox 手柄。针对双扫和起跳折返滑翔，猎人会提前调整站位，择机上捞相杀、格挡或追击。后续的格挡和蓄力衔接调整仅做过离线验证。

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

双击 `开始狩猎.cmd`，输入任务编号或直接回车选择 `600100`，随后切回游戏。**F8 停止输入**，任务可能继续计时，狩猎会消耗道具。

使用键鼠时可跳过驱动和第一条命令，运行 `python bot.py run --quest 600100 --input keyboard`。

<details>
<summary>其他命令与离线测试</summary>

可用 `MH_WILDS_GAME_DIR` 指定游戏目录。运行 `check` 时需切回游戏。

```powershell
python bot.py list --quest 600100
python bot.py check --quest 600100
python bot.py --help
```

```powershell
python -m pip install numpy lupa
python -B -X utf8 -m unittest discover -s tests
python -B -X utf8 tests/run_lua.py
```

</details>

早期演示 · [顶吼](docs/media/roar-tackle.gif) · [翻滚](docs/media/claw-bite.gif) · [躲避吐息](docs/media/fire-dodge.gif) · [分发说明](NOTICE.md)
