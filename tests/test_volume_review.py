import json
import unittest

from calibration import guard_clock as gc, volume_review as vr, hit_replay as view
from calibration.native import build_policy_timing as native
from calibration.gs_routes import read_frames, compare_bits, TRAIN, HERE


def capsule(x, z=0):
    return [x,1,z,x,.6,z,.27]


def event(t, n=1):
    return dict(at=t,sequence=n,id=n,request=6,activation=5,index=1,part=1,
                attack=capsule(.48)+[3],hunter=capsule(0)+[3],flags={"guard":True,"tech_window":True})


def row(t, attack=None, uid=77, h="cMove", hp=150):
    return dict(observed_at=t,elapsed=t-10,boot=3,session=8,line=int(t*100),phase="hunt",foreground=True,
                obs=dict(playing=True,target_found=True,target_unique_index=uid,quest_id=450,
                hunter_action_name=h,health=hp,just_guard_action=h.startswith("cGuardReaction_Tech"),
                body_contacts=attack or []))


class Review(unittest.TestCase):
    def test_min_inside_segment(self):
        a=[0,0,-2,0,0,2,.3]
        b=[-2,.4,0,2,.4,0,.2]
        self.assertAlmostEqual(vr.gap(a,b),-.1)
        self.assertAlmostEqual(vr.gap(a,[0,1,0,0,1,0,.2]),.5)
        self.assertAlmostEqual(vr.gap(a,b),vr.gap(b,a))

    def test_live_only(self):
        v=dict(hunter=[capsule(0)+[1],capsule(1)+[0]],hunter_source="live",
               shapes=[capsule(1)+[6,1,5,1,3]])
        self.assertAlmostEqual(vr.verified_gap(v),.46)
        v["hunter_source"]="proxy"
        self.assertIsNone(vr.verified_gap(v))
        v["hunter_source"]="live"
        v["preview"]={"set":6}
        self.assertIsNone(vr.verified_gap(v))

    def test_repeated_contact_and_tech_middle(self):
        e=event(20)
        entries=list(vr.receipts([row(19.9),row(20.02,[e],h="cGuardReaction_TechMiddle",hp=137),
                                  row(20.09,[e],h="cGuardReaction_TechMiddle",hp=137)]))
        self.assertEqual(len(entries),1)
        self.assertEqual(gc.tag(entries[0]),"精防双证据")
        self.assertAlmostEqual(entries[0].loss,13)
        self.assertAlmostEqual(entries[0].intersection(),-.06)
        e["flags"]["tech_window"]=False
        self.assertNotEqual(gc.tag(entries[0]),"精防双证据")

    def test_guard_is_not_proof(self):
        x=list(vr.receipts([row(19.9),row(20.02,[event(20)],h="cDamageSmashFront",hp=109)]))[0]
        self.assertEqual(gc.tag(x),"受击")
        self.assertEqual(x.loss,41)

    def test_identity_and_chronology(self):
        a=row(19.87)
        a["obs"]["hit_forecast"]=dict(source="active",danger_set=6,danger_activation=5,eta=.13)
        b=row(20.03,[event(20)])
        self.assertEqual(len(list(vr.receipts([a,b]))[0].forecasts()),1)
        a["obs"]["target_unique_index"]=45
        self.assertFalse(list(vr.receipts([a,b]))[0].forecasts())
        a["obs"]["target_unique_index"]=77
        a["obs"]["hit_forecast"]["danger_activation"]=4
        self.assertFalse(list(vr.receipts([a,b]))[0].forecasts())
        a["foreground"]=False
        self.assertIsNone(list(vr.receipts([a,b]))[0].loss)

    def test_array_embedding(self):
        d={"run":"</script><h1>"}
        self.assertNotIn("</script>",view.render(d,"/*__COLLISIONS__*/"))
        self.assertEqual(view.translated([4,5,6,7,8,9,.57],[4,4,4]),[0,1,2,3,4,5,.57])

    def test_track_off_and_reopen(self):
        f=dict(start=55,end=192,keys=[[55,0,"29"],[104,0,"28"],[192,0,"2"]])
        self.assertEqual(native.decode(f),(55,104))
        f["keys"].append([205,0,"29"])
        self.assertIsNone(native.decode(f))

    def test_training_clock(self):
        filename=HERE/"runs"/TRAIN[-1]
        if not (filename/"frames.jsonl.gz").exists():
            self.skipTest("local training frames not present")
        doc=json.loads((HERE/"native/motion.json").read_bytes())
        clips={x["id"]:x for b in doc["banks"] if b["id"]==20 for x in b["motions"]}
        self.assertEqual(compare_bits(clips,read_frames(filename)),
                         dict(frames=858,compared=17160,positive=3169,errors=0))


if __name__=="__main__":
    unittest.main()
