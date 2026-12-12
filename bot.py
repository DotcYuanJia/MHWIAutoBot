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


def _snapshot(path):
    """Return the JSON and the timestamp of the very same open file."""
    try:
        if os.name != "nt":
            stream = path.open("rb")
        else:
            # Share reads, writes and deletions with the REFramework writer.
            handle = open_shared(str(path), 0x80000000, 7, None, 3, 0x80, None)
            if handle == ctypes.c_void_p(-1).value:
                return {}, None
            try:
                fd = msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY)
            except OSError:
                kernel.CloseHandle(handle)
                raise
            stream = os.fdopen(fd, "rb")
        # Close before parsing. Windows rename can still fail while a reader
        # holds an existing destination, including with FILE_SHARE_DELETE.
        with stream:
            stamp = os.fstat(stream.fileno()).st_mtime_ns
            raw = stream.read()
        return json.loads(raw.decode("utf-8-sig")), stamp
    except (OSError, UnicodeError, json.JSONDecodeError):
        return {}, None


def read(path):
    return _snapshot(path)[0]


class StatusReader:
    """Avoid repeatedly opening/decoding unchanged status between game ticks."""
    def __init__(self, path):
        self.path = path
        self.stamp = self.status = None

    def poll(self):
        try:
            stamp = self.path.stat().st_mtime_ns
        except OSError:
            self.stamp = self.status = None
            return {}, float("inf")
        if stamp != self.stamp:
            self.status, self.stamp = _snapshot(self.path)
        if self.stamp is None:
            return {}, float("inf")
        # Never grant fresh age to an old command when the pathname has
        # already been replaced by a newer snapshot during parsing.
        return self.status, (time.time_ns() - self.stamp) / 1e9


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


