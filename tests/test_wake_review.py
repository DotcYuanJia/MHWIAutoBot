from unittest import TestCase
from calibration.wake_review import run


def row(i, **extra):
    o = dict(playing=True, quest_id=450, target_found=True, target_id=23, target_legendary=2,
             target_unique_index=45, target_object_address="p", health=150)
    o.update(extra)
    return dict(line=i, observed_at=i/10, foreground=True, session="a", boot="b", obs=o)


def draw(i=12):
    w = dict(uid=45, at=1., stage="draw", confirmed=2, stable=1.1, baseline=3,
             pivot={"angle": 62}, draw_distance=8.0)
    return dict(row(i, wakeup=w), dispatch="sent", intent={"action": "attack"})


def contact(**opts):
    e = dict(uid=45, at=1.35, index=4, action="app.Wp00Action.cSpiritVerticalSlash2",
             direct_hunter=True, head_part=True, damage=1000)
    e.update(opts)
    return row(14, sleep_first_hit=e)


class WakeReviewTest(TestCase):
    def test_requires_the_first_direct_head_hit(self):
        event = run([draw(), contact()])["naps"][0]
        self.assertTrue(event["direct_last"])
        for field, value in (("direct_hunter", False), ("index", 5), ("at", 1.),
                             ("uid", 90), ("action", "cSpiritVerticalSlash"), ("head_part", False)):
            test = run([draw(), contact(**{field: value})])["naps"][0]
            self.assertFalse(test.get("direct_last"), field)

    def test_does_not_rejoin_across_pause_or_target_change(self):
        for interrupted in (dict(row(13), foreground=False), row(13, target_unique_index=41),
                            dict(row(13), boot="new"), row(13, target_object_address="other")):
            test = run([draw(), interrupted, contact()])["naps"][0]
            self.assertNotIn("hit", test)

    def test_duplicate_receipts_and_repeated_observations(self):
        receipt = dict(at=1.2, name="might_seed", verified=False, mounted=True, distance_m=20)
        rows = [dict(row(n, mounted=True), last_item=receipt) for n in (13, 14, 15)]
        data = run(rows)
        self.assertEqual(len(data["items"]), 1)
        self.assertFalse(data["items"][0]["verified"])

    def test_rear_contact_requires_sent_input_and_direct_damage(self):
        entry = row(10, rear_attack={"choice": "strike"})
        entry["intent"] = dict(action="attack", rear_strike=True)
        self.assertFalse(run([entry])["cuts"])
        entry["dispatch"] = "sent"
        hits = [dict(uid=45, direct_hunter=ok, action="cVerticalSlash", at=1.14) for ok in (False, True)]
        self.assertNotIn("contact", run([entry, row(12, hit_parts=hits[:1])])["cuts"][0])
        event = run([entry, row(12, hit_parts=hits)])["cuts"][0]
        self.assertTrue(event["contact"]["direct_hunter"])
