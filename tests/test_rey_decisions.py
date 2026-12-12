from copy import deepcopy
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from calibration.native import rey_decisions as rey


class ReyDecisionEvidence(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        native = ROOT / "calibration" / "native"
        if not all((native / key).is_file() for key in ("rey_decisions.json", "rey_motion.json", "enemy_ai.json")):
            raise unittest.SkipTest("Requires the locally rebuilt Rey Dau decision, motion and enemy AI indexes")
        cls.data = json.loads((native / "rey_decisions.json").read_bytes())
        cls.motion = json.loads((native / "rey_motion.json").read_bytes())
        cls.baseline = json.loads((native / "enemy_ai.json").read_bytes())["monsters"]["EM0156_00_0"]

    def test_every_argument_accounted_for_once(self):
        for name, table in self.data["tables"].items():
            self.assertTrue(table["uses_export"])
            self.assertEqual(table["rows"], 0)
            self.assertEqual(table["counts"], self.baseline["tables"][name]["argument_class_counts"])
            selectors = {(r["action_guid"], r.get("variant_guid")): r["selectors"][name]
                         for r in self.data["action_routes"] if name in r["selectors"]}
            self.assertEqual(selectors, {(r["guid"], r.get("variant_guid")): r["arg_indices"]
                                         for r in self.baseline["tables"][name]["selectors"]})
            ids = [i for group in selectors.values() for i in group]
            ids.extend(i for groups in table["predicates"].values() for group in groups for i in group["args"])
            ids.extend(i for group in table.get("skips", []) for i in group["args"])
            self.assertEqual(sorted(ids), list(range(sum(table["counts"].values()))))

    def test_inactive_defaults_and_compound_predicates(self):
        arg = {"$type": "cCheckStatusArg", "_EditCategory": "BAD_CONDITION",
               "BadConditions": {"_EditArg": "STUN"}, "Status": {"_EditArg": "ANGRY"}}
        self.assertEqual(rey.predicate(arg, {}, {}), {"BAD_CONDITION": "STUN"})
        group, = self.data["tables"]["commonattack"]["predicates"]["ConditionCommandArg"]
        self.assertEqual(group["args"], [99, 529])
        self.assertEqual([p["spec"] for p in group["spec"]], [{"EditArg": "MAX"}, {"variable": "timer9"}])
        self.assertEqual(self.data["variables"]["timer9"]["default"], 60)
        self.assertEqual(self.data["stages"]["resources"]["RAILGUN_CHARGE"]["thresholds"], [0, 30, 70])
        self.assertEqual(self.data["attack_hit_rows"], [0, 0, 0, 0])
        self.assertTrue(all("Eat" in r["class"] for r in self.data["end_distance"]))

    def test_spark_component_depends_on_selected_variant(self):
        def selected(name):
            return {r["variant"]: r for r in self.data["action_routes"]
                    if r["class"] == name and r["selectors"]}

        slash = selected("cSlash")
        self.assertEqual(slash[-1]["costs"]["acSpark"], 70)
        for variant in (0, 1, 2):
            self.assertNotIn("acSpark", slash[variant]["components"])
        for name in ("cSlashLeftDouble", "cSlashRightDouble"):
            routes = selected(name)
            self.assertEqual(set(routes), {-1, 3, 6})
            for route in routes.values():
                self.assertIn("acRequestAction", route["components"])
                self.assertEqual(route["costs"]["acSpark"], 70)

    def test_turn_and_refresh_precede_actual_release_request(self):
        for leaf, refresh, turn, shot_id, launch in (
            ("2/37", [101], [], 0, 111),
            ("2/58", [49], [[51, 90, 150]], 1, 107),
            ("2/206", [0, 51], [[52, 75, 30]], 14, 101),
            ("2/238", [29], [[31, 47, 90]], 1, 78),
            ("2/348", [31, 122], [], 11, 177),
        ):
            row = self.data["motions"][leaf]
            self.assertEqual(row["refresh"], refresh)
            self.assertEqual(row["turn"], turn)
            requests = [pair for track in self.motion["motions"][leaf]["timing"]
                        if track["kind"] == "shell_create" for pair in track["request_keys"]]
            self.assertIn([launch, shot_id], requests)
        self.assertEqual(self.data["motions"]["2/95"]["shift"], [[0, 13, 0, 8]])
        self.assertEqual(self.data["motions"]["2/37"]["speed"][0][-1], [0, 8192, 0, 0, 0, 0])
        self.assertEqual(self.data["disable_chain_tags"], {"Tail": 114})
        with self.assertRaises(ValueError):
            list(rey.spans({"value": [[1, 2], [5, 4]]}, "value"))

    def test_tree_disagreement_cannot_be_used_as_a_single_phase(self):
        trees = self.data["trees"]
        self.assertEqual(trees["50/343"]["common"]["refresh"], [31, 122])
        self.assertNotIn("refresh", trees["50/242"]["common"])
        self.assertNotIn("turn", trees["50/242"]["common"])
        for key, tree in trees.items():
            self.assertEqual(tree["children"], self.motion["motions"][key]["tree_candidates"])
            for field, value in tree["common"].items():
                for leaf in tree["children"]:
                    self.assertEqual(self.data["motions"][leaf][field], value)

    def test_shell_index_is_distinct_from_fixed_id(self):
        shells = self.data["shells"]
        for key, shell in shells.items():
            self.assertEqual(shell["hash"], self.motion["shells"][key]["hash"])
            self.assertEqual(shell["collision"], self.motion["shells"][key]["attack_collision_id"])
        self.assertEqual(shells["28"]["index"], 25)
        king = [r for r in self.data["area_shells"] if any(s["slot"] == 25 for s in r["shells"])]
        self.assertEqual(len(king), 11)
        for row in king:
            self.assertEqual(row["this_bit"], "UNIQUE_01")
            for shell in row["shells"]:
                if shell["slot"] == 25:
                    self.assertEqual((shell["id"], shell["collision"]), (28, 15))

    def test_delayed_children_count_lifespan_but_not_parent_lifetime(self):
        shells = {int(k): v for k, v in self.data["shells"].items()}
        waves = rey.terrain_candidates(shells)
        self.assertEqual(waves, self.data["terrain_candidates"])
        expected = {0: {1.6, 1.8}, 1: {1.3, 1.4, 1.5}, 7: {1.2}, 9: {1.0, 1.2}, 18: set()}
        for source, times in expected.items():
            self.assertEqual({w["attack_s"] for w in waves if w["ids"][0] == source}, times)
        for wave in waves:
            self.assertEqual(shells[wave["ids"][-2]]["collision"], -1)
            self.assertIn(shells[wave["ids"][-1]]["collision"], {6, 12})
            self.assertAlmostEqual(wave["attack_s"] - wave["warning_s"], 1)
        shells[22] = deepcopy(shells[22])
        shells[22]["children"][0]["id"] = 22
        with self.assertRaises(ValueError):
            rey.terrain_candidates(shells)


if __name__ == "__main__":
    unittest.main()
