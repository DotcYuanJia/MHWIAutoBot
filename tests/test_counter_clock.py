from pathlib import Path
import json
import tempfile
import unittest

from calibration.counter_clock import first_contact, summarize


class CounterClock(unittest.TestCase):
    def sample(self, t, bank, clip, frame):
        return dict(session="hunt", boot="b", observed_at=t, elapsed=t, foreground=True,
                    obs=dict(playing=True, target_found=True, target_id=23, target_legendary=2,
                             target_unique_index=10, target_object_address="actor", quest_id=450,
                             action_name="app.Em0156_00Action.cTurningBite", weapon_type=0,
                             hunter_action_name="app.Wp00Action.cVerticalSlash", mounted=False,
                             motion_bank_id=bank, motion_id=clip, action_frame=frame,
                             motion_leaf=dict(bank=2, tree_end=54.47), motion_speed=1,
                             rey_tempo=dict(rate=70.1), enemy_state=dict(angry=True)))

    def episode(self):
        rows = [self.sample(1.,50,202,2.6),self.sample(1.3,50,202,24),
                self.sample(1.6,50,202,45),self.sample(1.78,2,129,4),
                self.sample(2.02,2,129,21),self.sample(2.1,2,129,26)]
        rows[0].update(intent={"action":"offset"},dispatch="sent")
        for row in rows[-2:]:
            row["obs"]["body_contacts"]=[dict(at=1.987,resource=1,request=12)]
        return rows

    def save(self, rows):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        path = Path(temp.name)/"test.jsonl"
        path.write_text("".join(json.dumps(r)+"\n" for r in rows), encoding="utf-8")
        return path

    def test_enemy_clock_and_contact_deduplication(self):
        p=self.save(self.episode())
        cells, actual = summarize([p])
        self.assertEqual(len(actual),1)
        before,after,_ = cells["bite",True,"first"][0]
        self.assertAlmostEqual(before,170,delta=3)
        self.assertAlmostEqual(after,52,delta=3)

    def test_owner_gap_and_other_contacts(self):
        for key, value in (("target_unique_index",22),("target_object_address","another"),
                            ("body_contacts",[dict(at=1.999,resource=1,request=7)]),
                            ("body_contacts",[dict(at=1.999,resource=2,request=12)])):
            rows = self.episode()
            for r in rows[-2:]:
                r["obs"][key] = value
            self.assertEqual(list(first_contact(self.save(rows))),[])
        rows=self.episode()
        del rows[2:4]
        self.assertEqual(list(first_contact(self.save(rows))),[])
