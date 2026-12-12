import unittest

from calibration.close_openings import Frame, audit, band, continuous, distance, measure, segments, turn_stalls


def row(i, command="", hunter="cDash", contacts=(), **kwargs):
    o = dict(playing=True, quest_id=450, target_found=True, target_unique_index=5,
             target_object_address="boss", target_profile="rey_dau", target_id=23, target_legendary=2,
             weapon_type=0, hunter_action_name=hunter, hunter_action_frame=6*i, hunter_motion_bank_id=20,
             hunter_motion_id=129 if hunter == "cGuardReaction_Tech" else 10,
             health=150, hit_count=3, hit_damage=300, hit_tracking=True,
             distance=10, action_name="cBladeSwingFly", motion_bank_id=2, motion_id=99,
             action_frame=125+6*i, aim_age=.08, aim_candidate_uid=5, aim_decision=dict(ready=True),
             aim_candidates=[dict(height=1, distance=4, bearing_deg=5, age=.08)],
             in_combat=True, move_action_enabled=True, health_ratio=.85, stamina_ratio=.8,
             drawn=hunter != "cDash", body_attack_diag=dict(feedback=True),
             body_contacts=[dict(at=t) for t in contacts])
    o.update(kwargs)
    return dict(foreground=True, session="audit1", boot="a", quest=dict(asset_id=600100),
                phase="hunt", sequence=i, elapsed=i/10, observed_at=100+i/10, line=i+1,
                obs=o, intent=dict(action=command), dispatch="sent" if command else None)


