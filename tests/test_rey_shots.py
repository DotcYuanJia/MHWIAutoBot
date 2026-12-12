import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from calibration.rey_shots import Sample, STATUS, audit, load


def row(tick, *, motion=365, enemy="cToRailgunShortRangeTakeOff", bank=2, frame=None,
        hp=100, actor="cIdle", order=None, dispatch="sent", valid=True, dead=False):
    return {
        "elapsed": tick / 60, "foreground": True, "quest": {"asset_id": "600100"},
        "obs": {
            "quest_id": 450 if valid else -1, "playing": valid, "target_found": valid,
            "action_name": "app.Em0156_00Action." + enemy if valid else None,
            "motion_bank_id": bank, "motion_id": motion, "action_frame": tick if frame is None else frame,
            "health": hp, "max_health": 100, "hunter_action_name": "app.Wp00Action." + actor,
            "hunter_action_frame": tick, "distance": 10, "failed": dead,
        },
        "intent": {"action": order} if order else {}, "dispatch": dispatch if order else None,
    }


def analyze(rows):
    return audit([Sample.from_row(r) for r in rows])


class ReyShotTests(unittest.TestCase):
    def test_each_small_cannon_pulse_and_follow_through(self):
        records = []
        for t in range(0, 230, 3):
            records.append(row(t, motion=343, bank=50, enemy="cRailgunPetitDouble",
                               hp=100 if t<183 else 60, order="dodge" if t==96 else None,
                               actor="cDodgeRight" if 102<=t<=120 else "cIdle"))
        shots, partial = analyze(records)
        self.assertEqual([s.release for s in shots], [100,177])
        self.assertAlmostEqual(shots[0].time, 100/60)
        self.assertEqual([s.status for s in shots], [STATUS[1], STATUS[0]])
        self.assertEqual(shots[0].ack.actor, "cDodgeRight")
        self.assertEqual(shots[1].loss, 40)
        self.assertFalse(partial)

    def test_lost_target_final_faint_is_attached_once_even_below_threshold(self):
        records = [row(i, hp=7) for i in (0,4,8,10,13)]
        records.extend(row(i,hp=0,actor="cDieBack",valid=False,dead=True) for i in (18,23))
        shots, _ = analyze(records)
        self.assertEqual(len(shots), 1)
        self.assertEqual(shots[0].loss, 7)
        self.assertTrue(shots[0].final_hp)
        self.assertAlmostEqual(shots[0].loss_at, .3)

    def test_no_death_from_scene_load_or_another_quest(self):
        for edit in ("loading", "mission"):
            terminal = row(18,hp=0,actor="cDieBack",valid=False,dead=True)
            if edit=="loading":
                terminal["obs"]["loading"] = True
            else:
                terminal["quest"]["asset_id"] = "620011"
            shots, _ = analyze([row(0),row(11),terminal])
            self.assertEqual(shots[0].status, STATUS[3])

    def test_unknown_dispatch_is_not_an_ack_and_recovery_is_not_a_new_roll(self):
        for dispatch, after in [("unknown","cDodgeRight"), ("sent","cDodgeToRun")]:
            records = [row(t,order="dodge" if t==6 else None,dispatch=dispatch,
                           actor=after if 12<=t<=27 else "cIdle") for t in range(0,64,3)]
            shots, _ = analyze(records)
            self.assertEqual(shots[0].status, STATUS[2])

    def test_same_projectile_observed_in_tree_and_leaf_only_counts_once(self):
        records = [row(0,motion=163,bank=50,enemy="cToRailgunAttack",frame=106),
                   row(4,motion=163,bank=50,enemy="cToRailgunAttack",frame=110),
                   row(6,motion=37,bank=2,enemy="cToRailgunAttack",frame=112),
                   row(9,motion=37,bank=2,enemy="cToRailgunAttack",frame=115)]
        shots, _ = analyze(records)
        self.assertEqual(len(shots), 1)
        self.assertEqual(shots[0].sample.bank, 2)
        self.assertTrue(shots[0].estimated)

    def test_foreground_loss_breaks_health_attribution(self):
        records = [row(0),row(11),row(13,hp=0),row(16,hp=0)]
        records[2]["foreground"] = False
        shots, _ = analyze(records)
        self.assertEqual(shots[0].loss, 0)
        self.assertEqual(shots[0].status, STATUS[3])

    def test_recovery_leaf_does_not_create_a_shot(self):
        shots, partial = analyze([row(0,motion=367), row(8,motion=368)])
        self.assertEqual(shots, [])
        self.assertEqual(partial, [(0,"近身起飞放电",0,1)])

    def test_one_sparse_hp_change_is_not_counted_against_both_rounds(self):
        records = [row(t,motion=343,bank=50,enemy="cRailgunPetitDouble",hp=100 if t<=99 else 45)
                   for t in (90,99,180,186,193)]
        shots, _ = analyze(records)
        self.assertEqual([s.loss for s in shots], [0,55])
        self.assertTrue(shots[1].uncertain_loss)

    def test_small_nonfatal_drop_is_still_reported(self):
        shots, _ = analyze([row(t,hp=100 if t<18 else 97) for t in range(0,64,3)])
        self.assertEqual(shots[0].status, STATUS[0])
        self.assertEqual(shots[0].loss, 3)

    def test_live_partial_line_and_markdown_cli(self):
        with tempfile.TemporaryDirectory() as temp:
            log = Path(temp,"hunt.jsonl")
            log.write_text("".join(json.dumps(row(t))+"\n" for t in range(0,64,3)) + '{"elapsed":', encoding="utf-8-sig")
            self.assertEqual(len(load(log)), 22)
            root = Path(__file__).resolve().parents[1]
            result = subprocess.run([sys.executable,"-X","utf8",str(root/"calibration/rey_shots.py"),str(log)],
                                    cwd=root, capture_output=True, encoding="utf-8", check=True)
            self.assertIn("2/365@11",result.stdout)
            self.assertIn("cIdle",result.stdout)
            self.assertIn("未确认新应对且未掉血",result.stdout)


if __name__ == "__main__":
    unittest.main()
