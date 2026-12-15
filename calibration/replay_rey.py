"""Replay foreground observations through the current Lua policy, without a game.

Optional offline dependency: lupa with Lua 5.4. Commands are never dispatched.
Observed player states remain those of the original run after a changed input.
"""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if not __package__:
    import sys
    sys.path.insert(0, str(ROOT))
from autobot.quests import rey_mission
CASES = {
    "c72561": (154.078, 203.375),
    "d01940": (174.922, 352.813),
    "4ab79d": (98.969, 117.438, 173.485, 196.422, 198.125, 224.125,
               392.453, 402.453, 474.297, 529.250, 822.891, 972.219),
    "ab5b83": (170.17,171.62,171.77,365.75,365.94,370.28,701.594,1129.453,
               534.80,544.16,563.61,600.78,643.61,825.23,825.88,
               843.52,872.89,1231.38,1724.84,1725.48),
    "0c9c62": (107.125,162.281,174.687,241.375,489.937,608.766,707.062,973.109,1266.828,1537.609),
    "727f67": (111.48,163.672,164.859,301.2,560.28,603.34,711.64,862.48),
    "eeec02": (94.25,101.0,148.70,152.25,172.06,175.33,493.44,496.81,517.72,
               595.64,635.59,638.42,654.0,656.31,683.92),
    "95fea6": (119.20,120.41,163.95,164.22,179.08,180.31,425.95,427.94,565.22,1307.61,1386.08,1386.59),
    "096685": (150.75,152.91,183.03,185.34,201.16,278.55,337.86,377.26,464.17,536.08),
    "f06b5a": (132.11,135.09,143.23,193.14,268.25,293.45,359.17,464.45,465.11,503.36,504.91,
               567.55,647.97,737.25,791.92,888.64,889.83,967.55,1308.89),
    "0f370c": (132.50,132.62,136.984,212.38,277.937,368.031,372.578,388.656,514.703,690.75,768.672,903.094),
    "dc59b0": (103.828,148.109,231.422,270.578,325.406,348.562,352.203,406.625,486.187,
               520.093,564.718,599.172,772.734,780.609,870.062,1253.422,1350.984,1399.781),
    "e67c96": (125.484,150.984,154.437,181.093,209.953,226.14,303.45,400.83,455.234,
               725.22,773.5,781.70,830.843,876.22),
    "998c5a": (84.907,85.750,89.313,89.829,92.297,94.969,96.954,102.985,103.11,105.922,107.172,
               109.469,125.829,127.204,128.532,137.297,140.891,141.047),
    "8a0d50": (112.719,123.937,124.062,143.016,144.203,144.281,150.734,156.219,183.766,214.328,261.219,261.344),
}


def describe(order):
    if not order:
        return "—"
    fields=[str(order[k]) for k in ("action","direction","tackle_source") if order.get(k)]
    if order.get("sprint"):fields.append("+sprint")
    return " ".join(fields)


