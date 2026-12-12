from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from calibration.hitbox_coverage import (
    BODY, MIX, SHOT, SPARK, UNKNOWN, audit, body_interval, body_tracks, pair,
    read_tracks, report, state,
)


def row(t, f=3, hp=150, *, clip=96, index=None, request=5, age=.01):
    obs = dict(quest_id=450, target_id=23, target_legendary=2, target_unique_index=44,
               playing=True, target_found=True, health=hp, max_health=150,
               action_name="app.Em0156_00Action.cBladeSwing", motion_bank_id=2,
               motion_id=clip, action_frame=f, body_attack_diag={"state": "no_current_request"})
    if index is not None:
        obs.update(body_attack_diag={"state": "enabled"}, body_attack_at=100+t-age,
                   body_attack_distance=0.5, body_attack_resource=1, body_attack_set=request,
                   body_attack_activation=7, body_attack_shape="via.physics.CapsuleShape",
                   body_attack_index=index, body_attack_shapes=10, body_attack_ambiguous=False)
    return dict(line=round(t*1000)+1, elapsed=t, observed_at=100+t, foreground=True,
                phase="hunt", session="A", boot="B", obs=obs)


class CoverageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not (Path(__file__).resolve().parents[1] / "calibration/native/rey_motion.json").is_file():
            raise unittest.SkipTest("Requires a locally generated rey_motion.json")
        cls.body = body_tracks()
        cls.shells = read_tracks()

    def audit(self, *rows):
        return audit(rows, self.body, self.shells)

    def test_native_separate_windows_and_integer_end_frame(self):
        self.assertEqual(body_interval(row(0, 7), row(.1, 8.36), self.body), {5})
        self.assertEqual(body_interval(row(0, 9), row(.1, 11), self.body), set())
        self.assertEqual(body_interval(row(0, 121, clip=187), row(.1, 124, clip=187), self.body), {3})
        self.assertEqual(body_interval(row(0, 130, clip=187), row(.1, 160, clip=187), self.body), set())
        self.assertEqual(body_interval(row(0, 165, clip=187), row(.1, 171, clip=187), self.body), {15})

    def test_no_lookahead_or_selection_on_shape(self):
        a, b = row(0, clip=95), row(.1, 2, 80, index=4)
        x = self.audit(a, b).losses[0]
        self.assertEqual(x.group, BODY)
        for s in (.35, .60):
            w = x.window(s)
            self.assertTrue(w["first"] and w["idle"])
            self.assertFalse(w["live"] or w["matched"] or w["empty"] or w["complete"])
        a = row(0, clip=95, index=4, request=7)
        x = self.audit(a, b).losses[0]
        self.assertTrue(x.window(.35)["live"])
        self.assertFalse(x.window(.35)["matched"])
        self.assertEqual(self.audit(row(0), row(.1, hp=80)).losses[0].group, BODY)

    def test_frame_coverage_gate_is_independent_of_losses(self):
        rows = [row(0, index=0), row(.1), row(.2, index=1, request=12),
                row(.3, index=2), row(.4, 25, index=1)]
        for r in rows:
            r["obs"]["distance"] = 40
        rows[3]["obs"]["distance"] = 40.1
        z = self.audit(*rows)
        self.assertFalse(z.losses)
        self.assertEqual(z.track_rows, {"live": 1, "idle": 1, "other": 1})

    def test_zero_disabled_missing_idle_and_old_physics_are_distinct(self):
        a = row(0, index=0)
        a["obs"].update(body_attack_shapes=0, body_attack_diag={"state": "disabled", "readable": 4})
        self.assertEqual(state(a), "empty")
        self.assertTrue(self.audit(a, row(.1, hp=80)).losses[0].window(.35)["empty"])
        a["obs"]["body_attack_diag"]["readable"] = 0
        self.assertEqual(state(a), "unknown")
        self.assertEqual(state(row(0)), "idle")
        self.assertEqual(state(row(0, index=0, age=.121)), "unknown")
        self.assertEqual(state(row(0, index=0, age=-.01)), "unknown")
        x = self.audit(row(0, index=0, age=.05), row(.34, hp=90)).losses[0]
        self.assertFalse(x.window(.35)["matched"])
        self.assertTrue(x.window(.60)["matched"])

    def test_same_request_new_activation_is_not_a_switch(self):
        a, b = row(0, index=1), row(.1, index=5)
        self.assertEqual(pair(a, b), "switch")
        b["obs"]["body_attack_activation"] += 1
        self.assertIsNone(pair(a, b))
        b["obs"]["body_attack_activation"] -= 1
        b["obs"]["body_attack_ambiguous"] = True
        self.assertIsNone(pair(a, b))
        self.assertIsNone(pair(a, row(.3, index=5)))
        self.assertIsNone(pair(a, row(.05, index=5, age=.06)))
        c = row(.2, index=5)
        x = self.audit(a, row(.1, index=5), c, row(.3, hp=100)).losses[0]
        self.assertTrue(x.window(.35)["same"] and x.window(.35)["switch"])
        x = self.audit(a, row(.1), c, row(.3, hp=100)).losses[0]
        self.assertFalse(x.window(.35)["switch"])

    def test_separate_shells_overlaps_and_uncertain_losses(self):
        a, b = row(0, 15), row(.1, 17)
        middle = [row(.4, 32), row(.75, 60), row(.95, 77)]
        self.assertEqual(self.audit(a, b, *middle, row(1.1, 82, 90)).losses[0].group, SPARK)
        self.assertEqual(self.audit(a, b, *middle, row(1.1, 4, 90, clip=99)).losses[0].group, MIX)
        a = row(0, 18)
        a["obs"]["rail_events"] = {"beam": {"id": 18, "collision": 13, "at": 99.96}}
        self.assertEqual(self.audit(a, row(.1, 20, 90)).losses[0].group, SHOT)
        a["obs"].pop("rail_events")
        self.assertEqual(self.audit(a, row(.1, 20, 90)).losses[0].group, UNKNOWN)

    def test_reset_and_adjacent_terminal_read(self):
        a = row(0, hp=1)
        b = row(.1, hp=0)
        b["phase"] = "quest_end"
        z = self.audit(a, b)
        self.assertEqual(len(z.losses), 1)
        self.assertIn("L1–101", report([("synthetic", z)]))
        for field, value in (("foreground", False), ("boot", "Z"), ("observed_at", 100.451)):
            self.assertFalse(self.audit(a, {**b, field: value}).losses)
        b["obs"]["target_unique_index"] = 45
        self.assertFalse(self.audit(a, b).losses)


if __name__ == "__main__":
    unittest.main()
