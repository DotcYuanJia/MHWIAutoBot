# MHWIAutoBot

**[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md)**

An experimental Great Sword hunting bot for **Monster Hunter Wilds** on Windows (Steam), for offline solo play with a Palico. [MIT license](LICENSE)

The goal is to finish a hunt using only what is visible on screen and standard gamepad input. After the player chooses a quest, the bot would accept it, restock, navigate, find the monster, fight, carve, and claim the rewards. In combat it would recognize an attack's wind-up, capitalize on openings, and cancel its own actions when threatened.

**That goal is not implemented yet.** The current prototype reads game state through REFramework (REF), makes decisions with local Lua rules, and uses Python to send keyboard and mouse input. Some quest and item operations still use in-game interfaces. Vision-only play and gamepad control are not available.

[Gameplay demos](#gameplay-demos) · [Current implementation](#current-implementation) · [Roadmap](#vision-and-gamepad-roadmap) · [Quick start](#quick-start) · [Hunt results](#hunt-results) · [Training and review](#training-and-review)

## Gameplay demos

<p align="center">
  <img src="docs/media/rey-roar-tackle.gif" width="49%" alt="" />
  <img src="docs/media/rey-perfect-guard.gif" width="49%" alt="" />
</p>
<p align="center">
  <img src="docs/media/rey-offset.gif" width="49%" alt="" />
  <img src="docs/media/rey-wake-up.gif" width="49%" alt="" />
</p>

### Tackle through a roar, then land True Charged Slash

![Rathalos rears up to roar. The hunter Tackles while charging, then lands a True Charged Slash.](docs/media/roar-tackle.gif)

The hunter was already charging when Rathalos lifted its head. The controller requested a Tackle on frame 17 of the roar animation. The game confirmed the Tackle around the roar, the hunter did not cover their ears, and health stayed at 150. The hunter charged again and landed the second hit for 516 damage. Later runs also confirmed a Perfect Guard against the roar.

### Roll away from a claw strike and a follow-up bite

![The hunter rolls back and right from Rathalos's swoop, then left from the follow-up bite before pursuing.](docs/media/claw-bite.gif)

The game confirmed both rolls, and the hunter took no damage during either window. The hunter resumed pursuit after the second roll.

### Dodge repeated fireballs

![Rathalos spits fire from the air. The hunter rolls right twice to avoid the flames.](docs/media/fire-dodge.gif)

The three Rathalos GIFs come from the same Rathalos hunt (`620011`), starting at 01:08.65, 02:14.05, and 02:53.03 in the original recording. The clips have action captions and slow down key moments. The bot defeated Rathalos; a person claimed the rewards in that run.

## Current implementation

| Component | What it does today |
| --- | --- |
| State capture | [REFramework and Lua](orange/sensors.lua) observe the hunter and monster, animation frames, joints, health, and items. [Threat observations](orange/threats.lua) provide range and bearing. |
| Combat | The [Great Sword policy](orange/combat.lua) combines move observations, [follow-up predictions](orange/anticipation.lua), cancel windows, and range to choose whether to keep attacking, Tackle, guard, roll, or sheathe and move. |
| Quest flow | The [Lua runtime](orange/runtime.lua) coordinates quest acceptance, restocking, tracking, combat, and results. Some steps depend on internal game interfaces. |
| Input | The [Python controller](bot.py) exchanges local JSON with Lua. The [Win32 input layer](orange_input.py) sends keyboard and mouse input to the foreground game. |
| Verification | [Hit events](orange/hits.lua) and the [hunt report](analyze_hunt.py) distinguish requested inputs from observed actions, damage, and results. |

## Vision and gamepad roadmap

1. **Compare recordings against telemetry offline.** Align video and REF observations; measure false alarms, missed cues, and detection latency for each move. Start with monster wind-ups, hunter posture, health, stamina, and items.
2. **Move combat input to a gamepad.** Calibrate the sticks, camera, and button timing in the Training Area before testing combat cancel windows.
3. **Remove the runtime dependency on internal game state.** Run the full quest loop from camp and back with REF disabled. Measure clear rate, time, faints, and manual interventions.

These are planned milestones. The Arch-Tempered Rey Dau pilot, **A Silent Flash** (`600100`), has not been cleared end to end autonomously.

## Quick start

Requires Windows, the installed Steam game, Python 3.10 or newer, and a compatible release from the [REFramework project](https://github.com/praydog/REFramework). The Python controller uses only the standard library. Use an offline solo save.

1. In Steam, choose **Manage → Browse local files**. Find the folder with `MonsterHunterWilds.exe`, follow the upstream REFramework instructions, and confirm that the game creates `reframework\autorun`.
2. Open PowerShell in the project directory that contains `bot.py`. Paste the game directory when prompted:

   ```powershell
   $gameDir = Read-Host "Game directory containing MonsterHunterWilds.exe"
   python bot.py install --game "$gameDir"
   ```

3. If the game is open, select **ScriptRunner → Reset scripts** in REFramework, close its panel, and enter your own offline save. In camp, equip a Great Sword and use the default keyboard and mouse bindings.
4. In the same PowerShell window, check the quest and start one hunt, then focus the game:

   ```powershell
   python bot.py list --quest 620011
   python bot.py check --quest 620011 --game "$gameDir"
   python bot.py run --quest 620011 --game "$gameDir"
   ```

After installation, double-click `Start Hunt.cmd` to choose a quest interactively. Press Enter on a blank prompt to choose `600100`. The launcher and CLI prompts are in English; quest and monster names still come from the existing Chinese catalog. A quest ID works regardless of the documentation language. Exact Chinese titles are still accepted.

Input pauses when the game loses focus. **Press F8 to stop the bot and take over.** If the heartbeat is missing, reload the game scripts and use `python bot.py status --game "$gameDir"` to inspect the state. The launcher can find Steam libraries automatically, or you can set `MH_WILDS_GAME_DIR`.

- `python bot.py restock` restocks at camp using available supplies.
- `python bot.py run --quest 620011 --resume` takes over only a matching quest already in progress.
- `python bot.py drill --quest 620011` starts a real hunt, can consume supplies, and writes a Markdown review alongside its log.

## Hunt results

Times are from the in-game results. All fully automated runs confirmed three carves, reward claims, and the results screen closing.

| Run | In-game time | Faints | Result |
| --- | ---: | ---: | --- |
| `f06b5a` · `600100` | 25:00.75 | 0 | Fully automated |
| `99a139` | 6:18.45 | 0 | Fully automated |
| `c92539` | 7:36.88 | 0 | Fully automated |
| `e04d54` (GIF source) | 5:32.94 | 0 | Automated hunt; manual reward claim |
| `8c726e` | 8:12.62 | 1 | Fully automated after the victory-state fix |

These runs used different policy versions and monster health values and cannot establish a clear rate. Quest availability depends on the player's save and events.

## Training and review

Enter the Training Area, equip a Great Sword, and stand by the barrel target. The first command sends actual inputs, so switch back to the game after starting it.

```powershell
python calibrate.py measure --suite combo --condition dummy --game "$gameDir"
python calibration/analyze.py
```

Training samples go to `calibration/runs`; reports go to `calibration`. To review the latest hunt from the repository root:

```powershell
$huntLog = Get-ChildItem .\runs\*.jsonl | Sort-Object LastWriteTime -Descending | Select-Object -First 1
python -X utf8 analyze_hunt.py "$($huntLog.FullName)"
```

In a trace, `intent` is the decision and `dispatch=sent` means Windows received the input request. The observed move and hit events show what happened in the game. `phase=complete` means the win and settlement were confirmed; `failed` means the game reported a loss; `unconfirmed` means the evidence was incomplete.

The [follow-up rules](orange/attack_routes.lua) make predictions when the game does not expose a next-move request. In the recorded run, 31 of 35 eligible transitions matched, with a median lead of around 0.94 seconds for the matches. There were only three native next-move requests, observed around 53–85 ms ahead. These figures cover a subset of one run: they are not general accuracy or dodge-rate figures.

## Development and license

Run Python tests with `python -m unittest discover -s tests` and, with Lua 5.4 in PowerShell, `Get-ChildItem tests/*.lua | ForEach-Object { lua $_.FullName }`. The required quest and action indexes ship with the source; [calibration tooling and extra dependencies](calibration/native/README.md) are only needed to rebuild them. Raw game logs are not tracked.

MHWIAutoBot is a working title. The existing `OrangeAutoBot.lua` entry point and `reframework/data/OrangeAutoBot/` data path remain for compatibility.

Original code is under the [MIT license](LICENSE). Game footage and third-party content belong to their respective owners; see the [distribution notice](NOTICE.md). This is an independent, unofficial tool for offline solo experiments only.