def run(game, data, operation="hunt", quest=None, resume=False, parts=None, trial_seconds=None,
        backend="gamepad"):
    from orange_input import controller_for
    from input_timer import InputTimer
    trial=None
    if trial_seconds is not None:
        from short_trial import Trial
        if operation!="hunt" or str((quest or {}).get("asset_id"))!="600100" or not 1<=trial_seconds<=600:
            raise SystemExit("Short trials require quest 600100 and a contact limit between 1 and 600 seconds.")
        trial=Trial(trial_seconds)
    status_path = data / "status.json"
    initial = read(status_path)
    if not initial.get("boot") or time.time() - status_path.stat().st_mtime > 6:
        raise SystemExit("No live REFramework heartbeat. Load the game and reset scripts.")
    if initial.get("phase") in {"error", "load_error"}:
        raise SystemExit(str(initial.get("detail")))
    if backend=="gamepad" and operation not in ("check","shadow") and initial.get("gamepad_protocol")!=1:
        raise SystemExit("The gamepad scripts are not loaded. Run python bot.py install and reset scripts in REFramework.")
    if operation == "restock" and initial.get("supports_restock") is not True:
        raise SystemExit("Install the updated scripts and reset REFramework scripts before standalone restock.")
    if operation in {"hunt", "check", "drill", "shadow"}:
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
    lock = (data / "worker.lock").open("a+b")
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        lock.close()
        raise SystemExit("A pilot is already running")
    session = uuid.uuid4().hex
    folder = ROOT / "runs"
    folder.mkdir(exist_ok=True)
    trace = folder / (time.strftime("%Y%m%d-%H%M%S") + "-" + session[:6] + ".jsonl")
    cmd = {"boot": initial["boot"], "session": session, "operation": operation, "resume": resume}
    readonly=operation in ("check","shadow")
    cmd["config"]={"input_backend":"readonly" if readonly else backend}
    if parts is not None:
        cmd["config"]["parts"]=parts
    task = "Camp restock"
    if quest:
        cmd["quest"] = quest["asset_id"]
        label = {"check": "Quest check", "hunt": "Offline hunt", "drill": "Wounded Hollow drill",
                 "restock": "Camp restock", "shadow": "Read-only observation"}[operation]
        task = f"{label} · {quest['title']} · {quest['enemy_name']}"
    try:
        controller = controller_for(game / "MonsterHunterWilds.exe",backend,read_only=readonly)
    except (OSError,ValueError,TypeError) as e:
        lock.close()
        raise SystemExit(f"Unable to initialize input. Hunt not started. {e}") from e
    gamepad=backend=="gamepad" and not readonly
    mode=f"Xbox / XInput {controller.slot}" if gamepad else "read-only" if readonly else "keyboard / mouse"
    print(f"{task} · {mode}. Focus the game. F8 stops input. Log: {trace}", flush=True)
    last_seq, last_phase, last_detail, last_record = -1, "", "", 0
    lease, started, focus_last = 0, time.perf_counter(), None
    last_heartbeat = started
    reader = StatusReader(status_path)
    previous_action = None
    detailed = operation in ("shadow","drill") or (operation == "hunt" and cmd.get("quest") == "600100")
    try:
        with trace.open("w", encoding="utf-8", buffering=1) as log, InputTimer(gamepad) as timer:
            if gamepad:
                # XInput sees hot-plug before the game does. Let the
                # game attach while the report stays exactly neutral.
                if not controller.wait_for_game(lambda: ctypes.windll.user32.GetAsyncKeyState(0x77) & 0x8000):
                    return "stopped by F8"
            while True:
                now = time.perf_counter()
                controller.poll()
                if ctypes.windll.user32.GetAsyncKeyState(0x77) & 0x8000:
                    return "stopped by F8"
                if read(data / "stop.json").get("session") == session:
                    return "stopped by command"
                status, file_age = reader.poll()
                foreground = controller.foreground()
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
                    status = dict(status)
                    status["input_backend"]=cmd["config"]["input_backend"]
                    intent = status.get("intent")
                    phase = status.get("phase")
                    detail = status.get("detail")
                    if intent and operation in ("check","shadow"):
                        return "blocked Unexpected input during quest inspection"
                    stop_reason=None
                    if trial and phase not in END and not status.get("outcome"):
                        stop_reason=trial.inspect(phase,status.get("obs") or {},now-started,foreground)
                        if stop_reason:
                            controller.release()
                            status["trial_stop"]=stop_reason
                            if intent:status["dispatch"]="trial_stop"
                    status["status_file_age_ms"] = round(1000*max(0,file_age),2)
                    if last_seq >= 0 and seq>last_seq+1:
                        status["skipped_statuses"] = seq-last_seq-1
                    if intent and phase not in END and not stop_reason:
                        if phase in {"hunt","travel"} and file_age>.25:
                            controller.release()
                            status["dispatch"] = "stale"
                        elif foreground:
                            before = time.perf_counter()
                            sent=controller.apply(intent,obs=status.get("obs"),phase=phase)
                            status["dispatch"] = "sent" if sent else "rejected"
                            if gamepad and sent:
                                status["gamepad"]=controller.last_request
                            status["dispatch_elapsed"] = round(before-started,5)
                            status["dispatch_cost_ms"] = round((time.perf_counter()-before)*1000,3)
                        else:
                            status["dispatch"] = "no_focus"
                    if gamepad:
                        receipts=controller.take_receipts()
                        if receipts:
                            status["xinput_receipts"]=receipts
                    sample = status.get("obs") or {}
                    action = (sample.get("action_name"), sample.get("hunter_action_name"),
                              sample.get("hit_count"), sample.get("body_attack_set"))
                    nearby_ride = (phase == "travel" and cmd.get("quest") == "600100"
                                   and sample.get("mounted") and (sample.get("distance") or 1e6) <= 85)
                    engaged = (phase in {"hunt","shadow"} or nearby_ride) and sample.get("target_found")
                    record_frame = engaged and (action != previous_action or detailed)
                    if (record_frame or stop_reason or phase != last_phase or detail != last_detail or intent or status.get("xinput_receipts")
                            or status.get("item_request") or sample.get("sharpening")
                            or sample.get("offset_response") or now-last_record >= 1):
                        record = dict(status, elapsed=round(now-started, 3), foreground=foreground, operation=operation)
                        if phase in {"hunt", "travel"}:
                            record.pop("supply", None)
                        log.write(json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n")
                        last_record = now
                        previous_action = action
                    if phase != last_phase:
                        print(f"{now-started:7.1f}s {phase}  {status.get('detail','')}", flush=True)
                    last_seq, last_phase, last_detail = seq, phase, detail
                    if stop_reason:
                        print(f"{now-started:7.1f}s sample stop  {stop_reason}",flush=True)
                        return "stopped short trial " + stop_reason
                    if phase in END:
                        if operation == "restock" and status.get("supply"):
                            print(json.dumps(status["supply"], ensure_ascii=False, indent=2))
                        return phase + " " + str(status.get("detail", ""))
                    if phase in {"waiting", "loading", "quest_end", "target_gap", "idle"}:
                        controller.release()
                timer.sleep(.005 if gamepad and foreground else .014)
    finally:
        try:
            controller.close()
        finally:
            try:
                write(data / "command.json", dict(cmd, enabled=False))
            finally:
                lock.close()
        if detailed and trace.exists():
            from analyze_hunt import report
            review = trace.with_suffix(".md")
            try:
                review.write_text(report([trace], 90), encoding="utf-8")
                print(f"Hunt report saved to {review}")
            except (OSError, ValueError) as exc:
                print(f"Could not generate the report. Raw log: {trace}. {exc}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", choices=("gamepad","keyboard"), default="gamepad",
                        help="Use a virtual Xbox controller (default) or keyboard and mouse.")
    parser.add_argument("command", choices=["install", "list", "pick", "check", "run", "drill", "shadow", "restock", "status", "stop"])
    parser.add_argument("--parts", choices=["live","shadow"], help="Compare hit-zone choices in shadow mode or apply them in live mode. The shadow command never sends input.")
    parser.add_argument("--quest", help="Quest ID or exact Chinese title. Use a keyword with list.")
    parser.add_argument("--resume", action="store_true", help="Resume only the specified quest if it is already in progress.")
    parser.add_argument("--trial-seconds", type=int, help="Stop a 600100 trial after this many seconds in contact or a major mistake. The quest keeps running.")
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME)
    args = parser.parse_args()
    if args.trial_seconds is not None and args.command!="run":
        parser.error("--trial-seconds applies only to run")
    if args.resume and args.command not in {"run", "drill"}:
        parser.error("--resume applies only to run and drill")
    if args.quest is not None and args.command not in {"list","check","run","drill","restock","shadow"}:
        parser.error("--quest applies only to list, check, run, drill, shadow, and restock")
    if args.parts and args.command not in {"run","drill","shadow"}:
        parser.error("--parts applies only to run, drill, and shadow")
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
        if args.command in {"pick", "run", "check", "drill","shadow"} or (args.command == "restock" and args.quest is not None):
            quests = catalog()["quests"]
            if args.command == "pick":
                quest = pick_quest([q for q in quests if not q.get("training_only")])
                if quest is None:
                    return 0
            else:
                default = "109005" if args.command == "drill" else DEFAULT_QUEST
                quest = select_quest(quests, default if args.quest is None else args.quest)
        operation = "hunt" if args.command in {"pick", "run"} else args.command
        options={} if args.trial_seconds is None else {"trial_seconds":args.trial_seconds}
        result = run(game, data, operation, quest, args.resume, args.parts, backend=args.input, **options)
        print(result)
        return 0 if result.startswith(("complete", "stopped")) else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
