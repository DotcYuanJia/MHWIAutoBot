import json
from pathlib import Path
import tempfile
import unittest

from analyze_hunt import king_hunt_metrics, king_hunt_lines, report


def frame(t, hp=100, hits=2, damage=90, fg=True, uid=4, **fields):
    sample={"playing":True,"quest_id":450,"target_found":True,"target_unique_index":uid,
            "target_hp":1000,"in_combat":True,"distance":15,"health":hp,"max_health":150,
            "hit_count":hits,"hit_damage":damage,"hit_tracking":True,
            "hunter_action_name":"app.PlayerCommonAction.cIdle","action_name":"app.Em0156_00Action.cRailgun"}
    sample.update(fields)
    return {"elapsed":t,"foreground":fg,"session":"a","boot":"boot","phase":"hunt",
            "quest":{"asset_id":"600100","mission_id":450},"obs":sample}


class KingReportTest(unittest.TestCase):
    def test_baseline_and_hp_threshold_are_independent_of_monster_health(self):
        rows=[frame(0,125,13,1800),frame(.35,115,14,1940,target_hp=550,
                 hunter_action_name="app.PlayerCommonAction.cDamageEarStartS"),
              frame(1,106,14,1940,target_hp=200)]
        s=king_hunt_metrics(rows)["full"]
        self.assertEqual((s["hits"],s["damage"],s["drops"],s["hp_lost"]),(1,140,1,10))
        self.assertEqual(s["baseline"],{"at":0,"count":13,"damage":1800})
        self.assertAlmostEqual(s["coverage"],1)
        self.assertAlmostEqual(s["stun_time"],.65)
        self.assertAlmostEqual(s["ear_time"],.65)
        self.assertEqual(s["largest"]["at"],.35)

    def test_gaps_focus_tracking_uid_and_resets(self):
        rows=[frame(0),frame(.6501,70,3,160),frame(.8,50,4,200,fg=False),
              frame(1,30,5,250),frame(1.1,20,6,300,uid=7),frame(1.2,15,6,300,uid=7,hit_tracking=False),
              frame(1.3,14,7,350,uid=7),frame(1.4,13,0,0,uid=7),frame(1.5,12,1,25,uid=7)]
        s=king_hunt_metrics(rows)["full"]
        self.assertEqual((s["hits"],s["damage"],s["drops"],s["counter_resets"]),(1,25,0,1))
        self.assertAlmostEqual(s["coverage"],.4)
        self.assertAlmostEqual(s["callback_time"],.1)

    def test_opening_uses_foreground_contact_and_does_not_cross_end_cut(self):
        rows=[frame(5,in_combat=False,distance=200),frame(8,fg=False), frame(10,110,1,40),
              frame(10.3,90,2,240),frame(99.8,100,5,400),frame(100.2,50,6,650),
              frame(100.5,50,7,700,target_hp=0),frame(105,10,10,1200)]
        metrics=king_hunt_metrics(rows)
        f=metrics["first90"]
        self.assertEqual((f["start"],f["end"],f["hits"],f["damage"],f["hp_lost"]),(10,100,1,200,20))
        s=metrics["full"]
        self.assertEqual((s["start"],s["end"],s["damage"],s["hp_lost"]),(5,100.5,500,70))

    def test_unknowns_and_mission_filter(self):
        rows=[frame(0),frame(.2)]
        for r in rows:
            r["obs"].pop("health");r["obs"].pop("hunter_action_name")
            r["obs"].pop("hit_tracking");r["obs"].pop("hit_count")
        metrics=king_hunt_metrics(rows)
        text="\n".join(king_hunt_lines("run",metrics))
        for term in ("无可比回调","无动作读数","体力不可比"):
            self.assertIn(term,text)
        for r in rows:
            r["quest"]={"mission_id":580};r["obs"]["quest_id"]=580
        self.assertIsNone(king_hunt_metrics(rows))
        for r in rows:
            r["quest"]={"asset_id":"620011","mission_id":450};r["obs"]["quest_id"]=450
        self.assertIsNone(king_hunt_metrics(rows))

    def test_legacy_signature_and_drop_context(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"run.jsonl"
            rows=[frame(1),frame(1.3,60,max_health=100,action_name="app.Em0156_00Action.cBladeSlam")]
            for r in rows: del r["quest"]  # legacy ordinary mission ID still identifies this trial
            p.write_text("\n".join(map(json.dumps,rows)),encoding="utf-8")
            text=report([p],90)
            self.assertIn("cRailgun → cBladeSlam",text)
            self.assertIn("体力上限也下降",text)
            self.assertIn("基线",text)
            self.assertIn("0.65 秒",text)


if __name__=="__main__":
    unittest.main()
