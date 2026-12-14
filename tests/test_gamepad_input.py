"""Virtual pad regression tests. No test connects a device or runs the game."""
import ctypes
import io
import json
import math
from contextlib import redirect_stdout
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

import bot
import gamepad_runtime
import orange_input
from input_timer import InputTimer
from calibration.gamepad_review import review
from gamepad_input import GamepadExecutor, Profile, plan, vector
from xbox_target import Button as B, NEUTRAL, Report, XboxTarget, _Packet, _State


class MonsterRideTests(unittest.TestCase):
    def test_separate_mount_inputs_and_no_crossing_to_ground(self):
        obs = dict(quest_id=450, target_profile="rey_dau", playing=True, target_found=True,
                   mounted=False, hunter_motion_bank_id=16)
        for action, hunter, expected in (
            ("ride_knife", "Start", Report(int(B.Y))),
            ("ride_weapon", "Move", Report(int(B.RB))),
            ("ride_brace", "DamageLow", Report(rt=255)),
        ):
            obs["hunter_action_name"] = "app.PlayerCommonAction.cBattleRide" + hunter
            packet, = plan(action, obs=obs, phase="hunt")
            self.assertEqual(packet.report, expected)
            for changes in (dict(mounted=True), dict(hunter_motion_bank_id=20),
                            dict(hunter_action_name="app.PlayerCommonAction.cIdle"),
                            dict(playing=False), dict(target_found=False)):
                self.assertIsNone(plan(action, obs={**obs, **changes}, phase="hunt"))
            self.assertIsNone(plan(action, obs=obs, phase="loot"))


class QuestSkipTests(unittest.TestCase):
    def test_emergency_dive_keeps_away_heading_and_sprint(self):
        first, last = plan({"action": "dodge", "dive": True, "move_yaw": 130, "duration": .218},
                           phase="hunt", obs={"drawn": False, "mounted": False})
        self.assertEqual(first.report.buttons, int(B.RB | B.A))
        self.assertEqual(last.report.buttons, int(B.RB))
        self.assertLess(first.report.ly, -18000)
        self.assertGreater(last.report.lx, 20000)

    def test_early_sneak_keeps_stick_and_drops_sprint(self):
        obs=dict(quest_id=450,in_combat=False,mounted=False,drawn=False)
        i=dict(action="sneak_attack",duration=.09,rear_approach=True,move_yaw=9)
        first,last=plan(i,obs=obs,phase="hunt",held=Report(int(B.RB)))
        self.assertEqual(first.report.buttons,int(B.B))
        self.assertGreater(first.report.ly,30000)
        self.assertEqual(last.report.ly,first.report.ly)
        self.assertFalse(last.report.buttons)
        self.assertIsNone(plan(i,obs=dict(obs,in_combat=True),phase="hunt"))
        self.assertIsNone(plan(i,obs=dict(obs,mounted=True),phase="hunt"))

    def test_view_hold_only_in_post_clear_loot(self):
        o=dict(quest_id=450,success=True,playing=False,result=False,loading=False,
               hunter_action_name="app.PlayerCommonAction.cIdle",player_ready=True,
               drawn=False,mounted=False,move_action_enabled=True)
        i=dict(action="quest_skip",mode="return",carved=3,proof="three_and_disabled")
        pulse,=plan(i,obs=o,phase="loot")
        self.assertEqual(pulse.report,Report(int(B.VIEW)))
        self.assertEqual(pulse.until,1.6)
        self.assertIsNone(plan(i,obs=o,phase="rewards"))
        self.assertIsNone(plan(dict(i,carved=2),obs=o,phase="loot"))
        for change in (dict(player_ready=False),dict(playing=True),dict(quest_id=451),dict(loading=True),
                       dict(success=False),dict(result=True),dict(hunter_action_name="app.PlayerCommonAction.cHagitori")):
            self.assertIsNone(plan(i,obs={**o,**change},phase="loot"))
        tap,=plan(dict(action="quest_skip",mode="camera"),obs=o,phase="loot")
        self.assertEqual(tap.report,Report(int(B.VIEW)))
        self.assertLess(tap.until,.12)


class MockTarget:
    index = 2

    def __init__(self):
        self.output = [NEUTRAL]
        self.closed = False
        self.reader = self
        self.lag = False
        self.disconnected = False

    def send(self, report):
        assert not self.closed
        self.output.append(report)

    def read(self, slot):
        assert slot == self.index
        if self.disconnected:
            return None
        return NEUTRAL if self.lag else self.output[-1]

    def close(self):
        assert not self.closed
        self.closed = True


