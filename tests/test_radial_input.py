"""No Xbox device, no game. All times are on a fake monotonic clock."""
import unittest
from unittest.mock import Mock

from gamepad_input import GamepadExecutor, Profile, plan, vector
from xbox_target import Button as B, NEUTRAL


def fixture(slot=3,size=4,click=False):
    shared=dict(slot=slot,page=1,size=size,confirm="click" if click else "release",at=1.25)
    i=dict(shared,action="radial_use",item="max_potion",moving=True,move_yaw=90,sprint=True)
    proof=dict(shared,current=1,name="max_potion",uid=101,kind=0,value=4)
    o=dict(radial=proof,radial_status="use",target_unique_index=101,playing=True,
           target_found=True,drawn=False,mounted=False,health_ratio=.42,inventory={"max_potion":2})
    return i,o


class RadialInput(unittest.TestCase):
    def test_stick_angle_and_release_in_all_divisions(self):
        for size in range(2,13):
            for slot in range(size):
                i,o=fixture(slot,size)
                a,b,c=plan(i,obs=o,phase="hunt")
                self.assertAlmostEqual(a.until,.145)
                self.assertAlmostEqual(c.until,.320)
                self.assertEqual((a.report.rx,a.report.ry),(0,0))
                self.assertEqual((b.report.rx,b.report.ry),vector(360*slot/size))
                self.assertEqual((c.report.rx,c.report.ry),(0,0))
                for s in a,b,c:
                    self.assertEqual((s.report.lx,s.report.ly),vector(90))
                    self.assertEqual(s.report.buttons,int(B.LB|B.RB))

    def test_click_happens_while_tilted(self):
        i,o=fixture(2,8,True)
        steps=plan(i,obs=o,phase="hunt")
        self.assertEqual([bool(p.report.buttons&B.RS) for p in steps],[False,False,True,False,False])
        self.assertAlmostEqual(steps[-1].until,.368)
        self.assertEqual(steps[2].report.rx,32767)
        self.assertEqual(steps[-1].report.rx,0)

    def test_no_page_changes_during_a_quest(self):
        i,o=fixture()
        o["radial"].update(current=0,arrow="right")
        self.assertIsNone(plan(i,obs=o,phase="hunt"))
        o["radial_status"]="page"
        i.update(action="radial_page",arrow="right")
        self.assertIsNone(plan(i,obs=o,phase="hunt"))
        self.assertIsNone(plan(i,obs=o,phase="travel"))
        i["arrow"]=o["radial"]["arrow"]="up_left"
        diagonal=plan(i,obs=o,phase="hunt")
        self.assertIsNone(diagonal)
        i["arrow"]=o["radial"]["arrow"]="up"
        o["mounted"]=True
        self.assertIsNone(plan(i,obs=o,phase="hunt"))

    def test_wrong_target_selection_and_hazards_do_not_press(self):
        i,o=fixture()
        for fields in (dict(target_unique_index=4),dict(playing=False),dict(beam_risk={"gap":0}),
                       dict(health_ratio=.82),dict(loading=True),dict(drawn=True),dict(radial={})):
            self.assertIsNone(plan(i,obs={**o,**fields},phase="hunt"))
        for fields in (dict(item="other"),dict(page=4),dict(slot=0),dict(confirm="click"),
                       dict(auto=True),dict(slot=True),dict(size=0),dict(at=.2)):
            self.assertIsNone(plan({**i,**fields},obs=o,phase="hunt"))
        self.assertIsNone(plan(i,obs=o,phase="loot"))
        o["radial"].update(kind=2,value=12,auto=True)
        i["auto"]=True
        self.assertIsNone(plan(i,obs=o,phase="hunt"))
        o["radial"]["value"]=105
        i["sprint"]=False
        self.assertTrue(plan(i,obs=o,phase="hunt"))

    def test_steering_does_not_restart_the_confirm_timer(self):
        clock=[0.]
        target=Mock(index=0)
        target.reader.read.side_effect=lambda slot: target.send.call_args.args[0]
        focus=[True]
        with GamepadExecutor(target=target,profile=Profile(),threaded=False,foreground=lambda:focus[0],
                             clock=lambda:clock[0]) as pad:
            i,o=fixture(2,8,True)
            self.assertTrue(pad.apply(i,obs=o,phase="hunt"))
            clock[0]=.175
            self.assertTrue(pad.apply(dict(action="strafe",direction="left",duration=.38,steer_degrees=-8),
                                      obs=o,phase="hunt"))
            self.assertLess(pad.current.lx,0)
            self.assertEqual(pad.current.rx,32767)
            clock[0]=.228
            pad.poll()
            self.assertTrue(pad.current.buttons&B.RS)
            clock[0]=.313
            pad.poll()
            self.assertFalse(pad.current.buttons&B.RS)
            self.assertTrue(pad.current.buttons&B.LB)
            self.assertEqual(pad.current.rx,0)
            clock[0]=.385
            pad.poll()
            self.assertFalse(pad.current.buttons&B.LB)
            self.assertLess(pad.current.lx,0)
            self.assertTrue(pad.apply(i,obs=o,phase="hunt"))
            self.assertTrue(pad.apply(dict(action="guard",duration=.25),obs=o,phase="hunt"))
            self.assertFalse(pad.current.buttons&B.LB)
            self.assertEqual(pad.current.rt,255)
            self.assertTrue(pad.apply(i,obs=o,phase="hunt"))
            focus[0]=False
            pad.poll()
            self.assertEqual(pad.current,NEUTRAL)
