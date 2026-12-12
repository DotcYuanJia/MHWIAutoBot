import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from calibration.rey_wings import CASES, FAMILIES, analyze, markdown, read_tracks, samples


def row(t, frame, hp=150, *, motion=96, shape=None, contact=0.3, uid=44, fg=True):
    obj = dict(quest_id=450, target_id=23, target_unique_index=uid, target_legendary=2,
               target_found=True, action_name="app.Em0156_00Action.cBladeSwingFly",
               motion_bank_id=2, motion_id=motion, action_frame=frame, health=hp,
               mounted=False, aim_height=2, aim_distance=5, health_ratio=1, distance=7)
    if shape is not None:
        obj.update(body_attack_shapes=1, body_attack_set=shape, body_attack_distance=contact)
    return dict(phase="hunt", foreground=fg, elapsed=t, obs=obj)


class WingReviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not (Path(__file__).resolve().parents[1] / "calibration/native/rey_motion.json").is_file():
            raise unittest.SkipTest("Requires a locally generated rey_motion.json")
        cls.native = read_tracks()

    def test_native_body_and_lifespan_children(self):
        body, children = self.native[(2,96)]
        self.assertIn(5,body)
        self.assertIn((16,1,1.3),children)
        self.assertIn((40,1,1.3),children)

    def test_travel_collision_is_disclosed_separately(self):
        before,after=row(822.89,55),row(823.64,7,95)
        before["phase"]="travel"
        before["obs"]["mounted"]=True
        r=analyze([before,after],self.native)
        self.assertEqual(len(r.sparse),1)
        self.assertFalse(r.events)
        after["foreground"]=False
        self.assertFalse(analyze([before,after],self.native).sparse)

    def test_initial_hit_vs_no_damage_or_wrong_shape(self):
        result=analyze([row(0,1,shape=5),row(.10,7,110,shape=5)],self.native)
        self.assertEqual(result.counts[(FAMILIES[0],CASES[0])],1)
        self.assertFalse(analyze([row(0,2,shape=5),row(.1,8,shape=5)],self.native).events)
        self.assertEqual(analyze([row(0,1),row(.1,7,100,shape=9)],self.native).events[0][2],CASES[3])
        self.assertEqual(analyze([row(0,1),row(.1,7,100,shape=5,contact=10)],self.native).events[0][2],CASES[3])

    def test_delayed_candidate_kept_across_leaf_but_not_gap_or_focus_loss(self):
        rows=[row(0,12),row(.10,18),row(.40,32),row(.70,59),row(.95,5,motion=97),row(1.16,18,110,motion=97)]
        self.assertEqual(analyze(rows,self.native).events[-1][2],CASES[1])
        both=list(rows)
        both[-1]=row(1.16,1,110,shape=5)
        result=analyze(both,self.native)
        self.assertEqual(result.events[-1][2],CASES[2])
        self.assertEqual(sum(result.counts.values()),1)
        for mode in ("focus","uid","gap"):
            altered=list(rows)
            if mode=="focus":altered[2]=row(.40,32,fg=False)
            if mode=="uid":altered[2]=row(.40,32,uid=111)
            if mode=="gap":del altered[2]
            self.assertEqual(analyze(altered,self.native).events[-1][2],CASES[3])

    def test_continuous_recovery_and_one_actual_hit(self):
        rows=[row(0,130),row(.10,135),row(.20,141)]
        for r in rows[1:]:r["obs"].update(last_hit_time=250,last_hit_age=.05)
        result=analyze(rows,self.native)
        phase="空中翼刃 2/96、99 ≥130f"
        self.assertAlmostEqual(result.recovery[(phase,"near")],.20)
        self.assertEqual(result.hits[phase],1)
        other=row(0,10);other["obs"]["quest_id"]=580
        self.assertEqual(analyze([other],self.native).used,0)

    def test_glide_crossing_is_not_damage_evidence(self):
        rows=[row(0,12,motion=27,shape=7),row(.20,24,motion=27,shape=7)]
        for i,r in enumerate(rows):
            r["obs"].update(action_name="app.Em0156_00Action.cBladeGlideFromGlide",
                            player_position={"x":0,"z":0},target_position={"x":i*8-4,"z":1})
        result=analyze(rows,self.native)
        self.assertEqual(len(result.crossings),1)
        self.assertFalse(result.events)

    def test_markdown_cli_and_live_tail(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"partial.jsonl"
            p.write_bytes((json.dumps(row(0,0))+"\n{").encode())
            self.assertEqual(len(list(samples(p))),1)
            out=subprocess.check_output([sys.executable,"-X","utf8",str(ROOT/"calibration"/"rey_wings.py"),str(p)])
            self.assertIn("partial.jsonl",out.decode("utf-8"))
            self.assertIn("来源未定",markdown([(p.name,analyze(samples(p),self.native))]))
            p.write_bytes(b"{broken\n")
            with self.assertRaises(ValueError):list(samples(p))


if __name__=="__main__":
    unittest.main()
