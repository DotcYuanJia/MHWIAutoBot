import unittest
from pathlib import Path
from calibration.duel_windows import measure, text_report, state


def hunt():
    root = dict(boot="B", session="A", foreground=True)
    target = dict(quest_id=450, target_found=True, target_id=23, target_legendary=2,
                  playing=True, target_unique_index=4, target_hp=35550, target_max_hp=35550)
    e = dict(uid=4, index=1, at=4., damage=400., part_index=0, part_category=0,
             head_part=True, direct_hunter=True, attack_type="app.cAttackParamPl",
             action="app.Wp00Action.cVerticalSlash")
    return [
        dict(root, phase="departing", elapsed=1),
        dict(root, phase="travel", elapsed=3, obs=target),
        dict(root, phase="hunt", elapsed=4, obs=dict(target, hit_parts=[e], hit_count=1,
             health=122, hunter_action_name=e["action"])),
        dict(root, phase="hunt", elapsed=4.25, obs=dict(target, hit_parts=[e], health=0)),
        dict(root, phase="hunt", elapsed=603.1, obs=dict(target, target_hp=5000)),
        dict(root, phase="complete", elapsed=740, outcome="success", quest={"asset_id": "600100"},
             result_info=dict(mission_id=450, end_type=2, weapon_type=0, members=1,
                              clear_time_ms=662190)),
    ]


class DuelWindows(unittest.TestCase):
    def test_full_and_gaps(self):
        s = measure(hunt())
        self.assertTrue(s["cleared"])
        self.assertEqual(len(s["hits"]), 1)
        self.assertEqual(s["counts"]["zero"], 1)
        self.assertEqual(s["first"], 1.)
        self.assertEqual(s["hp600"], 5000)
        self.assertEqual(sum(s["spans"].values()), 1.25)
        report = text_report(Path("pilot.jsonl"), s)
        self.assertIn("11 分 02.19 秒", report)
        self.assertIn("| cVerticalSlash | 1 | 1/1 | 400.0", report)
        self.assertNotIn("入箱记录不完整", report)
        self.assertIn("结算页面已关闭", report)

    def test_interrupted_or_wrong_result(self):
        self.assertFalse(measure(hunt()[1:])["cleared"])
        for key, value in (("members", 2), ("weapon_type", 5), ("end_type", 3), ("mission_id", 44)):
            rows = hunt()
            rows[-1]["result_info"][key] = value
            self.assertFalse(measure(rows)["cleared"])
        for i, key, value in [(1, "boot", "C"), (-1, "session", "B"), (3, "foreground", False)]:
            rows = hunt()
            rows[i][key] = value
            self.assertFalse(measure(rows)["cleared"])
        rows = hunt()
        rows[1]["obs"]["target_hp"] = 8000
        self.assertFalse(measure(rows)["cleared"])
        rows = hunt()
        rows[2]["obs"]["hit_parts"][0]["uid"] = 33
        self.assertFalse(measure(rows)["hits"])

    def test_movement_state(self):
        row = hunt()[2]
        row["obs"]["hunter_action_name"] = "app.Wp00Action.cDodgeToDash"
        self.assertNotIn("翻滚", state(row))
        row["obs"]["hunter_action_name"] = "app.Wp00Action.cDodgeBack"
        self.assertIn("翻滚", state(row))
