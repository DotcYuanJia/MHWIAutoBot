"""Verify and publish the Lua module tree. No game input or process control."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
from tempfile import NamedTemporaryFile

ENTRY = Path("OrangeAutoBot.lua")
CATALOG = Path("orange/quests.json")
REQUIRE = re.compile(r"""\brequire\s*\(\s*["'](orange\.[\w.]+)["']\s*\)""")
HOST = ("bot.py", "gamepad_input.py", "gamepad_runtime.py", "input_timer.py",
        "orange_input.py", "xbox_target.py", "short_trial.py", "gamepad.json")


def lua_sources(root: Path) -> list[Path]:
    """Refuse dangling local imports before touching a running installation."""
    files = sorted(p.relative_to(root) for p in (root / "orange").rglob("*.lua") if p.is_file())
    files.append(ENTRY)
    modules = {".".join(p.with_suffix("").parts) for p in files}
    for rel in files:
        code = (root / rel).read_text(encoding="utf-8-sig")
        for dep in REQUIRE.findall(code):
            if dep not in modules:
                raise ValueError(f"{rel} requires {dep}")
    return files


def fingerprint(root: Path, paths) -> str:
    h = hashlib.sha256()
    for rel in sorted(map(Path,paths)):
        h.update(rel.as_posix().encode("utf8")+b"\0")
        h.update(hashlib.sha256((root / rel).read_bytes()).digest())
    return h.hexdigest()[:16]


def host_version(root: Path) -> str | None:
    paths = [k for k in HOST if (root / k).is_file()]
    paths += [p.relative_to(root) for p in (root/"autobot").glob("*.py")]
    return fingerprint(root, paths) if paths else None


def atomic(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(mode="wb",dir=path.parent,prefix=".orange-",suffix=".tmp",delete=False) as tmp:
        temp = Path(tmp.name)
        try:
            tmp.write(content)
        except BaseException:
            tmp.close()
            temp.unlink(missing_ok=True)
            raise
    try:
        os.replace(temp,path)
    finally:
        temp.unlink(missing_ok=True)


def install(root: Path, game: Path, data: Path) -> dict:
    autorun = game / "reframework" / "autorun"
    if not (game / "dinput8.dll").is_file() or not autorun.is_dir():
        raise ValueError("REFramework or its autorun directory is missing")
    files = lua_sources(root)
    body = json.loads((root/CATALOG).read_bytes())
    if body.get("schema") != 1 or not body.get("quests"):
        raise ValueError("Quest catalog missing or unsupported")
    manifest = dict(schema=1, build=fingerprint(root,[*files,CATALOG]), modules=len(files))
    # Publish modules before the entry point. Never remove other mods.
    outputs = [(data/"quests.json", (root/CATALOG).read_bytes())]
    outputs += [(autorun/path,(root/path).read_bytes()) for path in files]
    outputs.append((data/"build.json",json.dumps(manifest).encode("ascii")))
    changed = []
    try:
        for target,content in outputs:
            previous = target.read_bytes() if target.exists() else None
            if previous == content:
                continue
            atomic(target,content)
            changed.append((target,previous))
            if target.read_bytes()!=content:
                raise OSError(f"Verification failed for {target}")
    except BaseException as original:
        failed=[]
        for target,previous in reversed(changed):
            try:
                if previous is None:
                    target.unlink(missing_ok=True)
                else:
                    atomic(target,previous)
            except OSError as exc:
                failed.append(str(exc))
        if failed:
            raise OSError("Incomplete rollback " + " / ".join(failed)) from original
        raise
    return dict(manifest, updated=len(changed))
