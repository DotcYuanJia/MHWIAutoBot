import io
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from calibration.gs_cancel_review import (
    DIRECT, GAP, INTERRUPTED, OLD, REPLACED, TIMEOUT, VIA,
    audit, candidate_table, contact_command, report, training,
)


def row(t, actor, cmd=None, *, frame=10, hp=100, guard=False, contacts=(), clip=217):
    obs = dict(quest_id=450, playing=True, health=hp, target_found=True, target_unique_index=101,
               target_id=23, target_legendary=2, weapon_type=0, hunter_action_name="app.Wp00Action."+actor,
               hunter_motion_bank_id=20, hunter_motion_id=clip, hunter_action_frame=frame, guard_active=guard,
               just_guard_action=actor == "cGuardReaction_Tech", body_contacts=contacts)
    return dict(line=round(1000*t)+1, elapsed=t, observed_at=100+t, phase="hunt", foreground=True,
                boot="b", session="s", obs=obs, dispatch="sent" if cmd else None, intent={"action": cmd})


def event(t, n=1):
    return dict(at=100+t, id=73+n, sequence=n, request=6)


class CancelTests(unittest.TestCase):
    def test_no_sent_no_attempt_and_no_inherited_action(self):
        a = row(0, "cCharge", "tackle")
        a["dispatch"] = "rejected"
        self.assertFalse(audit([a, row(.1, "cTackle")]).attempts)
        for name, cmd in (("cTackle", "tackle"), ("cDodgeLeft", "dodge"), ("cGuard", "guard")):
            z = audit([row(0, name, cmd), row(.07, name, guard=True)])
            self.assertEqual(z.attempts[0].status, OLD)
            self.assertIsNone(z.attempts[0].delay)

    def test_new_actor_vs_same_row_superseding_command(self):
        s = row(0, "cStrongCharge", "tackle", frame=32)
        m = row(.08, "cStrongCharge", frame=38)
        e = row(.16, "cTackle", "dodge", frame=2)
        z = audit([s, m, e])
        a = z.attempts[0]
        self.assertEqual((a.status, a.delay, a.previous.frame, a.seen.frame), (DIRECT, 160, 38, 2))
        self.assertEqual(z.attempts[1].status, GAP)
        z = audit([s, row(.08, "cStrongCharge", "strafe"), e])
        self.assertEqual(z.attempts[0].status, REPLACED)
        self.assertEqual(z.tackles[0][2].command, "strafe")

    def test_guard_requires_active_and_known_actor(self):
        a = row(0, "cVerticalSlash", "guard")
        b = row(.07, "cAttackToWalk", guard=True)
        c = row(.13, "cWpSpOn", guard=True)
        case = audit([a, b, c]).attempts[0]
        self.assertEqual((case.status, case.middle, case.delay), (VIA, ("cAttackToWalk",), 130))
        self.assertEqual(audit([a, row(.04, "cGuard")]).attempts[0].status, GAP)

    def test_side_roll_attack_separate_from_explicit_tackle(self):
        z = audit([row(0, "cDodgeLeft", "attack", clip=61), row(.13, "cTackle", clip=319)])
        self.assertEqual(z.attempts[0].source.route, "roll_attack")
        self.assertEqual(z.tackles[0][1].clip, 319)
        self.assertFalse(audit([row(0, "cDodgeToDash", "attack")]).attempts)

    def test_native_roll_frame_fifteen_is_first_pre_input(self):
        frames = [row(0, "cDodgeLeft", "attack", clip=61, frame=14.99),
                  row(.07, "cDodgeLeft", "attack", clip=61, frame=15),
                  row(.30, "cTackle", clip=319)]
        z = audit(frames)
        motion = {"id": 61, "embedded_control": [{"track": "app.motion_track.Wp00Cancel",
                  "fields": [{"field": "_Pre_TACKLE", "start": 15, "end": 29},
                             {"field": "_TACKLE", "start": 30, "end": 68}]}], "override_control": []}
        native = {"banks": [{"id": 20, "motions": [motion]}]}
        with patch.object(Path, "read_bytes", return_value=json.dumps(native).encode()):
            s = candidate_table([("A", a) for a in z.attempts])
        self.assertIn("15 / 30 / 68 | 0/1 | 1/1", s[-1])

    def test_clock_drift_target_focus_and_session_are_barriers(self):
        for key, value in (("observed_at", 100), ("observed_at", 100.40), ("observed_at", 100.46),
                           ("elapsed", -.01), ("foreground", False), ("session", "x"), ("boot", "x"),
                           ("target_unique_index", 55), ("target_id", 18), ("weapon_type", 1)):
            with self.subTest(key=key, value=value):
                b = row(.1, "cTackle")
                (b if key in b else b["obs"])[key] = value
                z = audit([row(0, "cCharge", "tackle"), b, row(.2, "cTackle")])
                self.assertEqual(z.attempts[0].status, GAP)

    def test_damage_and_timeout_before_late_read(self):
        a = row(0, "cSpiritVerticalSlash2", "dodge")
        self.assertEqual(audit([a, row(.10, "cDamageSmash"), row(.21, "cDodge")]).attempts[0].status,
                         INTERRUPTED)
        self.assertEqual(audit([a, row(.35, "cSpiritVerticalSlash2"), row(.66, "cDodge")]).attempts[0].status,
                         TIMEOUT)

    def test_contact_multiplicity_fresh_guard_and_no_future_credit(self):
        a, b = row(0, "cAttackToWalk", "guard"), row(.04, "cGuard", guard=True)
        e = [event(.08), event(.08, 2)]
        c = row(.11, "cGuardReaction_Tech", guard=True, contacts=e)
        d = row(.22, "cGuardReaction_Tech", guard=True, contacts=e+[event(.17)])
        z = audit([a, b, c, d])
        self.assertEqual(len(z.contacts), 2)
        self.assertEqual((z.contacts[0].labels, z.contacts[0].response), (["身体", "身体"], "新精防反应"))
        self.assertEqual(z.contacts[1].response, "未定")
        b["obs"]["body_contacts"] = [event(.03)]
        self.assertIn("未先见响应", contact_command(audit([a, b, c]).contacts[0]))

    def test_contact_distinguishes_shoulder_continuity_and_hp_loss(self):
        a = row(0, "cTackle", "dodge", frame=5, clip=319)
        b = row(.08, "cTackle", frame=9, clip=319, hp=93, contacts=[event(.03)])
        c = audit([a, b]).contacts[0]
        self.assertEqual((c.response, c.loss), ("肩撞持续", 7))
        self.assertIn("未先见响应", contact_command(c))
        b["obs"]["hunter_motion_id"] = 217
        self.assertEqual(audit([a, b]).contacts[0].response, "仅见掉血")
        c = audit([row(0, "cDodge"), row(.1, "cDamageSmash", contacts=[event(.05)])]).contacts[0]
        self.assertEqual(c.response, "受击动作")

    def test_training_markers_must_match_raw_ticks(self):
        frames = [dict(t=2+i*.017, tick=i+1, base_action=name, motion_id=clip, motion_frame=12,
                       motion_bank_id=20, in_training=True, player_ready=True, weapon_type=0)
                  for i, (name, clip) in enumerate([("cCharge", 212), ("cTackle", 217)])]
        events = [dict(trial="check", event="input", action="tackle", duration=.10, before=frames[0]),
                  dict(trial="check", event="end", before=frames[1])]
        raw = b"".join(json.dumps(f).encode()+b"\n" for f in frames)
        with patch.object(Path, "glob", return_value=[Path("trial/inputs.json")]), \
                patch.object(Path, "read_bytes", side_effect=lambda: json.dumps(events).encode()), \
                patch("gzip.open", side_effect=lambda *a: io.BytesIO(raw)):
            trials = list(training(Path("runs")))
            self.assertEqual(trials[0][3].delay, 17)
            self.assertIn("L1 cCharge", report([], trials))
            frames[0]["t"] += 1
            with self.assertRaises(ValueError):
                list(training(Path("runs")))

    def test_training_right_click_preserves_actual_move_and_missing_followup(self):
        for source, cmd, next_name, marker in [
                ("cStrongVerticalSlash", "secondary", "cStrongSideSlash", "end"),
                ("cSideSlash", "secondary", "cTackle", "end"),
                ("cIdle", "dodge", "cIdleTurn", "source_frame_not_observed")]:
            frames = [dict(t=1+i*.017, tick=i+1, base_action=name, motion_id=i, motion_frame=56,
                           motion_bank_id=20, in_training=True, player_ready=True, weapon_type=0)
                      for i, name in enumerate((source, next_name))]
            events = [dict(trial="probe", event="input", action=cmd, duration=.12, before=frames[0]),
                      dict(trial="probe", event=marker, before=frames[1])]
            raw = b"".join(json.dumps(f).encode()+b"\n" for f in frames)
            with patch.object(Path, "read_bytes", return_value=json.dumps(events).encode()), \
                    patch("gzip.open", side_effect=lambda *a: io.BytesIO(raw)):
                cases = list(training(Path("runs"), ["trial"]))
            self.assertEqual(len(cases), 1)
            a = cases[0][-1]
            if cmd == "secondary":
                self.assertEqual(a.seen.actor, next_name)
            else:
                self.assertTrue(a.missing_source)
                self.assertEqual(a.status, GAP)


if __name__ == "__main__":
    unittest.main()