class Layout(unittest.TestCase):
    def test_xusb_layout_and_ranges(self):
        self.assertEqual(ctypes.sizeof(_Packet), 12)
        self.assertEqual(ctypes.sizeof(_State), 16)
        good = Report(B.Y | B.B, 255, 0, -32768, 32767, 0, 22)
        self.assertEqual(good.summary()["buttons"], ["B", "Y"])
        for args in ({"buttons":0x400},{"buttons":None},{"lt":256},{"lx":True},
                     {"rt":-1},{"ry":32768},{"rx":-32769},{"ly":.7}):
            with self.assertRaises(ValueError):
                Report(**args)

    def test_profile_and_finite_camera(self):
        p = Profile()
        for bad in ({"yaw_rate":float("inf")},{"response_power":-1},{"right_deadzone":.98},
                    {"horizontal_sign":True},{"item_cycle":"Y"},{"confirm":"LEFT"},{"focus":"auto"}):
            with self.assertRaises(ValueError):
                Profile(**bad)
        self.assertEqual(p.camera(.4), (0,0))
        self.assertEqual(p.camera(12)[0], -p.camera(-12)[0])
        self.assertEqual(p.camera(12)[0], -Profile(horizontal_sign=-1).camera(12)[0])
        self.assertLessEqual(p.camera(320)[1],.195)
        self.assertLessEqual(p.camera(320,True)[1],.135)
        self.assertGreater(p.camera(9)[0], p.camera(3)[0])
        self.assertIsInstance(Profile.load(), Profile)

    def test_only_new_free_slot(self):
        with patch("xbox_target.XInput") as x, patch("xbox_target._bind") as dll:
            x.return_value.slots.return_value=[0,1,2,3]
            with self.assertRaisesRegex(OSError,"No free"):
                XboxTarget()
            dll.assert_not_called()

    def test_pinned_client_rejects_changed_bytes(self):
        with self.assertRaisesRegex(ValueError, "integrity"):
            gamepad_runtime.unpack(b"wrong package")

    def test_vectors(self):
        self.assertEqual(vector(0),(0,32767))
        self.assertEqual(vector(-90),(-32767,0))
        self.assertEqual(vector(180),(0,-32767))
        self.assertEqual(vector(135),vector(-225))
        self.assertAlmostEqual(math.hypot(*vector(45)),32767,delta=1)
        self.assertAlmostEqual(math.hypot(*vector(11,.65)),32767*.65,delta=1)
        move = plan(dict(action="approach",move_yaw=21.4,direction="left",sprint=True,steer_degrees=-7))
        self.assertEqual((move[0].report.lx,move[0].report.ly),vector(21.4))
        self.assertLess(move[0].report.rx,0)
        self.assertEqual(move[-1].report.rx,0)
        self.assertEqual(move[-1].report.buttons,B.RB)

    def test_confirm_depends_on_context(self):
        for phase, key in (("loot",B.B),("menu",B.A),("reward",B.A)):
            self.assertEqual(plan("confirm",phase=phase)[0].report.buttons,key)
        self.assertEqual(plan("back",profile=Profile(confirm="B"))[0].report.buttons,B.A)
        self.assertEqual(plan("mount")[0].report.buttons,B.UP)
        self.assertEqual(plan("dismount")[0].report.buttons,B.A)
        self.assertEqual(plan("sheathe",obs={"drawn":False}),())
        self.assertEqual(plan("sheathe",obs={"drawn":True})[0].report.buttons,B.X)

    def test_tackle_origin_and_offset(self):
        self.assertIsNone(plan("tackle"))
        self.assertIsNone(plan(dict(action="tackle",tackle_source="unknown")))
        self.assertEqual(plan(dict(action="tackle",tackle_source="roll_tackle"))[0].report.buttons,B.Y)
        self.assertEqual(plan(dict(action="tackle",tackle_source="side_tackle"))[0].report.buttons,B.B)
        self.assertEqual(plan(dict(action="tackle",confirmed_charge=True))[0].report.buttons,B.B)
        tackle = plan("tackle",held=Report(B.Y))
        self.assertEqual([p.report.buttons for p in tackle],[B.B|B.Y,B.B])
        self.assertEqual(plan("offset")[0].report.buttons,B.Y|B.B)
        self.assertEqual(plan("guard")[0].report,Report(rt=255))

    def test_focus_turn_exit_and_combo(self):
        lt=Report(lt=255)
        active={"focus_active":True}
        turn=dict(action="turn",degrees=-22)
        seq=plan(turn,held=lt,obs=active)
        self.assertTrue(all(p.report.lt==255 for p in seq))
        self.assertLess(seq[0].report.rx,0)
        self.assertEqual(seq[-1].report,lt)
        self.assertGreaterEqual(seq[-1].until,.53)
        self.assertEqual(plan(turn,obs=active)[0].report.lt,0)
        self.assertEqual(plan(turn,held=lt,obs=active,profile=Profile(focus="toggle"))[0].report.lt,0)
        self.assertEqual(plan("focus",held=lt,obs=active),())
        self.assertEqual(plan("guard",held=lt,obs=active)[0].report,Report(rt=255))
        self.assertEqual(plan(dict(action="approach",exit_focus=True),held=lt,obs=active)[0].report.lt,0)
        self.assertEqual(plan("focus_strike",held=lt,obs=active)[0].report,Report(B.RB,lt=255))
        self.assertEqual(plan("focus_strike",obs=active)[0].report,lt)
        self.assertEqual(plan("slinger_shot")[1].report,Report(lt=255,rt=255))

    def test_item_cursor_and_release(self):
        seq=plan("next_item")
        self.assertEqual([p.report.buttons for p in seq],[B.LB,B.LB|B.B,B.LB])
        self.assertGreater(seq[-1].until,.25)
        self.assertEqual(plan("next_item",profile=Profile(item_cycle="LEFT"))[1].report.buttons,B.LB|B.LEFT)
        seq=plan("use_selected",held=Report(B.LB))
        self.assertEqual(seq[0].report,NEUTRAL)
        self.assertEqual(seq[-1].report,Report(B.X))
        run=plan(dict(action="sprint",use_selected=True,duration=.6))
        self.assertEqual(run[0].report,Report(B.RB|B.X,ly=32767))
        self.assertEqual(run[-1].report,Report(B.RB,ly=32767))

    def test_bad_values(self):
        for intent in (None,[],{},True,"unknown",dict(action="turn",degrees=float("nan")),
                       dict(action="attack",duration=False),dict(action="dodge",direction="??"),
                       dict(action="sprint",move_yaw="left"),dict(action="attack",draw_yaw=float("inf"))):
            with self.subTest(intent=intent):
                self.assertIsNone(plan(intent))

