"""Run one offline solo hunt: accept the quest, track the target, fight, and claim rewards."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import re
import shutil
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parent


def steam_game():
    """Respect an explicit override and check Steam's registered libraries."""
    if os.getenv("MH_WILDS_GAME_DIR"):
        return Path(os.environ["MH_WILDS_GAME_DIR"])
    steam = Path(os.getenv("ProgramFiles(x86)", "C:/Program Files (x86)")) / "Steam"
    if os.name == "nt":
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
                steam = Path(winreg.QueryValueEx(key, "SteamPath")[0])
        except OSError:
            pass
    folder = Path("steamapps/common/MonsterHunterWilds")
    try:
        config = (steam / "steamapps/libraryfolders.vdf").read_text(encoding="utf-8-sig")
    except (OSError, UnicodeError):
        config = ""
    libraries = [steam] + [Path(p.replace("\\\\", "\\")) for p in re.findall(r'"path"\s+"([^"]+)"', config)]
    return next((p / folder for p in libraries if (p / folder / "MonsterHunterWilds.exe").is_file()), steam / folder)


DEFAULT_GAME = steam_game()
END = {"complete", "skipped", "failed", "unconfirmed", "blocked", "error", "load_error"}
DEFAULT_QUEST = "600100"


if os.name == "nt":
    import msvcrt
    from ctypes import wintypes
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    open_shared = kernel.CreateFileW
    open_shared.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                            wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    open_shared.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]


def read(path):
    try:
        if os.name != "nt":
            return json.loads(path.read_text(encoding="utf-8-sig"))
        # REFramework replaces status.json by rename. FILE_SHARE_DELETE lets
        # that rename proceed even during a read of the previous snapshot.
        handle = open_shared(str(path), 0x80000000, 7, None, 3, 0x80, None)
        if handle == ctypes.c_void_p(-1).value:
            return {}
        try:
            fd = msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY)
        except OSError:
            kernel.CloseHandle(handle)
            raise
        with os.fdopen(fd, "r", encoding="utf-8-sig") as stream:
            return json.load(stream)
    except (OSError, UnicodeError, json.JSONDecodeError):
        return {}


