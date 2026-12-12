"""Run each offline Lua test in a separate Lua 5.4 VM through lupa."""
import os
from pathlib import Path


def main():
    try:
        from lupa.lua54 import LuaRuntime
    except ImportError as error:
        raise SystemExit("Offline tests require lupa with Lua 5.4.") from error
    base=Path(__file__).resolve().parent
    os.chdir(base.parent)
    tests=sorted(base.glob("*.lua"))
    if not tests:raise SystemExit("No tests found")
    for path in tests:
        print(path.name,flush=True)
        LuaRuntime().execute(path.read_text(encoding="utf-8-sig"),name="@tests/"+path.name)
    print(f"Passed {len(tests)} independent Lua suites.")


if __name__=="__main__":main()
