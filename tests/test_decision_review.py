import unittest
from calibration.decision_review import audit


def row(t, *, n=0, damage=0, phase="hunt", uid=4, foreground=True, **changes):
    obs=dict(quest_id=450,playing=True,target_found=True,target_unique_index=uid,
             health=150,hit_count=n,hit_damage=damage,hit_tracking=True,distance=5,
             mounted=False,hunter_action_name="app.Wp00Action.cIdle",target_hp=1200)
    obs.update(changes)
    return dict(elapsed=t,foreground=foreground,obs=obs,phase=phase,session="one",boot="A")


class DecisionReviewTests(unittest.TestCase):
    def test_no_progress_survives_phase_and_part_changes(self):
        rows=[row(k*.25,phase="travel" if k<96 else "hunt",aim_kind=("head","left_foot")[k%2])
              for k in range(121)]
        s=audit(rows)
        self.assertEqual(s["periods"][0]["duration"],30)
        self.assertEqual(s["periods"][0]["phases"]["travel"],24)
        self.assertEqual(s["switches"],120)

    def test_only_local_confirmed_progress_ends_a_period(self):
        s=audit([row(0),row(.2,target_hp=900),row(.4,n=1,damage=100),row(.6,n=1,damage=100)])
        self.assertEqual(s["ts"],[(.4,1,100)])
        self.assertEqual(len(s["periods"]),2)

    def test_gap_focus_identity_and_reset_are_unknown(self):
        for b in (row(.2,foreground=False),row(.2,uid=2),row(.2,hit_tracking=False),
                  row(.2,loading=True),row(.2,health=0),row(.2,n=1,damage=0),row(.2,session="b")):
            if "session" in b["obs"]:
                b["session"]=b["obs"].pop("session")
            s=audit([row(0),b,row(.4)])
            self.assertFalse(s["ts"] or s["periods"])
            self.assertAlmostEqual(s["unknown"],.4)
        self.assertEqual(audit([row(0),row(.7)])["coverage"],0)

    def test_next_frame_replays_are_not_new_orders(self):
        rows=[row(0),row(.2),row(.4),row(.5)]
        rows[0].update(dispatch="sent",intent={"request_id":1,"action":"attack"})
        for r in rows[1:]:
            r["obs"].update(order_result={"id":1,"state":"observed"})
        r=audit(rows)
        self.assertEqual(r["sent"],1)
        self.assertEqual(r["replies"]["observed"],1)
        self.assertFalse(r["ts"])

    def test_rejected_control_is_not_dispatched_or_confirmed(self):
        a,b=row(0),row(.1)
        a.update(dispatch="rejected",intent={"action":"attack","request_id":1})
        b["obs"]["order_result"]={"id":1,"state":"observed"}
        s=audit([a,b])
        self.assertEqual(s["sent"],0)
        self.assertFalse(s["replies"])

    def test_post_guard_separates_input_action_and_hit(self):
        rows=[row(0,hunter_action_name="app.Wp00Action.cGuard"),row(.1),row(.3),row(.5),
              row(.8,n=1,damage=100)]
        rows[2].update(dispatch="sent",intent={"action":"attack","request_id":1})
        rows[3]["obs"]["hunter_action_name"]="app.Wp00Action.cVerticalSlash"
        window=audit(rows)["post"][0]
        for key,t in (("sent",.2),("attack",.4),("hit",.7)):
            self.assertAlmostEqual(window[key],t)
        self.assertNotIn("geometry",window)

    def test_mounted_spawn_is_not_arrival(self):
        self.assertIsNone(audit([row(0,mounted=True),row(.3,distance=25)]))

    def test_one_slash_blends_two_clips_before_hit(self):
        h="app.Wp00Action.cVerticalSlash"
        rows=[row(0),row(.2,hunter_action_name=h,hunter_motion_id=302,hunter_action_frame=21),
              row(.4,hunter_action_name=h,hunter_motion_id=213,hunter_action_frame=35),
              row(.5,hunter_action_name=h,hunter_motion_id=213,hunter_action_frame=38,
                  n=1,damage=149,last_hit_action=h),row(.7,n=1,damage=149)]
        rows[0].update(dispatch="sent",intent={"action":"attack"})
        rows[2].update(dispatch="sent",intent={"action":"attack"})
        swings=audit(rows)["swings"]
        self.assertEqual(len(swings),1)
        self.assertEqual((swings[0]["damage"],swings[0]["request"]),(149,0))

    def test_interruption_gap_and_incompatible_damage(self):
        a=row(.1,hunter_action_name="app.Wp00Action.cVerticalSlash")
        for end in (row(.3,foreground=False),row(1),
                    row(.2,n=1,damage=300,last_hit_action="app.Wp00Action.cTackle"),
                    row(.2,n=2,damage=200,last_hit_action="app.Wp00Action.cVerticalSlash")):
            self.assertEqual(audit([row(0),a,end])["swings"][0]["result"],"unknown")
        self.assertEqual(audit([row(0),a,row(.2)])["swings"][0]["result"],"empty")

    def test_damage_on_transition_belongs_only_to_matching_action(self):
        a,b="app.Wp00Action.cSpiritVerticalSlash","app.Wp00Action.cSpiritVerticalSlash2"
        s=audit([row(0),row(.1,hunter_action_name=a),row(.2,hunter_action_name=b,n=1,damage=21,
                last_hit_action=a),row(.3,n=1,damage=21)])["swings"]
        self.assertEqual([w["result"] for w in s],["hit","empty"])
