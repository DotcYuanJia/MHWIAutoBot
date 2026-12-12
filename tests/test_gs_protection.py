from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from calibration.native import gs_protection as gs


class GreatSwordProtectionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not gs.INDEX.is_file() or not gs.MOTION.is_file():
            raise unittest.SkipTest("Requires locally generated Great Sword motion and protection indexes")
        cls.table = json.loads(gs.INDEX.read_bytes())
        cls.motions = cls.table["motions"]

    def fields(self, key, name):
        return [p for t in self.motions[key]["tracks"] for p in t["properties"]
                if p["field"] == name]

    def test_scan_and_recompute_edges(self):
        self.assertEqual(len(self.table["banks"]), 44)
        self.assertEqual(self.table["motion_sha256_lf"],
                         sha256(gs.MOTION.read_bytes().replace(b"\r\n", b"\n")).hexdigest())
        self.assertEqual({k: b["fields"]["_TechnicalGuradFlag"] for k, b in self.table["banks"].items()
                          if "_TechnicalGuradFlag" in b["fields"]}, {"20": [120, 125, 405]})
        for m in self.motions.values():
            for track in m["tracks"]:
                for p in track["properties"]:
                    if "candidate_edges" in p:
                        self.assertEqual(gs.edges(p["keys"]), p["candidate_edges"])
        with self.assertRaises(ValueError):
            gs.edges([[0, "0", 184, 4]])
        with self.assertRaises(ValueError):
            gs.edges([[2, "0", 29, 4], [1, "0", 28, 4]])

    def test_shoulder_protection_precedes_contact_and_cancel(self):
        for key in ("20/217", "20/279", "20/280"):
            row = self.motions[key]
            self.assertEqual(row["name"], "wp00_00_217")
            self.assertEqual(self.fields(key, "_HyperArmor")[0]["candidate_edges"], [[0, 40]])
            self.assertEqual(self.fields(key, "_ActionFlag1")[0]["candidate_edges"], [[0, 25]])
            self.assertEqual(self.fields(key, "_SuperArmor")[0]["candidate_edges"], [[0, None]])
            self.assertEqual(self.fields(key, "_UseTrigger")[0]["keys"], [[20, "0", 7, 4]])
            self.assertEqual(self.fields(key, "_TriggerTypeFixed")[0]["cost_names"], ["WP00_TACKE"])
            hit, = row["attack_keys"]
            self.assertEqual((hit["start"], hit["last_request"], hit["off"]), (20, 30, 31))
            self.assertEqual(row["cancel_first_key"]["embedded"], [{"_Dodge": 58, "_Guard": 58}])
        self.assertEqual(self.motions["20/319"]["frames"], 18)
        self.assertEqual(self.fields("20/319", "_HyperArmor")[0]["candidate_edges"], [[0, None]])
        self.assertFalse(self.fields("20/319", "_UseTrigger"))
        starts = {m[1]: m[2] for m in self.motions["20/217"]["connect"]["transitions"] if m[0] == "wp00_00"}
        self.assertEqual((starts[60], starts[319]), (10, 16))

    def test_technical_guard_is_not_guard_end_or_reaction(self):
        for key, count in (("20/120", 1), ("20/125", 2), ("20/405", 1)):
            flags = self.fields(key, "_TechnicalGuradFlag")
            self.assertEqual(len(flags), count)
            for p in flags:
                self.assertEqual(p["candidate_edges"], [[0, 20]])
        for key in ("20/121", "20/122", "20/127", "20/129"):
            self.assertFalse(self.fields(key, "_TechnicalGuradFlag"))
        self.assertEqual(self.motions["20/122"]["cancel_first_key"]["embedded"][0]["_Guard"], 15)
        self.assertEqual(self.motions["20/129"]["cancel_first_key"]["embedded"][0]["_Guard"], 40)

    def test_parry_does_not_grant_pre_hit_hyper_armor(self):
        row = self.motions["20/476"]
        self.assertFalse(self.fields("20/476", "_HyperArmor"))
        self.assertEqual(self.fields("20/476", "_ParryImmdiate")[0]["candidate_edges"], [[47, None]])
        self.assertEqual([(a["start"], a["last_request"], a["off"]) for a in row["attack_keys"]],
                         [(24, 56, 57), (25, 48, 49)])
        self.assertEqual(self.fields("20/480", "_HyperArmor")[0]["candidate_edges"], [[0, 204]])

    def test_fixed_stamina_enum_and_weapon_fields(self):
        costs = self.table["stamina"]
        for name, fixed, value in (("WP00_TACKE", 18, 25), ("BASIC_DODGE", 2, 25),
                                    ("GUARD_S", 13, 10), ("GUARD_M", 14, 25), ("GUARD_L", 15, 40),
                                    ("GUARD_TECH", 16, 10), ("GUARD_TECH_GUARD_M", 34, 15),
                                    ("GUARD_TECH_GUARD_L", 33, 25), ("GUARD_TECH_M", 17, 25)):
            self.assertEqual(costs[name], {"kind": "Trigger", "fixed_id": fixed, "value": value})
        self.assertEqual(costs["WP00_PARRY_CHARGE"]["kind"], "Continuous")
        for key in ("0/55", "20/60"):
            self.assertEqual(self.fields(key, "_TriggerTypeFixed")[0]["cost_names"], ["BASIC_DODGE"])
        fields = self.table["parameters"]
        self.assertEqual(fields["_TackleHyperArmorDamageReduceRate"], .3)
        self.assertEqual(fields["_JustTackleHyperArmorDamageReduceRate"], .1)
        self.assertEqual(fields["_GuardKireajiReduce_Tech"], 5)

    def test_review_rejects_gaps_and_other_weapons(self):
        def sample(t, mid, frame, weapon=0):
            obs = dict(weapon_type=weapon, hunter_motion_bank_id=20, hunter_motion_id=mid,
                       hunter_action_frame=frame, guard_active=True, just_guard_action=mid == 129,
                       sharpness=100 if mid == 120 else 95, stamina=150 if mid == 120 else 125)
            return json.dumps(dict(elapsed=t, obs=obs)).encode()

        lines = [sample(0, 120, 10), sample(.04, 129, 1), sample(.1, 120, 7), sample(.4, 129, 2),
                 sample(.5, 120, 14), sample(.51, 120, 15, 1), sample(.52, 129, 1)]
        path = Mock()
        path.open.return_value = BytesIO(b"\n".join(lines))
        report = gs.review([path])
        self.assertEqual(report["rows"], 6)
        self.assertEqual(report["states"]["129"]["just"], 3)
        self.assertEqual(report["transitions"]["120->129"]["count"], 1)
        self.assertEqual(report["transitions"]["120->129"]["sharpness"], {5: 1})


if __name__ == "__main__":
    unittest.main()
