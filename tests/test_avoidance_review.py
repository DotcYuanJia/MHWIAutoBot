import unittest

from calibration.avoidance_review import losses, match_contact, rays, rolls, trigger


class AvoidanceReview(unittest.TestCase):
    @staticmethod
    def row(n,h="cRun",action=None,**fields):
        a=dict(n=n,h=h,m="cHook",phase="hunt",block=1,t=1+.05*n,detail="cHook",health=150,
               decision_stage="evade",target_unique_index=3,beam_uid=3,ground_uid=3,
               player_position={"x":0,"y":0,"z":0},target_position={"x":6,"y":2,"z":0},
               hunter_action_frame=10,i={"action":action} if action else {})
        return {**a,**fields}

    def test_dispatch_is_not_startup(self):
        r=[self.row(0,action="dodge"),self.row(1,"cStepUpWallDash"),
           self.row(2,action="dodge",decision_stage="discharge"),self.row(3,"cDodge")]
        a,b=list(rolls(r))
        self.assertIsNone(a["start"])
        self.assertAlmostEqual(b["start"],.05)
        self.assertEqual((a["trigger"],b["trigger"]),("motion","field"))
        r[3]["block"]=2
        self.assertIsNone(list(rolls(r))[1]["start"])

    def test_point_requires_active_sphere_and_matching_position(self):
        event=dict(attack=[4,1,1,4,1,1,2],flags={"guard":True},at=1.04)
        spark=dict(x=4,z=1,at=1,radius=2,id=28)
        a=self.row(1,health=132,body_contacts=[event],ground_events=[spark])
        self.assertEqual(match_contact(a,event),"point")
        row,=list(losses([self.row(0),a]))
        self.assertEqual((row["guard"],row["amount"]),(True,18))
        for delta in (dict(id=29),dict(x=4.7),dict(at=.1),dict(radius=3)):
            a["ground_events"]=[{**spark,**delta}]
            self.assertEqual(match_contact(a,event),"unknown")
        a["ground_events"]=[spark]
        a["ground_uid"]=4
        self.assertEqual(match_contact(a,event),"unknown")
        self.assertEqual(match_contact(a,{**event,"resource":1}),"body")

    def test_live_beam_differs_from_warning_and_fast_drift(self):
        pose=dict(at=1,hunter_source="live",hunter=[[0,0,0,0,1,0,.25,1],[0,1,0,0,2,0,.25,1]],velocity=[0,0,10])
        a=self.row(0,action="dodge",beam_risk=dict(family="small",gap=5),hurt_pose=pose)
        self.assertEqual(trigger(a),"shot")
        live=dict(stage="fire",family="small",at=1.18,live_at=1.2,live=[-3,1,2,3,1,2,.8])
        b=self.row(4,beam_events=[live])
        r=rays(a,[a,b])
        self.assertAlmostEqual(r["gap"],.95)
        self.assertLess(r["drift"],0)
        for delta in (dict(beam_uid=4),dict(beam_events=[{**live,"stage":"warning"}]),
                      dict(beam_events=[live,{**live,"at":1.21}])):
            self.assertIsNone(rays(a,[a,{**b,**delta}]))
