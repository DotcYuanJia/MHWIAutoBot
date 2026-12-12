import unittest
from analyze_hunt import actor, execution_review, progress_windows, reaction_samples
from calibration.roll_review import review
from calibration.train_landing import estimate, joints
from calibration.terrain_review import audit as beam_audit


def frame(t,h,cmd=None,hp=150,uid=1):
    r=dict(elapsed=t,foreground=True,session="A",boot="B",
           obs=dict(playing=True,quest_id=450,target_found=True,target_unique_index=uid,
                    health=hp,hunter_action_name=h,hunter_action_frame=31))
    if cmd:r.update(dispatch="sent",intent=dict(action=cmd,sprint=cmd=="strafe"))
    return r


class Review(unittest.TestCase):
    def test_roll_transition_and_terminal(self):
        rows=[frame(1,"cDodge","strafe"),frame(1.15,"cWpDodgeOff","dodge",1),frame(1.24,"cDieBack",hp=0)]
        rows[-1]["obs"].update(target_found=False,playing=False,failed=True,quest_id=-1)
        out=review(rows)
        self.assertEqual(out["shift_rolls"],[1])
        self.assertEqual(out["probes"][0]["state"],"interrupted")
        self.assertEqual(out["drops"][-1]["loss"],1)

    def test_gaps_and_replacements(self):
        for later in (frame(1.9,"cDodge"),frame(1.2,"cDodge",uid=3)):
            self.assertEqual(review([frame(1,"cWpMoveOff","dodge"),later])["probes"][0]["state"],"unknown")
        out=review([frame(1,"cWpMoveOff","dodge"),frame(1.2,"cWpMoveOff","dodge"),frame(1.5,"cDodge")])
        self.assertEqual([p["state"] for p in out["probes"]],["replaced","observed"])

    def test_repeated_frames_do_not_outvote_other_actions(self):
        self.assertIsNone(estimate({0:[2+3j]*100,1:[2+3j]*100}))
        self.assertIsNone(estimate({0:[2+3j]*100,1:[-5j],2:[9]}))
        self.assertEqual(estimate({0:[2+3j],1:[2+3j],2:[2+3j]}),(1.5,2.25,3))

    def test_reconstruct_horizontal_joint_from_actor_camera(self):
        o=dict(bearing_deg=90,aim_candidates=[dict(kind="head",distance=5,height=3,bearing_deg=90)])
        self.assertAlmostEqual(joints(o,1+2j,3+2j)["head"],5+2j)

    def test_no_credit_across_script_reset(self):
        a,b,c=frame(0,"cMove","guard"),frame(.1,"cGuardReaction_Tech"),frame(.3,"cIdle")
        a["detail"]="time guard against roar"
        b["obs"]["just_guard_action"]=True
        for r in (a,b,c):r["obs"]["target_hp"]=100
        self.assertEqual(list(reaction_samples([a,b]))[0][-2],"精防成功")
        b["boot"]=c["boot"]="new"
        self.assertEqual(list(reaction_samples([a,b]))[0][-2],"未确认")
        self.assertTrue(all(w["last"]-w["first"]<.25 for w in progress_windows([a,b,c],0,.5)))
        self.assertEqual(actor(frame(1,"cTackle")),"格挡/回避")
        self.assertEqual(actor(frame(1,"cWpDodgeOff")),"收刀")

    def test_repeated_terrain_samples_and_verified_whetstone(self):
        a,b=frame(1,"cPorterRideDash","use_selected"),frame(1.4,"cPorterRideDash")
        for r in (a,b):
            r["obs"]["rail_events"]={"beam":{"at":7,"contact":{"x":1}}}
            r["obs"]["rail_warning_error"]=1.54
        a.update(item_request={"at":7.2,"name":"whetstone"})
        b["observed_at"]=7.6
        b["obs"]["sharpening"]={"elapsed":.4,"state":"confirmed"}
        lines,receipts=execution_review([a,b])
        self.assertIn("近身雷炮发射事件 1 次","".join(lines))
        self.assertTrue(receipts[7.2]["verified"])

    def test_measured_terrain_loss_in_first_contact_record(self):
        rows=[frame(5,"cWpMoveOff","dodge"),frame(5.12,"cDamageSmash",hp=80),
              frame(5.25,"cDamageSmash",hp=80),frame(5.6,"cDamageSmash",hp=80)]
        for i,r in enumerate(rows):
            r.update(line=i+1,observed_at=r["elapsed"])
            r["obs"]["player_position"]=dict(x=1,y=1,z=1)
            if i:
                r["obs"]["rail_events"]=dict(beam=dict(at=5.05,id=18,collision=13,
                    contact=dict(x=4,y=0,z=5)))
        observed=beam_audit(rows)
        self.assertEqual(len(observed),1)
        self.assertEqual((observed[0]["loss"],observed[0]["gap"],observed[0]["height"]),(70,5,-1))
        self.assertEqual(observed[0]["commands"][0][1],"dodge")
        rows[0]["foreground"]=False
        observed=beam_audit(rows)[0]
        self.assertFalse(observed["loss"] or observed["commands"] or observed["complete"])
