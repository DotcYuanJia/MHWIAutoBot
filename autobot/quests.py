"""Quest browsing has no dependency on Windows input devices."""
DEFAULT_QUEST = "600100"

REY_EVENTS = {"600100": "A Silent Flash", "650002": "Ruler of the Desert Kingdom"}
TITLE_FIELDS = ("title", "title_zh", "title_ja")
SEARCH_FIELDS = ("asset_id", *TITLE_FIELDS, "enemy_name", "enemy_name_zh", "enemy_name_ja", "stage_symbol")


def rey_mission(obs, quest=None):
    """Validate the event asset against the mission resolved by the live game."""
    quest = quest or {}
    mission = obs.get("quest_id")
    asset = obs.get("quest_asset_id", quest.get("asset_id"))
    # Earlier exported quest catalogs used JSON numbers for asset IDs.
    asset = None if asset is None else str(asset)
    if type(mission) is not int or mission <= 0 or quest.get("mission_id",mission) != mission:
        return False
    if str(quest.get("asset_id",asset)) != str(asset) or obs.get("selected_mission_id",mission) != mission:
        return False
    if mission == 450:
        return asset in (None, "600100")
    return asset == "650002" and obs.get("selected_mission_id") == mission


def matching(quests, query):
    key = query.strip().casefold()
    if key in {"wounded hollow", "龙谷遗址", "竜谷の跡地"}:
        key = "st401"
    return [q for q in quests if any(key in str(q.get(field, "")).casefold() for field in SEARCH_FIELDS)]


def exact_matches(quests, key):
    folded = key.casefold()
    return [q for q in quests if str(q["asset_id"]) == key or any(
        q.get(field) and q[field].casefold() == folded for field in TITLE_FIELDS
    )]


def show_quests(choices):
    for q in choices:
        note = " (training only: first target)" if q.get("training_only") else ""
        arena = "Wounded Hollow" if q["stage_symbol"] == "ST401" else q["stage_symbol"]
        print(f"{q['asset_id']}  ★{q['stars']}  {q['title']}  ·  {q['enemy_name']}  ·  {arena}{note}")


def select_quest(quests, selector):
    key = selector.strip()
    exact = exact_matches(quests, key)
    if len(exact) == 1:
        return exact[0]
    show_quests(exact or matching(quests, key)[:12])
    raise SystemExit("Specify a single quest by ID or its exact title.")


def pick_quest(quests):
    default = select_quest(quests, DEFAULT_QUEST)
    print("Enter a quest ID or its exact title to start. Search in English, Chinese or Japanese. Enter ? to list all quests or q to quit.")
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
        exact = exact_matches(choices, key)
        if len(exact) == 1:
            return exact[0]
        if choices:
            show_quests(choices)
        else:
            print("No matching single-target quests. Try another keyword or a quest ID.")
