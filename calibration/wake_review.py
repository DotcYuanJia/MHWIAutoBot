"""Review direct first hits, automatic ride use and rear attacks on 600100."""
from collections import Counter
from pathlib import Path
import argparse

if __package__:
    from .air_rail_review import identity, sent, fmt
    from .duel_windows import name, stream, same_hunt
else:
    from air_rail_review import identity, sent, fmt
    from duel_windows import name, stream, same_hunt

ITEM = {"might_seed": "怪力种子", "demon_powder": "鬼人粉尘", "mega_demondrug": "鬼人药 G",
        "demondrug": "鬼人药", "max_potion": "秘药", "ancient_potion": "远古秘药",
        "mega_potion": "回复药 G", "dust_of_life": "生命大粉尘", "lifepowder": "生命粉尘"}
PHASE = {"cSpiritVerticalSlash": "真蓄第一段", "cSpiritVerticalSlash2": "真蓄末段",
         "cStrongVerticalSlash": "强蓄力斩", "cVerticalSlash": "纵斩"}
FAIL = {"position timeout": "站位超时", "sleep disturbed": "睡眠中断", "blocked wake line": "退路受阻",
        "steep approach": "高差过大", "finisher missed": "末段未中", "no sleep loop": "未进入稳定睡眠"}


def run(rows):
    """Do not join through an interrupted read, or reuse a prior sleep callback."""
    items, naps, cuts = [], [], []
    seen, firsts = set(), set()
    moves = Counter()
    stamps = {}
    current = last = nap = cut = None
    for r in rows:
        o = r.get("obs") or {}
        t = r.get("observed_at")
        if not same_hunt(r) or t is None:
            current = last = nap = cut = None
            continue
        key = identity(r)
        if key != current or last is None or not 0 < t-last <= .48:
            nap = cut = None
        current, last = key, t
        stamps.setdefault("start", t)
        if o.get("mounted"):
            stamps.setdefault("mount", t)
        if (o.get("hit_count") or 0) > 0:
            stamps.setdefault("first", t)
        rec = r.get("last_item") or {}
        sig = key + (rec.get("at"), rec.get("name"))
        if (rec.get("name") in ITEM and rec.get("at") is not None and sig not in seen
                and 0 <= t-rec["at"] <= 7):
            items.append(dict(rec, line=r["line"]))
            seen.add(sig)
        cmd = sent(r)
        w = o.get("wakeup") or {}
        if w and w.get("uid") == key[2] and w.get("at") is not None:
            sig = key + (w["at"],)
            if sig not in firsts:
                nap = dict(line=r["line"], at=w["at"], turns=0, barrels=0)
                naps.append(nap)
                firsts.add(sig)
            if nap and nap["at"] == w["at"]:
                for k in ("baseline", "stable", "confirmed", "draw_distance", "draw_yaw",
                          "result", "retry", "alternate", "skip", "stalls", "uncredited"):
                    if k in w:
                        nap[k] = w[k]
                if w.get("pivot"):
                    nap["pivot"] = w["pivot"]
                elif "draw_distance" in w and not nap["turns"]:
                    nap.pop("pivot", None)
                if cmd.get("wake_turn"):
                    nap["turns"] += 1
                    nap.setdefault("turn_start", o.get("hunter_action_frame"))
                nap["barrels"] = max(nap["barrels"], w.get("confirmed") or 0)
                if cmd.get("action") == "attack" and w.get("stage") == "draw":
                    nap["draw_time"] = t
                    nap["draw_line"] = r["line"]
        e = o.get("sleep_first_hit") or {}
        if (nap and "hit" not in nap and nap.get("baseline") is not None
                and nap.get("stable") is not None and e.get("at") is not None
                and e.get("index") == nap["baseline"] + 1 and e.get("uid") == key[2]
                and nap["stable"] <= e["at"] <= t and t-e["at"] < .5):
            nap["hit"] = e
            nap["hit_line"] = r["line"]
            nap["direct_last"] = bool(e.get("direct_hunter") is True and e.get("head_part") is True
                                      and name(e.get("action")) == "cSpiritVerticalSlash2"
                                      and nap.get("draw_time") is not None
                                      and 0 < e["at"]-nap["draw_time"] < 10
                                      and nap.get("result") in (None, "hunter contact"))
        if cut and not 0 < t-cut["at"] <= 1.65:
            cut = None
        if cut:
            if o.get("health") is not None and cut["hp"] is not None:
                cut["loss"] = max(cut["loss"], cut["hp"]-o["health"])
            for e in o.get("hit_parts") or []:
                if (e.get("uid") == key[2] and e.get("direct_hunter") and e.get("at") is not None
                        and cut["at"] < e["at"] <= t and name(e.get("action")) == cut["expected"]):
                    cut.setdefault("contact", e)
        info = o.get("rear_attack") or {}
        if info.get("choice") and (cmd.get("rear_strike") or cmd.get("rear_step")):
            moves[info["choice"]] += 1
            if cmd.get("rear_strike") and cmd.get("action") == "attack":
                expected = "cStrongVerticalSlash" if cmd.get("rear_link") == "strong" else "cVerticalSlash"
                cut = dict(at=t, line=r["line"], hp=o.get("health"), loss=0, info=info, expected=expected)
                cuts.append(cut)
    return dict(stamps=stamps, items=items, naps=naps, moves=moves, cuts=cuts)


