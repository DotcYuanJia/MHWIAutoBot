# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

An experimental offline hunting bot for **Monster Hunter Wilds** on Steam. One Great Sword hunter and a Palico accept the quest, track the target, fight, carve and collect rewards. Input stops when the results screen closes.

| Arch-Tempered Rey Dau | Quest ID | Solo clear |
| --- | --- | ---: |
| 10★ Ruler of the Desert Kingdom | `650002` | **24:31.79** |
| 8★ A Silent Flash | `600100` | [17:59.63](https://github.com/DotcYuanJia/MHWIAutoBot/commit/754ea9ef9fa38f9bae2d4782a3d888712e3252b2) |

The hunter starts charging before a predicted opening and can switch to a tackle, guard, offset or roll if Rey Dau changes course. Focus Slash: Perforate targets the exposed horns. After a knockdown, the hunter checks for a follow-up before getting up. The Seikret handles travel, escapes, healing and sharpening.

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

Open [Start Hunt.cmd](Start%20Hunt.cmd) and enter `650002` for 10★ or press Enter for 8★ (`600100`). Switch back to the game. **F8 stops input.** The quest timer can keep running and hunts consume items. Manage meals and buffs separately.

For keyboard and mouse, skip ViGEmBus and the first command. Run `python bot.py run --quest 650002 --input keyboard`.

<details>
<summary>Quest search, reports, recording and offline tests</summary>

Search by quest or monster name in English, Simplified Chinese or Japanese. Only the two events above have this level of combat tuning. Set `MH_WILDS_GAME_DIR` to override game discovery. Switch back to the game during `check`.

```powershell
python bot.py list --quest "Rey Dau"
python bot.py check --quest 650002
python bot.py run --quest 650002
```

Hunts save English summaries and traces under `runs/`. For detailed Chinese diagnostics, run `python analyze_hunt.py --lang zh-CN runs/<trace>.jsonl` with your trace path. [Game recording](capture/README.md) is optional.

```powershell
python -m pip install numpy lupa
python -B -X utf8 -m unittest discover -s tests
python -B -X utf8 tests/run_lua.py
```

</details>

[Distribution notice](NOTICE.md)