class ExecutorTests(unittest.TestCase):
    def setUp(self):
        self.now=1.
        self.foreground=True
        self.device=MockTarget()
        self.ctrl=GamepadExecutor(target=self.device,foreground=lambda:self.foreground,
                                  clock=lambda:self.now,profile=Profile(),threaded=False)
        self.addCleanup(self.ctrl.close)

    def advance(self,dt):
        self.now+=dt
        self.ctrl.poll()
        return self.device.output[-1]

    def test_continuous_draw_and_new_edge(self):
        self.assertTrue(self.ctrl.apply(dict(action="charge",duration=1.7,draw_yaw=-17)))
        self.assertEqual(self.ctrl.current,Report(B.Y,lx=vector(-17)[0],ly=vector(-17)[1]))
        self.assertEqual(self.advance(.17),Report(B.Y))
        self.ctrl.apply(dict(action="charge",duration=.7,sustain=True))
        self.assertEqual(self.ctrl.current,Report(B.Y))
        self.ctrl.apply("attack")
        self.assertEqual(self.ctrl.current,NEUTRAL)
        self.assertEqual(self.advance(.04),Report(B.Y))
        self.assertEqual(self.advance(.15),NEUTRAL)

    def test_actual_lt_sequence_from_fifteenth_trial(self):
        self.assertTrue(self.ctrl.apply("focus"))
        self.advance(.109)
        self.ctrl.apply(dict(action="turn",degrees=16),obs=dict(focus_active=True))
        self.assertEqual(self.advance(.42),Report(lt=255))
        self.ctrl.apply("focus_strike",obs=dict(focus_active=True))
        self.assertEqual(self.ctrl.current,Report(B.RB,lt=255))
        self.ctrl.apply("guard")
        self.assertEqual(self.ctrl.current,Report(rt=255))
        self.assertEqual(self.advance(.1),NEUTRAL)

    def test_focus_loss_cancels_remaining_pulses(self):
        self.ctrl.apply("next_item")
        self.foreground=False
        self.assertEqual(self.advance(.08),NEUTRAL)
        self.assertFalse(self.ctrl.apply("attack"))
        self.foreground=True
        self.assertEqual(self.advance(.03),NEUTRAL)
        self.assertEqual(self.ctrl.feedback["lost_focus"],1)
        self.assertEqual(self.device.output,[NEUTRAL,Report(B.LB),NEUTRAL])

    def test_aim_preserves_attack_and_absolute_release(self):
        for action,key in (("offset",B.Y|B.B),("charge",B.Y)):
            self.ctrl.apply(dict(action=action,duration=.89))
            for angle in (12,-23,17,0):
                self.advance(.20)
                self.assertTrue(self.ctrl.apply(dict(action="blade_aim",track_blade=True,blade_yaw=angle),
                                               obs=dict(drawn=True)))
                self.assertEqual(self.ctrl.current.buttons,key)
                self.assertEqual(self.ctrl.current.lt,255)
            self.assertEqual(self.advance(.089).buttons,key)
            self.assertEqual(self.advance(.002).buttons,0)
            self.assertEqual(self.advance(.39),NEUTRAL)

    def test_aim_never_overrides_guard_or_roll(self):
        for action in ("guard","dodge"):
            self.ctrl.apply(action)
            state=self.ctrl.current
            self.assertFalse(self.ctrl.apply(dict(action="blade_aim",track_blade=True),obs=dict(drawn=True)))
            self.assertEqual(self.ctrl.current,state)

    def test_slinger_axes(self):
        aim=dict(action="slinger_aim",degrees=-15,pitch=12)
        o=dict(drawn=False,mounted=False)
        self.assertIsNone(plan(aim,obs=dict(o,drawn=True)))
        seq=plan(aim,obs=o)
        self.assertLess(seq[0].report.rx,0)
        self.assertGreater(seq[0].report.ry,0)
        self.assertEqual(seq[-1].report,Report(lt=255))

    def test_release_stale_or_bad_order(self):
        self.ctrl.apply("guard")
        self.assertFalse(self.ctrl.apply("invalid"))
        self.assertEqual(self.ctrl.current,NEUTRAL)
        self.ctrl.apply("sprint")
        self.assertTrue(self.ctrl.sprinting())
        self.assertEqual(self.advance(-1),NEUTRAL)
        self.assertTrue(self.ctrl.apply("release"))

    def test_readback_ack_is_not_a_schedule(self):
        self.device.lag=True
        self.ctrl.apply("next_item")
        self.advance(.02)
        self.assertEqual(self.ctrl.take_receipts(),[])
        self.device.lag=False
        self.advance(.02)
        self.advance(.01)
        self.advance(.04)
        self.advance(.08)
        seen=self.ctrl.take_receipts()
        self.assertEqual([e["step"] for e in seen],[0,1,2])
        self.assertEqual([e["order"] for e in seen],[self.ctrl.last_request["order"]]*3)
        self.assertEqual(seen[0]["after_ms"],40)
        self.assertEqual(self.ctrl.take_receipts(),[])
        self.assertEqual(self.advance(.31),NEUTRAL)

    def test_raw_frame_and_deadline(self):
        self.assertTrue(self.ctrl.frame(Report(B.A,lx=42),.1))
        self.assertEqual(self.advance(.101),NEUTRAL)
        for duration in (True,-.2,0,.251,float("nan")):
            self.ctrl.apply("guard")
            self.assertFalse(self.ctrl.frame(Report(B.A),duration))
            self.assertEqual(self.ctrl.current,NEUTRAL)
        self.assertFalse(self.ctrl.frame(None,.05))
        self.assertFalse(self.ctrl.wait_for_game(lambda:True))

    def test_device_loss_and_close(self):
        self.ctrl.apply("guard")
        self.device.disconnected=True
        with self.assertRaises(OSError):
            self.advance(.02)
        self.ctrl.close()
        self.ctrl.close()
        self.assertEqual(self.device.output[-1],NEUTRAL)
        self.assertTrue(self.device.closed)
        with self.assertRaises(OSError):
            self.ctrl.apply("attack")

    def test_close_before_expiry(self):
        self.ctrl.apply(dict(action="charge",duration=2.5))
        self.ctrl.close()
        self.assertEqual(self.device.output[-1],NEUTRAL)
        self.assertTrue(self.device.closed)


