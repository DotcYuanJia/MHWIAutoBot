from unittest import TestCase
from short_trial import Trial
from calibration.gs_commitment import cases, classify, summarize
from calibration.wing_slam_review import rotate
from calibration.landing_compare import load
from pathlib import Path

def obs(h="cMove",**kw):
    d=dict(quest_id=450,target_profile="rey_dau",target_id=23,target_legendary=2,target_found=True,
           target_object_address="o",target_unique_index=4,weapon_type=0,hit_count=1,hit_damage=235,
           target_hp=5555,health=132,hit_tracking=True,playing=True,mounted=False,in_combat=True,
           hunter_action_name="app.Wp00Action."+h,hunter_motion_id=31,hunter_motion_bank_id=20,
           hunter_action_frame=2,drawn=True,distance=8)
    d.update(kw)
    return d


class ShortTrialTests(TestCase):
    def test_start_only_at_on_foot_contact(self):
        t=Trial(180)
        self.assertIsNone(t.inspect("travel",obs(distance=9),9,True))
        self.assertIsNone(t.inspect("hunt",obs(mounted=True),20,True))
        self.assertIsNone(t.inspect("hunt",obs(distance=21),33,True))
        self.assertIsNone(t.inspect("hunt",obs(),50,False))
        self.assertIsNone(t.first)
        self.assertIsNone(t.inspect("hunt",obs(),84,True))
        self.assertIsNone(t.inspect("hunt",obs(),263.99,True))
        self.assertIn("budget",t.inspect("hunt",obs(),264,True))

    def test_front_window_owner_and_damage(self):
        t=Trial(90)
        t.inspect("hunt",obs(),0,True)
        self.assertIsNone(t.inspect("hunt",obs(health=61,target_unique_index=9),.1,True))
        t.inspect("hunt",obs(),.2,True)
        self.assertIsNone(t.inspect("hunt",obs(health=59),1,True))
        t.inspect("hunt",obs(),1.1,True)
        self.assertIn("critical",t.inspect("hunt",obs(health=65.4),1.2,True))
        self.assertIn("faint",t.inspect("travel",obs("cDieFront",health=0,target_found=False),1.4,True))

    def test_canceled_slashes_do_not_count_as_misses(self):
        t=Trial(100)
        states=[obs(),obs("cVerticalSlash",hunter_motion_id=213,hunter_action_frame=12),obs("cDodge"),
                obs("cVerticalSlash",hunter_motion_id=213,hunter_action_frame=65),obs("cDamage",damage_action=True)]
        for i,o in enumerate(states):self.assertIsNone(t.inspect("hunt",o,i/10,True))
        self.assertEqual(t.misses,0)

    def test_swing_outcomes(self):
        t=Trial(200)
        swing=obs("cVerticalSlash",hunter_motion_id=213,hunter_action_frame=53)
        for i,o in enumerate([obs(),swing,obs(),swing]):
            self.assertIsNone(t.inspect("hunt",o,i/10,True))
        self.assertIn("swings",t.inspect("hunt",obs(),.45,True))

    def test_previous_swing_hit_not_credited(self):
        def frame(i,o):
            return dict(phase="hunt",session="s",boot="b",line=i,observed_at=i/10,foreground=True,obs=o)
        rows=[frame(1,obs("cVerticalSlash",hunter_motion_id=213,hunter_action_frame=37))]
        rows[0].update(dispatch="sent",intent={"action":"attack"})
        for i,h in enumerate(("cVerticalSlash","cStrongCharge","cStrongVerticalSlash","cMove"),2):
            rows.append(frame(i,obs(h,last_hit_action="cVerticalSlash",last_hit_time=.19,hit_count=2,hit_damage=444)))
        out=list(cases(rows))
        self.assertEqual(len(out),1)
        self.assertEqual(summarize(out)["strong"]["touch_n"],0)
        rows[-1]["obs"].update(last_hit_time=.43,last_hit_damage=237,hit_count=3,hit_damage=681,last_hit_action="cStrongVerticalSlash")
        self.assertAlmostEqual(next(cases(rows))["touch"],.33)

    def test_motion_and_origin(self):
        o=obs(hunter_motion_id=341,hunter_action_frame=30)
        self.assertEqual(classify(o,"cAttackToWalk","cStrongVerticalSlash"),"spirit")
        self.assertEqual(classify(o,"cAttackToWalk","cVerticalSlash"),"strong")
        o["hunter_action_frame"]=80
        self.assertIsNone(classify(o,"cAttackToWalk","cStrongVerticalSlash"))
        c=[1,4,0,1,5,0,.28,3]
        v=rotate(c,dict(x=0,z=0),2)
        self.assertAlmostEqual(v[0],0)
        self.assertAlmostEqual(v[2],1)
        self.assertEqual(v[6:],c[6:])
        self.assertEqual(c,rotate(c,dict(x=0,z=0),0))

    def test_path_integrity(self):
        rows=load(Path(__file__).resolve().parents[1]/"orange/rey_paths.lua")
        self.assertEqual({k[2] for k in rows},{26,62,125,156,196,358})
