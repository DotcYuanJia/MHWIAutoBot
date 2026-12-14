"""Quest browsing has no dependency on Windows input devices."""
DEFAULT_QUEST = "600100"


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