def replay(path, times, root=ROOT, observe=None, prepare=None):
    from lupa.lua54 import LuaRuntime
    lua = LuaRuntime()
    lua.globals().project = root.resolve().as_posix()
    # Never fill a missing archived module from the candidate checkout.
    lua.execute('package.path=project.."/?.lua"')
    new = lua.eval('function(backend) return require("orange.combat").new({input_backend=backend}) end')
    decide = lua.eval("""function(bot, o, now)
        local i, reason = bot:step(o,now)
        return i,reason
    end""")
    remaining = set(times)
    session = last = None
    count = 0
    rows = []
    for lineno,line in enumerate(path.open(encoding="utf-8-sig"),1):
        try:
            r=json.loads(line)
        except json.JSONDecodeError:
            if not line.endswith("\n"):break
            raise
        r["line"]=lineno
        o = r.get("obs") or {}
        if not (r.get("foreground") and r.get("phase") in ("hunt","travel")
                and r.get("observed_at") is not None and o.get("target_found")
                and rey_mission(o,r.get("quest")) and o.get("target_profile")=="rey_dau"):
            session=last=None
            continue
        key = r.get("session"),r.get("boot"),o.get("quest_id"),o.get("target_unique_index"),r.get("input_backend")
        if key != session or last is None or not 0<r["observed_at"]-last<=.65:
            bot,session = new(r.get("input_backend")),key
        last=r["observed_at"]
        # Recompute decisions and transient response records from sensor inputs.
        for field in ("combo_defense","gs_response","combat_plan","rey_response","rey_recovery_frames",
                      "wakeup","sneak_report","tackle_lead_frames","rail_escape","pursuit",
                      "threat_timeline","order_result","aim_decision","decision_owner","charge_request",
                      "rey_draw_sector","rey_lane_yaw","ride_crossing","combo_ack","guard_contact_eta",
                      "rey_spark_frame","rey_spark_second","roar_frames_left","roar_response",
                      "approach_prediction","glide_path","roll_sheathe","offset_response","sharpening",
                      "ground_escape","sharpen_selection","ride_orbit","pressure","rey_chain",
                      "early_draw","rail_timing","gs_plan","gs_route","gs_clock","gs_chain","hit_route",
                      "offset_declined","beam_risk","storm","storm_result","finisher_result","strike_exposure",
                      "exchange","rey_forecast","rey_readback","rey_tempo","rey_selection","early_chain","rescue_deferred",
                      "rey_attention","strike_plan","air_rail","weak_leap","field_route","front_read","approach_cost","jab_recovery",
                      "rear_attack","decision_stage","decision_change","prediction_hint","chain_hint",
                      "sheathe_rate","offset_plan","offset_timing","focus_buffer","hunt_mode","offense","interaction",
                      "clearance","remote_current","radial_status","radial"):
            o.pop(field, None)
        live=lua.table_from(o,recursive=True)
        if prepare:
            prepare(lua, live, r["observed_at"])
        action,reason = decide(bot,live,r["observed_at"])
        if observe:
            observe(r,action,reason,live)
        count += 1
        match = next((t for t in remaining if abs(t-r["elapsed"])<.026), None)
        if match is not None:
            remaining.remove(match)
            name = (o.get("hunter_action_name") or "").rsplit(".",1)[-1]
            new_order = {k:action[k] for k in ("action","direction","tackle_source","sprint")} if action else None
            rows.append((r["elapsed"], name, describe(r.get("intent")), describe(new_order),reason))
    if not count or remaining:
        raise ValueError(f"{path.name} 找不到可比快照 {sorted(remaining)}")
    return count,rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs",nargs="+",type=Path)
    parser.add_argument("--at", type=float,nargs="+", help="Controller seconds to inspect in a single run")
    args = parser.parse_args()
    if args.at and len(args.logs)!=1:
        parser.error("--at requires one log")
    print("# 煌雷龙攻防决策回放\n")
    print("重放前台战斗与追踪采样，比较同一读数下两版指令。后续帧仍是原实机轨迹，不能据此判定新版实际命中或避伤。"
          "只重放战斗决策层。原记录中的界面道具请求不走按键派发，use_item 也不代表使用成功。"
          "失焦、目标切换、无效帧或采样相隔超过 0.65 秒时重建策略。没有地形接触坐标时使用几何备用判断。破折号表示本次没有新指令。")
    for path in args.logs:
        times=args.at or CASES.get(path.stem.rsplit("-",1)[-1])
        if not times:
            parser.error("Supply --at for a new log")
        n,events=replay(path,times)
        print(f"\n## {path.stem} · {n} 条观测\n")
        print("| 秒 | 猎人动作 | 当场原始指令 | 新版指令 | 新版日志原因 |")
        print("| ---: | --- | --- | --- | --- |")
        for t,h,old,new,why in events:
            print(f"| {t:.3f} | {h} | {old} | {new} | {why} |")


if __name__=="__main__":
    main()