class Routing(unittest.TestCase):
    def test_pilot_dispatch_and_disable_lease(self):
        # Exercise the main loop, including Windows readback on a later
        # snapshot, without directing any output to the game or a real pad.
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as folder:
            root=Path(folder)
            bot.write(root/"status.json",dict(boot="pilot",gamepad_protocol=1,quest_protocol=1))
            quest=dict(asset_id="600100",title="test",enemy_name="offline")
            bot.write(root/"quests.json",dict(schema=1,quests=[quest]))
            target=MockTarget()
            pad=GamepadExecutor(target=target,foreground=lambda:True,clock=lambda:1.,threaded=False)
            self.addCleanup(pad.close)
            common=dict(boot="pilot",session="check",phase="hunt",obs={})
            snapshots=[(dict(common,sequence=1,intent=dict(action="guard",duration=.42)),.01),
                       (dict(common,sequence=2,intent=dict(action="attack")),.31),
                       (dict(common,sequence=3,phase="complete",detail="tested"),0)]
            with patch.object(bot,"ROOT",root), patch.object(bot,"uuid") as ids, \
                 patch.object(bot,"ctypes") as api, \
                 patch.object(bot,"msvcrt",getattr(bot,"msvcrt",Mock()),create=True), \
                 patch("orange_input.controller_for",return_value=pad), \
                 patch.object(pad,"wait_for_game",return_value=True), \
                 patch("bot.StatusReader.poll",side_effect=snapshots), \
                 patch("analyze_hunt.report",return_value="test"),redirect_stdout(io.StringIO()):
                ids.uuid4.return_value.hex="check"
                api.windll.user32.GetAsyncKeyState.return_value=0
                self.assertEqual(bot.run(root,root,quest=quest),"complete tested")
            self.assertEqual(target.output,[NEUTRAL,Report(rt=255),NEUTRAL])
            self.assertTrue(target.closed)
            self.assertFalse(bot.read(root/"command.json")["enabled"])
            self.assertTrue(bot.read(root/"command.json")["config"]["lean"])
            path=next((root/"runs").glob("*.jsonl"))
            first,stale,last=map(json.loads,path.read_text(encoding="utf-8").splitlines())
            self.assertEqual(first["dispatch"],"sent")
            self.assertEqual(stale["dispatch"],"stale")
            self.assertEqual(stale["xinput_receipts"][0]["order"],first["gamepad"]["order"])
            self.assertEqual(last["phase"],"complete")

    def test_timer_fallback_and_bounds(self):
        with InputTimer(False) as timer, patch("input_timer.time.sleep") as sleep:
            timer.sleep(.004)
            sleep.assert_called_once_with(.004)
            for invalid in (0,-1,float("inf"),float("nan")):
                with self.assertRaises(ValueError):
                    timer.sleep(invalid)
        with InputTimer() as timer:
            timer.sleep(.001)
        self.assertIsNone(timer.handle)

    def test_receipts_only_match_prior_steps_in_the_same_session(self):
        sent=dict(boot="game",session="a",foreground=True,dispatch="sent",dispatch_elapsed=1.2,
                  intent=dict(action="guard",duration=.35),
                  gamepad=dict(order=1,sequence=[dict(until_ms=350,**Report(rt=255).summary())]))
        ack=dict(order=1,step=0,after_ms=2.9)
        sample=dict(boot="game",session="a",foreground=True,xinput_receipts=[ack,ack,dict(order=1,step=1)])
        q=review(enumerate([sent,sample]),Profile())
        self.assertEqual((q["mapped"],q["logged_orders"],q["scheduled_steps"],q["observed_steps"]),(1,1,1,1))
        self.assertFalse(q["changed"])
        q=review(enumerate([sent,dict(sample,session="b")]),Profile())
        self.assertEqual(q["observed_steps"],0)

    def test_wrong_protocol_prevents_attachment(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as folder, patch("orange_input.controller_for") as init:
            bot.write(Path(folder)/"status.json",dict(boot="prev",phase="idle",quest_protocol=1))
            with self.assertRaisesRegex(SystemExit,"gamepad"):
                bot.run(Path(folder), Path(folder))
            init.assert_not_called()

    def test_default_and_explicit_keyboard(self):
        for opts,backend in (([],"gamepad"),(["--input","keyboard"],"keyboard")):
            with patch("sys.argv",["bot.py","run","--quest","600100",*opts]), \
                 patch("bot.run",return_value="complete") as pilot, redirect_stdout(io.StringIO()):
                self.assertEqual(bot.main(),0)
            self.assertEqual(pilot.call_args.kwargs["backend"],backend)

    def test_readonly_and_missing_pad_never_fall_back(self):
        exe=Path("MonsterHunterWilds.exe")
        with patch("orange_input.GameWindow") as window, patch("orange_input.Executor") as keys, \
             patch("gamepad_input.GamepadExecutor",side_effect=OSError("offline")) as pad:
            self.assertIs(orange_input.controller_for(exe,read_only=True),window.return_value)
            pad.assert_not_called()
            with self.assertRaises(OSError):
                orange_input.controller_for(exe)
            pad.assert_called_once_with(exe)
            keys.assert_not_called()
            with self.assertRaises(ValueError):
                orange_input.controller_for(exe,"auto")
            self.assertIs(orange_input.controller_for(exe,"keyboard"),keys.return_value)


if __name__=="__main__":
    unittest.main()