def write(path, data):
    tmp = path.with_name(path.name + "." + str(os.getpid()) + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    for attempt in range(5):
        try:
            os.replace(tmp, path)
            break
        except PermissionError:
            if attempt == 4:
                raise
            time.sleep(0.015)


def catalog():
    document = read(ROOT / "orange" / "quests.json")
    if document.get("schema") != 1 or not document.get("quests"):
        raise SystemExit("Quest catalog is missing or uses an unsupported version. Check orange/quests.json.")
    return document


def matching(quests, query):
    key = query.strip().casefold()
    if key in {"wounded hollow", "龙谷遗址"}:
        key = "st401"
    return [q for q in quests if any(key in str(q.get(field, "")).casefold()
                                     for field in ("asset_id", "title", "enemy_name", "stage_symbol"))]


def show_quests(choices):
    for q in choices:
        note = " (training only: first target)" if q.get("training_only") else ""
        arena = "Wounded Hollow" if q["stage_symbol"] == "ST401" else q["stage_symbol"]
        print(f"{q['asset_id']}  ★{q['stars']}  {q['title']}  ·  {q['enemy_name']}  ·  {arena}{note}")


def select_quest(quests, selector):
    key = selector.strip()
    exact = [q for q in quests if key in (q["asset_id"], q["title"])]
    if len(exact) == 1:
        return exact[0]
    show_quests(exact or matching(quests, key)[:12])
    raise SystemExit("Specify a single quest by ID or its exact Chinese title.")


def pick_quest(quests):
    default = select_quest(quests, DEFAULT_QUEST)
    print("Enter a quest ID or its exact Chinese title to start. Search by keyword, enter ? to list all quests, or q to quit.")
    while True:
        try:
            key = input(f"Quest [Enter for {default['asset_id']} - {default['title']}] > ").strip()
        except (EOFError, KeyboardInterrupt):
            return None
        if not key:
            return default
        if key.casefold() == "q":
            return None
        choices = matching(quests, "" if key == "?" else key)
        exact = [q for q in choices if key in (q["asset_id"], q["title"])]
        if len(exact) == 1:
            return exact[0]
        if choices:
            show_quests(choices)
        else:
            print("No matching single-target quests. Try another keyword or a quest ID.")


def install(game, data):
    autorun = game / "reframework" / "autorun"
    if not ((game / "dinput8.dll").is_file() and autorun.is_dir()):
        raise SystemExit("REFramework or its autorun directory is missing")
    (autorun / "orange").mkdir(exist_ok=True)
    data.mkdir(parents=True, exist_ok=True)
    write(data / "quests.json", catalog())
    for path in [ROOT / "OrangeAutoBot.lua", *sorted((ROOT / "orange").glob("*.lua"))]:
        target = autorun / path.relative_to(ROOT)
        shutil.copyfile(path, target.with_suffix(".lua.tmp"))
        os.replace(target.with_suffix(".lua.tmp"), target)
    print("Installed. In a running game select REFramework > ScriptRunner > Reset scripts.")


def run(game, data, operation="hunt", quest=None, resume=False):
    from orange_input import Executor
    status_path = data / "status.json"
    initial = read(status_path)
    if not initial.get("boot") or time.time() - status_path.stat().st_mtime > 6:
        raise SystemExit("No live REFramework heartbeat. Load the game and reset scripts.")
    if initial.get("phase") in {"error", "load_error"}:
        raise SystemExit(str(initial.get("detail")))
    if operation == "restock" and initial.get("supports_restock") is not True:
        raise SystemExit("Install the updated scripts and reset REFramework scripts before standalone restock.")
    if operation in {"hunt", "check", "drill"}:
        if initial.get("quest_protocol") != 1:
            raise SystemExit("Run python bot.py install, then reload the scripts in REFramework.")
        if quest is None:
            quest = select_quest(catalog()["quests"], DEFAULT_QUEST)
        installed = read(data / "quests.json")
        if installed.get("schema") != 1 or quest not in installed.get("quests", []):
            raise SystemExit("The installed quest catalog does not match this project. Reinstall and reload the scripts.")
        if operation == "hunt" and quest.get("training_only"):
            raise SystemExit("This quest is for Wounded Hollow training only. Use drill.")
        if operation == "drill" and quest["stage_symbol"] != "ST401":
            raise SystemExit("drill is only available for Wounded Hollow quests.")
    controller = Executor(game / "MonsterHunterWilds.exe")
    # b054e0: three counts per requested degree turned this camera only
    # 0.31 degrees. Correct most of the error and re-read bearing each tick.
    controller.mouse_counts_per_degree = 7.2
    lock = (data / "worker.lock").open("a+b")
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        raise SystemExit("A pilot is already running")
    session = uuid.uuid4().hex
    folder = ROOT / "runs"
    folder.mkdir(exist_ok=True)
    trace = folder / (time.strftime("%Y%m%d-%H%M%S") + "-" + session[:6] + ".jsonl")
    cmd = {"boot": initial["boot"], "session": session, "operation": operation, "resume": resume}
    task = "Camp restock"
    if quest:
        cmd["quest"] = quest["asset_id"]
        label = {"check": "Quest check", "hunt": "Offline hunt", "drill": "Wounded Hollow drill"}[operation]
        task = f"{label} · {quest['title']} · {quest['enemy_name']}"
    print(f"{task}. Focus the game. F8 stops input. Log: {trace}", flush=True)
    last_seq, last_phase, last_detail, last_record = -1, "", "", 0
    lease, started, focus_last = 0, time.monotonic(), None
    last_heartbeat = started
    previous_action = None
    try:
        with trace.open("w", encoding="utf-8", buffering=1) as log:
            while True:
                now = time.monotonic()
                controller.poll()
                if ctypes.windll.user32.GetAsyncKeyState(0x77) & 0x8000:
                    return "stopped by F8"
                if read(data / "stop.json").get("session") == session:
                    return "stopped by command"
                status = read(status_path)
                foreground = controller.foreground()
                try:
                    file_age = time.time() - status_path.stat().st_mtime
                except FileNotFoundError:
                    file_age = float("inf")
                if not status or file_age > 3:
                    controller.release()
                    if now - last_heartbeat > 15:
                        return "game heartbeat expired"
                    time.sleep(0.015)
                    continue
                last_heartbeat = now
                if status.get("boot") != initial["boot"]:
                    return "game scripts were reloaded"
                if now >= lease or foreground != focus_last:
                    write(data / "command.json", dict(cmd, enabled=foreground, until_time=int(time.time())+2))
                    lease, focus_last = now + 0.45, foreground
                seq = status.get("sequence")
                if status.get("session") == session and seq != last_seq:
                    intent = status.get("intent")
                    phase = status.get("phase")
                    detail = status.get("detail")
                    if intent and operation == "check":
                        return "blocked Unexpected input during quest inspection"
                    if intent and phase not in END:
                        if foreground:
                            status["dispatch"] = "sent" if controller.apply(intent) else "rejected"
                        else:
                            status["dispatch"] = "no_focus"
                    sample = status.get("obs") or {}
                    action = (sample.get("action_name"), sample.get("hunter_action_name"),
                              sample.get("hit_count"), sample.get("body_attack_set"))
                    engaged = phase == "hunt" and sample.get("target_found")
                    record_frame = engaged and (action != previous_action or operation == "drill")
                    if record_frame or phase != last_phase or detail != last_detail or intent or status.get("item_request") or now-last_record >= 1:
                        record = dict(status, elapsed=round(now-started, 3), foreground=foreground)
                        if phase in {"hunt", "travel"}:
                            record.pop("supply", None)
                        log.write(json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n")
                        last_record = now
                        previous_action = action
                    if phase != last_phase:
                        print(f"{now-started:7.1f}s {phase}  {status.get('detail','')}", flush=True)
                    last_seq, last_phase, last_detail = seq, phase, detail
                    if phase in END:
                        if operation == "restock" and status.get("supply"):
                            print(json.dumps(status["supply"], ensure_ascii=False, indent=2))
                        return phase + " " + str(status.get("detail", ""))
                    if phase in {"waiting", "loading", "quest_end", "target_gap", "idle"}:
                        controller.release()
                time.sleep(0.014)
    finally:
        controller.release()
        write(data / "command.json", dict(cmd, enabled=False))
        lock.close()
        if operation == "drill" and trace.exists():
            from analyze_hunt import report
            review = trace.with_suffix(".md")
            try:
                review.write_text(report([trace], 90), encoding="utf-8")
                print(f"Drill report saved to {review}")
            except (OSError, ValueError) as exc:
                print(f"Could not generate the drill report. Raw log: {trace}. {exc}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["install", "list", "pick", "check", "run", "drill", "restock", "status", "stop"])
    parser.add_argument("--quest", help="Quest ID or exact Chinese title. Use a keyword with list.")
    parser.add_argument("--resume", action="store_true", help="Resume only the specified quest if it is already in progress.")
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME)
    args = parser.parse_args()
    if args.resume and args.command not in {"run", "drill"}:
        parser.error("--resume applies only to run and drill")
    if args.quest is not None and args.command not in {"list", "check", "run", "drill"}:
        parser.error("--quest applies only to list, check, run, and drill")
    game = args.game.resolve()
    data = game / "reframework" / "data" / "OrangeAutoBot"
    if args.command == "list":
        choices = matching(catalog()["quests"], args.quest or "")
        show_quests(choices)
        print(f"{len(choices)} matching quests. Availability depends on your save and in-game events.")
    elif args.command == "install":
        install(game, data)
    elif args.command == "status":
        path = data / "status.json"
        state = read(path)
        if state:
            state["heartbeat_age_seconds"] = round(max(0, time.time()-path.stat().st_mtime), 2)
        print(json.dumps(state, ensure_ascii=False, indent=2) if state else "No game heartbeat")
    elif args.command == "stop":
        cmd = read(data / "command.json")
        if cmd.get("session"):
            write(data / "stop.json", {"session": cmd["session"]})
            print("Stop requested")
    else:
        quest = None
        if args.command in {"pick", "run", "check", "drill"}:
            quests = catalog()["quests"]
            if args.command == "pick":
                quest = pick_quest([q for q in quests if not q.get("training_only")])
                if quest is None:
                    return 0
            else:
                default = "109005" if args.command == "drill" else DEFAULT_QUEST
                quest = select_quest(quests, default if args.quest is None else args.quest)
        operation = "hunt" if args.command in {"pick", "run"} else args.command
        result = run(game, data, operation, quest, args.resume)
        print(result)
        return 0 if result.startswith(("complete", "stopped")) else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
