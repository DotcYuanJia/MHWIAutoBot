# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

An offline solo hunting bot for **Monster Hunter Wilds** on Steam. One Great Sword hunter and a Palico handle the quest from acceptance to carving, rewards and return to camp.

**A Silent Flash · Arch-Tempered Rey Dau · 18:30.40 · Zero faints** · [Tested build](https://github.com/DotcYuanJia/MHWIAutoBot/commit/20bca911998cb9a5fed4af51aae50c32855328b8)

The bot now uses a virtual Xbox controller by default. It adjusts position for paired wing sweeps and returning glides, then chooses an offset, guard or follow-up. Later guard and charge adjustments have only been tested offline.

<p align="center">
  <img src="docs/media/rey-roar-tackle.gif" width="49%" alt="Tackle through a roar" />
  <img src="docs/media/rey-perfect-guard.gif" width="49%" alt="Perfect Guard" />
  <img src="docs/media/rey-offset.gif" width="49%" alt="Offset Rising Slash" />
  <img src="docs/media/rey-wake-up.gif" width="49%" alt="Wake-up hit with bombs" />
</p>

[REFramework](https://github.com/praydog/REFramework) reads game memory. Lua makes decisions and Python sends controller input. Some quest and item actions still use game interfaces. The goal is to hunt using screen recognition and controller input alone.

## Quick start

Use 64-bit Windows, 64-bit Python 3.10+, REFramework and a solo save. For controller input, install [ViGEmBus 1.22.0](https://github.com/nefarius/ViGEmBus/releases/tag/v1.22.0) separately. The driver project is archived. Run these commands in the repository root.

```powershell
python gamepad_runtime.py
python bot.py install
```

If the game is running, select **ScriptRunner → Reset scripts** in REFramework and close the panel. At offline camp, equip a Great Sword, use default Xbox bindings and set Focus Mode to hold.

Open `Start Hunt.cmd`, enter a quest ID or press Enter for `600100`, then switch to the game. **F8 stops input.** The quest timer can keep running and hunts consume items.

For keyboard and mouse, skip ViGEmBus and the first command. Start with `python bot.py run --quest 600100 --input keyboard`.

<details>
<summary>Other commands and offline tests</summary>

To specify the game directory, set `MH_WILDS_GAME_DIR`. Switch back to the game during `check`.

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

Earlier clips · [Roar](docs/media/roar-tackle.gif) · [Roll](docs/media/claw-bite.gif) · [Fireballs](docs/media/fire-dodge.gif) · [Distribution notice](NOTICE.md)
