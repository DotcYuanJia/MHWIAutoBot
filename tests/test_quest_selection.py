import io
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

import bot


class QuestSelection(unittest.TestCase):
    def setUp(self):
        self.quests = bot.catalog()["quests"]

    def test_local_ids_and_exact_titles_agree(self):
        ids = {q["asset_id"] for q in self.quests}
        self.assertEqual(len(ids), len(self.quests))
        self.assertTrue(all(q.isdigit() and len(q) == 6 for q in ids))
        for title, asset in (("无言的闪光", "600100"), ("龙吼奏碧落", "620011")):
            self.assertEqual(bot.select_quest(self.quests, title), bot.select_quest(self.quests, asset))
        arena = bot.matching(self.quests, "龙谷遗址")
        self.assertIn("620011", [q["asset_id"] for q in arena])
        self.assertTrue(all(q["stage_symbol"] == "ST401" for q in arena))
        self.assertEqual(bot.matching(self.quests, "Wounded Hollow"), arena)
        self.assertTrue(bot.select_quest(self.quests, "109005")["training_only"])

    def test_default_picker_prompts_are_english(self):
        output = io.StringIO()
        with redirect_stdout(output), patch("builtins.input", return_value="q") as read_input:
            self.assertIsNone(bot.pick_quest(self.quests))
        self.assertIn("Enter a quest ID", output.getvalue())
        self.assertIn("Quest [Enter for 600100", read_input.call_args.args[0])

    def test_quest_restock_does_not_start_a_hunt(self):
        with patch("sys.argv", ["bot.py", "restock", "--quest", "无言的闪光"]), \
                patch("bot.run", return_value="complete") as run, redirect_stdout(io.StringIO()):
            self.assertEqual(bot.main(), 0)
        self.assertEqual(run.call_args.args[2], "restock")
        self.assertEqual(run.call_args.args[3]["asset_id"], "600100")

    def test_keywords_and_ambiguous_names_do_not_start_a_hunt(self):
        with redirect_stdout(io.StringIO()):
            with self.assertRaises(SystemExit):
                bot.select_quest(self.quests, "煌雷龙")
            duplicate = dict(bot.select_quest(self.quests, "600100"), asset_id="999999")
            with self.assertRaises(SystemExit):
                bot.select_quest(self.quests + [duplicate], "无言的闪光")
            with patch("builtins.input", side_effect=["火龙", "620011"]):
                self.assertEqual(bot.pick_quest(self.quests)["asset_id"], "620011")
            with patch("builtins.input", side_effect=EOFError):
                self.assertIsNone(bot.pick_quest(self.quests))