def report(source, data):
    stamps = data["stamps"]
    def delta(k):
        return fmt(stamps[k]-stamps["start"]) if k in stamps else "—"
    lines = [f"## {source.stem}", "",
             f"首次捕捉目标至上鸟 {delta('mount')} 秒，至首次命中 {delta('first')} 秒。", ""]
    if data["naps"]:
        lines += ["| 开始行 | 桶 | 起手距离 | 斜出角 | 转向首帧 | 首击行 | 首击 | 伤害 | 结果 |",
                  "|---:|---:|---:|---:|---:|---:|---|---:|---|"]
        for q in data["naps"]:
            e = q.get("hit", {})
            move = name(e.get("action"))
            label = PHASE.get(move, move or "—") if e.get("direct_hunter") else "—"
            note = "末段中头" if q.get("direct_last") else FAIL.get(q.get("result"), "未证实末段开眠")
            if move == "cSpiritVerticalSlash2" and e.get("direct_hunter") and not q.get("direct_last"):
                note = "末段先中，未确认头部"
            if e.get("joint_a"):
                label += " · " + e["joint_a"]
            lines.append(f"| {q['line']} | {q['barrels']} | {fmt(q.get('draw_distance'))} | "
                         f"{fmt(q.get('pivot', {}).get('angle'))} | {fmt(q.get('turn_start'))} | "
                         f"{q.get('hit_line','—')} | {label} | {fmt(e.get('damage'))} | {note} |")
        lines.append("")
    if data["items"]:
        lines += ["| 回读行 | 补给 | 动作 | 净位移（米） | 生效 |", "|---:|---|---|---:|---|"]
        for rec in data["items"]:
            mode = "骑乘" if rec.get("mounted") else name(rec.get("start_action"))
            ok = "是" if rec.get("verified") else "未确认"
            lines.append(f"| {rec['line']} | {ITEM[rec['name']]} | {mode} | {fmt(rec.get('distance_m'))} | {ok} |")
        lines.append("")
    moves = data["moves"]
    hits = sum("contact" in q for q in data["cuts"])
    lines.append(f"新增策略下发追位 {moves['press']+moves['chase']} 次，出刀 {moves['strike']} 次，"
                 f"其中 1.65 秒内观测到预期斩击命中 {hits} 次。")
    lines.append("")
    return lines


def main():
    p = argparse.ArgumentParser()
    p.add_argument("sources", type=Path, nargs="+")
    p.add_argument("--out", type=Path)
    args = p.parse_args()
    lines = ["# 历战王煌雷龙 · 开眠与移动补给", "",
             "起手距离按头部水平距离计，角度为相对头部的计划偏角。首击只追踪同一目标入睡后的首个猎人伤害回调。"
             "放桶数按已确认实体计，不能据此判断爆炸顺序。净位移取自道具请求到结果回读，未确认的使用不计作生效。"
             "追位次数按输入统计，连续修正可能来自同一次机会。", ""]
    for path in args.sources:
        lines.extend(report(path, run(stream(path))))
    text = "\n".join(lines).strip()+"\n"
    if args.out:
        args.out.write_text(text, encoding="utf8")
    else:
        print(text, end="")


if __name__ == "__main__":
    main()
