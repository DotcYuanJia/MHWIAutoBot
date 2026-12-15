import io
import json
import unittest

from autobot.quests import rey_mission
from autobot.trace import TraceWriter
from calibration.duel_windows import same_hunt
from gamepad_input import plan, Pulse
from xbox_target import Button as B, NEUTRAL, Report
from analyze_hunt import king_hunt_metrics, king_hunt_lines


class TenStar(unittest.TestCase):
    def sample(self):
        return dict(quest_id=609,quest_asset_id="650002",selected_mission_id=609,
                    target_id=23,target_legendary=2,target_profile="rey_dau",target_unique_index=22,
                    weapon_type=0,target_found=True,playing=True,target_hp=20000,health=150,in_combat=True,
                    distance=5,hit_tracking=True,hit_count=0,hit_damage=0,drawn=False,mounted=False)

    def test_no_cross_association(self):
        o=self.sample()
        self.assertTrue(rey_mission(o))
        self.assertTrue(rey_mission(o,{"asset_id":650002}))
        self.assertTrue(rey_mission({"quest_id":450},{"asset_id":600100}))
        self.assertFalse(rey_mission(o, {"asset_id":"600100"}))
        for fields in (dict(quest_id=450),dict(selected_mission_id=450),
                       dict(quest_asset_id="109005"),dict(quest_asset_id=None),
                       dict(selected_mission_id=None),dict(quest_id=0,selected_mission_id=0)):
            self.assertFalse(rey_mission({**o,**fields}))

    def test_skip_only_after_our_clear(self):
        o=self.sample()
        self.assertIsNone(plan(dict(action="quest_skip",mode="camera"),phase="loot",obs=o))
        o.update(playing=False,success=True,player_ready=True)
        self.assertTrue(plan(dict(action="quest_skip",mode="camera"),phase="loot",obs=o))
        o["quest_id"]=450
        self.assertIsNone(plan(dict(action="quest_skip",mode="camera"),phase="loot",obs=o))

    def test_detailed_collection_and_metrics(self):
        o=self.sample()
        log=io.StringIO()
        writer=TraceWriter(log,1,{"quest":"650002","operation":"hunt","config":{"lean": True}},{"lua":"test"})
        self.assertTrue(writer.detailed and writer.buffered)
        for t in [1.1,1.16]:
            writer.observe(dict(phase="hunt",obs=o,quest={"asset_id":"650002","mission_id":609}),t,True)
        rows=[json.loads(s) for s in log.getvalue().splitlines()]
        self.assertEqual(len(rows),2)
        self.assertTrue(all(map(same_hunt,rows)))
        self.assertIn("沙之古城的睥睨者","".join(king_hunt_lines("trace",king_hunt_metrics(rows))))
        rows[-1]["obs"]["target_legendary"]=1
        self.assertFalse(same_hunt(rows[-1]))

    def test_short_rising_hit_needs_tackle_and_only_taps_both_buttons(self):
        o=self.sample()
        o.update(drawn=True,hunter_motion_id=217,hunter_motion_bank_id=20,hunter_action_frame=35,
                 hunter_action_name="app.Wp00Action.cTackle")
        i=dict(action="attack",quick_rise=True,duration=.105)
        def order():
            return plan(i,obs=o,phase="hunt")
        step=order()[0]
        self.assertEqual(step.report.buttons,int(B.Y|B.B))
        self.assertAlmostEqual(step.until,.105)
        o["hunter_motion_id"]=237
        self.assertIsNone(order())
        o["hunter_motion_id"]=217
        i["duration"]=.63
        self.assertIsNone(order())

    def test_extend_a_live_chord_without_another_button_edge(self):
        o=self.sample()
        o.update(drawn=True,hunter_motion_id=474,hunter_motion_bank_id=20,
                 hunter_action_name="app.Wp00Action.cParryCharge")
        active=Report(int(B.Y|B.B),lt=255)
        tail=(Pulse(.135,active),Pulse(.38,Report(lt=255)))
        correction=dict(action="blade_aim",track_blade=True,blade_yaw=4,extend_offset=.063)
        def adjust(pad=active, pending=tail):
            return plan(correction,obs=o,phase="hunt",held=pad,pending=pending)
        steps=adjust()
        self.assertAlmostEqual(max(s.until for s in steps if s.report.buttons),.198)
        self.assertTrue(all(s.report.buttons==active.buttons for s in steps if s.until<=.198))
        self.assertIsNone(adjust(NEUTRAL))
        self.assertIsNone(adjust(pending=()))
        self.assertIsNone(adjust(Report(int(B.Y))))
        o["hunter_motion_id"]=338
        self.assertIsNone(adjust())
        o["hunter_motion_id"]=474
        correction["extend_offset"]=.44
        self.assertIsNone(adjust())
