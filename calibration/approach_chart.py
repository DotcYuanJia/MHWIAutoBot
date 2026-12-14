"""Refresh the offline route chart from the same score() as the game."""
import hashlib
import itertools
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / 'calibration' / '接敌模型-20261214.html'
ROUTES = ('walk', 'run', 'roll', 'roll_stow')


def calculate(root=ROOT):
    from lupa.lua54 import LuaRuntime
    lua = LuaRuntime()
    lua.globals().project = root.resolve().as_posix()
    score = lua.execute('package.path=project.."/?.lua"; return require("orange.approach").score')
    groups = itertools.product((-3, 0, 3, 5), (1.4, 2.2, 3, 4.5), (.4, .62, .9), (0, 25, 40))
    for speed, seconds, stamina, angle in groups:
        rows = []
        for n in range(61):
            row = score(5 + .25 * n, speed, stamina, seconds, angle)
            values = [round(1000 * row[key][field]) for key in ROUTES for field in ('eta', 'score')]
            rows.append([ROUTES.index(row['choice']), *values])
        yield rows


def refresh(page, root=ROOT):
    samples = json.dumps(list(calculate(root)), separators=(',', ':'))
    updated, count = re.subn(r'(<script type="application/json" id="samples">).*?(</script>)',
                             lambda m: m[1] + samples + m[2], page, flags=re.DOTALL)
    if count != 1:
        raise ValueError("expected a single route data block")
    sources = (root / 'orange' / p for p in ('approach.lua', 'approach_cost.lua', 'gs_cost.lua'))
    tag = hashlib.sha256(b''.join(p.read_bytes() for p in sources)).hexdigest()[:12]
    return re.sub(r'脚本版本 [a-f0-9]{12}', '脚本版本 ' + tag, updated)


if __name__ == '__main__':
    updated = refresh(CHART.read_text(encoding='utf8'))
    CHART.write_text(updated, encoding='utf8', newline='\n')
    print(CHART)