class CloseOpenings(unittest.TestCase):
    def test_foreground_and_instance_breaks(self):
        first = Frame.get(row(0))
        for k, value in [("foreground", False), ("phase", "camp"), ("quest", {}),
                         ("quest", {"asset_id": 600101})]:
            self.assertIsNone(Frame.get(dict(row(1), **{k: value})))
        for changed in [dict(target_profile="other"), dict(target_id=22), dict(target_legendary=1),
                        dict(weapon_type=1), dict(target_object_address=""), dict(hit_tracking=False)]:
            self.assertIsNone(Frame.get(row(1, **changed)))
        for changed in [dict(target_unique_index=9), dict(target_object_address="other"),
                        dict(hit_count=2), dict(hit_damage=301), dict(hit_count=4)]:
            self.assertFalse(continuous(first, Frame.get(row(1, **changed))))
        rows = [row(0), dict(row(1), foreground=False), row(2)]
        self.assertEqual([len(b) for b in segments(rows)], [1, 1])

    def test_clock_sequence_and_line_gaps(self):
        f = Frame.get(row(0))
        self.assertTrue(continuous(f, Frame.get(row(1))))
        for k, value in [("boot", "b"), ("session", "other"), ("elapsed", .01),
                         ("observed_at", 100), ("observed_at", 100.3), ("line", 3), ("sequence", 0)]:
            self.assertFalse(continuous(f, Frame.get(dict(row(1), **{k: value}))))

    def test_nearest_part_requires_fresh_same_uid_and_height(self):
        self.assertAlmostEqual(distance(row(0)["obs"]), 15**.5)
        for opts in (dict(aim_candidate_uid=7), dict(aim_age=.181), dict(aim_age=-1),
                     dict(aim_candidates=[]), dict(aim_candidates=[dict(distance=5, age=.01,
                                                                     bearing_deg=1, height=4)])):
            self.assertIsNone(distance(row(0, **opts)["obs"]))

    def test_motion_name_bank_frame_and_handedness_are_required(self):
        self.assertEqual(band(("cToSlashRightDoubleSecond", 2, 86), 207), "双扫二段")
        for key, frame in [(("cBladeSwing", 50, 96), 140), (("cHook", 2, 96), 140),
                           (("cToSlashRightDoubleSecond", 2, 87), 215), (("cBladeSwing", 2, 96), 124)]:
            self.assertIsNone(band(key, frame))

    def test_contact_is_not_inferred_from_hp_and_outgoing_callbacks(self):
        rows = [row(i, contacts=[99.95, 100.08] if i in (1, 2) else (),
                    health=135 if i >= 4 else 150, hit_count=4 if i >= 6 else 3,
                    hit_damage=438 if i >= 6 else 300, last_hit_time=100.55,
                    last_hit_action="cVerticalSlash") for i in range(24)]
        windows, inputs, _, _ = audit(rows)
        self.assertEqual(len(windows), 1)
        e = windows[0]
        self.assertEqual((e["contact"], e["total"], e["drop"]), (1, 138, 15))
        self.assertAlmostEqual(e["hit"], .55)
        self.assertFalse(inputs)
        rows[3]["obs"].pop("body_attack_diag")
        self.assertFalse(audit(rows)[0][0]["feedback"])

    def test_multiple_callbacks_and_incomplete_windows_are_not_assigned(self):
        rows = [row(i, hit_count=3 if i == 0 else 5, hit_damage=300 if i == 0 else 400,
                    last_hit_time=100.08) for i in range(21)]
        e = measure(next(segments(rows)), 0, 2)
        self.assertEqual(e["total"], 100)
        self.assertIsNone(e["hit"])
        rows[10]["foreground"] = False
        self.assertFalse(audit(rows)[0])
        self.assertTrue(audit(rows)[3]["window"])

    def test_tech_retry_is_one_episode_and_next_clip_is_observed(self):
        rows = [row(i, "attack" if i in (1, 7) else "",
                    "cGuardReaction_Tech" if i < 8 else "cCharge",
                    action_name="cRoar" if i < 11 else "cTurningBite",
                    motion_bank_id=4 if i < 11 else 50, motion_id=1 if i < 11 else 202)
                for i in range(29)]
        _, events, _, _ = audit(rows)
        self.assertEqual(len(events), 1)
        e = events[0]
        self.assertEqual([x.line for x in e["retries"]], [8])
        self.assertEqual(e["nxt"].hunter, "cCharge")
        self.assertEqual(e["after"], ("cTurningBite", 50, 202))
        self.assertAlmostEqual(e["branch"], 1.)

    def test_no_branch_credit_for_first_sample_past_deadline(self):
        rows = [row(i, motion_id=96 if i >= 4 else 99) for i in range(6)]
        e = measure(next(segments(rows)), 0, .35)
        self.assertIsNone(e["after"])

    def test_stall_ends_on_actual_movement_input_or_reach(self):
        rows = [row(i, "approach" if i == 4 else "turn", aim_decision=dict(ready=i == 8))
                for i in range(13)]
        turns = list(turn_stalls(next(segments(rows))))
        self.assertEqual([[x.line for x in g] for g in turns], [[1, 2, 3, 4], [10, 11, 12, 13]])

    def test_positioning_must_end_on_warning_and_exclude_queued_attack(self):
        rows = [row(i, "turn", action_frame=107+6*i, body_attack_shapes=int(i == 8))
                for i in range(28)]
        e = audit(rows)[0][0]
        self.assertEqual((e["at"].line, e["wait"].line), (4, 8))
        rows[2]["intent"]["action"] = "attack"
        self.assertIsNone(audit(rows)[0][0]["wait"])

    def test_walking_out_of_a_strong_slash_preserves_its_predecessor(self):
        rows = [row(0, hunter="cStrongVerticalSlash")]
        rows.extend(row(i, "attack" if i == 2 else "", "cAttackToWalk" if i <= 2 else "cSpiritCharge",
                        hunter_motion_id=341 if i <= 2 else 335) for i in range(1, 29))
        e = audit(rows)[1][0]
        self.assertEqual((e["prev_action"], e["nxt"].hunter), ("cStrongVerticalSlash", "cSpiritCharge"))


if __name__ == "__main__":
    unittest.main()
