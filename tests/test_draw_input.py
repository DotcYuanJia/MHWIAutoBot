"""Exercise the real executor with a recorded keyboard instead of SendInput."""
import unittest
from unittest.mock import patch

from orange_input import Executor


class DrawInput(unittest.TestCase):
    def test_monster_input_rejects_stale_ride(self):
        o=dict(quest_id=450,target_profile="rey_dau",playing=True,target_found=True,
               mounted=False,hunter_motion_bank_id=16,hunter_action_name="app.PlayerCommonAction.cBattleRideMove")
        self.assertTrue(self.ctrl.apply("ride_weapon",obs=o,phase="hunt"))
        self.assertEqual(self.events,[("r",True)])
        o["mounted"]=True
        self.assertFalse(self.ctrl.apply("ride_weapon",obs=o,phase="hunt"))
        self.assertFalse(self.ctrl.held)

    def test_pierce_and_strong_sweep_have_separate_inputs(self):
        self.ctrl.apply({"action":"focus_strike","focus_active":True})
        self.assertEqual(self.events,[("shift",True)])
        self.ctrl.release()
        self.events.clear()
        self.ctrl.apply({"action":"secondary","strong_side":True})
        self.assertEqual(self.events,[("rmb",True)])
        self.ctrl.release()

    def test_explicit_sheathed_dive_keeps_sprint_until_space(self):
        self.ctrl.apply({"action":"strafe","direction":"back","sprint":True})
        self.ctrl.apply({"action":"dodge","direction":"back","dive":True})
        self.assertEqual(self.events,[("s",True),("shift",True),("space",True)])
        self.ctrl.release()
        self.assertFalse(self.ctrl.held)

    def setUp(self):
        self.ctrl = Executor.__new__(Executor)
        self.ctrl.held, self.ctrl._action = {}, None
        self.events = []
        self.ctrl._key = lambda key, down: self.events.append((key, down))
        self.ctrl.foreground = lambda: True

    def test_sneak_releases_movement_before_interaction(self):
        self.ctrl.apply({"action": "approach", "sprint": True, "duration": 1})
        self.ctrl.apply({"action": "sneak_attack"})
        self.assertEqual(self.events[-1], ("f", True))
        self.assertEqual(set(self.ctrl.held), {"f"})
        self.ctrl.release()

    def test_tackle_button_depends_on_confirmed_route(self):
        for source, key in (("roll_tackle", "lmb"), ("side_tackle", "rmb")):
            self.assertTrue(self.ctrl.apply({"action": "dodge", "direction": "left"}))
            self.assertTrue(self.ctrl.apply({"action": "tackle", "tackle_source": source}))
            self.assertEqual(set(self.ctrl.held), {key})
            self.ctrl.release()
        self.assertFalse(self.ctrl.apply({"action": "tackle", "tackle_source": "unknown"}))
        self.assertFalse(self.ctrl.held)

    def test_sprint_into_slash(self):
        self.ctrl.apply({"action": "approach", "sprint": True, "duration": 1})
        self.ctrl.apply({"action": "attack", "draw_direction": "forward"})
        self.assertEqual(self.events, [("w", True), ("shift", True), ("shift", False), ("lmb", True)])
        self.ctrl.release()
        self.assertFalse(self.ctrl.held)

    def test_direction_before_charge_and_release_before_lmb(self):
        with patch("orange_input.time.monotonic", return_value=5):
            self.ctrl.apply({"action": "charge", "draw_direction": "forward_left", "duration": 2})
        self.assertEqual(self.events, [("w", True), ("a", True), ("lmb", True)])
        with patch("orange_input.time.monotonic", return_value=5.2):
            self.ctrl.poll()
        self.assertEqual(list(self.ctrl.held), ["lmb"])
        self.ctrl.foreground = lambda: False
        self.ctrl.poll()
        self.assertFalse(self.ctrl.held)

    def test_side_item_preserves_sprint_and_allows_dodge(self):
        self.ctrl.apply({"action": "strafe", "direction": "left", "sprint": True, "duration": .6})
        self.ctrl.apply({"action": "strafe", "direction": "left", "sprint": True,
                         "duration": .6, "side_item": "max_potion"})
        self.assertEqual(self.events, [("a", True), ("shift", True)])
        self.ctrl.apply({"action": "dodge", "direction": "right"})
        self.assertEqual(set(self.ctrl.held), {"d", "space"})
        self.ctrl.release()

    def test_exit_focus_keeps_direction_without_triggering_focus_strike(self):
        with patch("orange_input.time.monotonic", return_value=2):
            self.ctrl.apply({"action": "strafe", "direction": "back", "duration": .4,
                             "sprint": False, "exit_focus": True})
        self.assertEqual(self.events, [("s", True), ("alt", True)])
        with patch("orange_input.time.monotonic", return_value=2.12):
            self.ctrl.poll()
        self.assertEqual(list(self.ctrl.held), ["s"])
