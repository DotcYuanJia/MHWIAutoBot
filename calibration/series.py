"""Trace membership is frozen separately from the live rules. No runtime imports."""
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[1]
# One trace per attempt. For #16 only the resumed segment is retained here.
HUNTS = """c72561 d01940 4ab79d ab5b83 0c9c62 727f67 eeec02
95fea6 096685 f06b5a 0f370c dc59b0 e67c96 998c5a 8a0d50 96af2f
7d5a01 a8f64d a7c512 d1bf55 85fbaf 9b535f 5732fa ca85c7 be0595 32add4 1c9c96""".split()
TRAIN_END = 7
FRONT_END = 20
GAMEPAD_START = 17


def trace(n, folder=ROOT/"runs"):
    if not 1 <= n <= len(HUNTS):
        raise ValueError("Unknown historical hunt")
    files = list(folder.glob("*-"+HUNTS[n-1]+".jsonl"))
    if len(files)!=1:
        raise ValueError(f"第 {n} 场应对应一份日志，找到 {len(files)} 份")
    return files[0]


def independent(paths):
    resolved=[p.resolve() for p in paths]
    codes=[p.stem[-6:] for p in resolved]
    if len(set(resolved)) != len(paths) or len(set(codes)) != len(paths):
        raise ValueError("同一场不能重复计入")
    sessions=set()
    for path in resolved:
        with path.open("rb") as f:
            first=json.loads(f.readline())
        session=first.get("session")
        if session and session in sessions:
            raise ValueError("不同文件名指向同一次控制器会话")
        if session:
            sessions.add(session)
