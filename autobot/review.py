"""English summaries of the same observations used by the detailed hunt review."""
from .quests import REY_EVENTS


def outcome_key(run):
    if run.get("trial_stop"):
        return "trial"
    phase = run["final_phase"]
    result = run.get("result") or {}
    mission = (run.get("quest") or {}).get("mission_id")
    if (phase == "unconfirmed" and run.get("outcome") == "success"
            and mission is not None and result.get("mission_id") == mission
            and result.get("end_type") == 2 and (result.get("clear_time_ms") or 0) > 0):
        return "clear_only"
    return phase


def action_lines(count, sharp, focus):
    lines = []
    if count["offset"] or count["started"]:
        lines.append(f"- Offset Rising Slash had {count['offset']} inputs, {count['started']} observed starts, "
                     f"{count['counter']} confirmed offsets and {count['follow_seen']} observed follow-ups.")
    if count["storm_sent"]:
        lines.append(f"- {count['storm_sent']} guard inputs targeted delayed lightning. "
                     f"The game registered {count['storm_perfect']} perfect guards in those windows.")
    if focus is not None:
        lines.append(f"- Focus Slash had {count['pierce']} inputs and {count['finish']} follow-up inputs. "
                     f"Matched sequences showed {focus['contact']} contacts and {focus['critical']} weak-point staggers.")
    if count["stone"]:
        lines.append(f"- The hunter requested sharpening {count['stone']} times. "
                     f"Sharpness recovered {sum(bool(s['verified']) for s in sharp.values())} times.")
    if count["error"]:
        lines.append(f"- The trace recorded {count['error']} sensor errors.")
    return lines


def _combat_lines(king):
    lines = ["", "| Foreground samples | Hunter hits | Hunter damage | HP lost in drops of 10+ | Stun time |",
             "| --- | ---: | ---: | ---: | ---: |"]
    for label, window in (("First 90 s of contact", king["first90"]), ("Full trace", king["full"])):
        if window is None:
            continue
        hits = f"{window['hits']:.0f}" if window["callback_time"] else "n/a"
        damage = f"{window['damage']:.1f}" if window["callback_time"] else "n/a"
        lost = f"{window['hp_lost']:.1f}" if window["health_time"] else "n/a"
        stun = f"{window['stun_time']:.1f} s" if window["stun_coverage"] else "n/a"
        lines.append(f"| {label} | {hits} | {damage} | {lost} | {stun} |")
    lines += ["", "Hunter damage uses consecutive readings for the same target, up to 0.65 s apart. "
              "Background time, gaps and counter resets start a new baseline. Stun time includes roar reactions."]
    return lines


def english_report(summaries):
    lines = ["# Hunt report"]
    if not summaries:
        lines += ["", "No traces found."]
    for path, run in summaries:
        if not run:
            lines.extend(["", f"## {path.stem}", "", "No combat samples."])
            continue
        goal = run.get("quest") or {}
        king = run.get("king") or {}
        asset = str(goal.get("asset_id") or king.get("asset_id") or "")
        title = REY_EVENTS.get(asset) or goal.get("title") or "Hunt"
        lines.extend(["", f"## {title} · {run['name']}", ""])
        if run.get("opening_only"):
            lines.append("No confirmed close contact.")
        else:
            key = outcome_key(run)
            outcome = {"complete": "Cleared and closed the results screen", "failed": "Quest failed",
                       "blocked": "Hunt blocked", "trial": "Trial stopped", "unconfirmed": "Clear unconfirmed",
                       "clear_only": "Cleared, reward collection unconfirmed"}.get(key, "No final result recorded")
            result = run.get("result") or {}
            ms = result.get("clear_time_ms") or 0
            if (key in ("complete", "clear_only") and ms > 0 and goal.get("mission_id") is not None
                    and result.get("mission_id") == goal["mission_id"]):
                minutes, centis = divmod(int(ms) // 10, 6000)
                outcome += f" · {minutes}:{centis // 100:02d}.{centis % 100:02d}"
            lines += [f"**{outcome}**", "", f"First and last target HP readings were {run['target_start']:.1f} "
                      f"and {run['target_last']:.1f}. Target HP fell by {run['damage']:.1f} across sampled "
                      f"drops in the first {run['duration']:.1f} s, including damage from other sources."]
            if run.get("trial_stop"):
                lines += ["", f"Input stopped ({run['trial_stop']}). The quest timer may still be running."]
            loot = run.get("loot") or {}
            if loot.get("carve_requests") or loot.get("carve_animations"):
                lines.append(f"- Carving had {loot.get('carve_requests', 0)} requests and "
                             f"{loot.get('carve_animations', 0)} observed animations.")
            lines.extend(run["execution"])
            attempts, matches, _ = run["forecasts"]
            if attempts:
                lines.append(f"- {sum(matches.values())} of {sum(attempts.values())} predictions matched the next move.")
            radial = run["radial"]
            if radial:
                lines.append(f"- The controller sent {radial['radial_page']} menu page changes and "
                             f"{radial['radial_use']} item inputs. These counts measure input only.")
        opening = run.get("opening")
        if opening:
            lines.append(f"- Sneak attack attempts totaled {opening['attempts']}. "
                         + ("The trace confirmed damage." if opening["hit"] else "No damage was confirmed."))
        if run.get("wakes"):
            n = sum(w["first"] is not None for w in run["wakes"])
            lines.append(f"- {n} of {len(run['wakes'])} sleep windows recorded a first hit after sleep.")
        if king:
            lines.extend(_combat_lines(king))
    return "\n".join(lines) + "\n"
