import unittest

from calibration.interaction_review import in_range, summarize


class InteractionReview(unittest.TestCase):
    def row(self,t,move="cMove",action=None,**changes):
        obs=dict(quest_id=609,quest_asset_id="650002",selected_mission_id=609,target_id=23,
                 target_legendary=2,playing=True,target_found=True,target_unique_index=4,
                 target_object_address="monster A",aim_candidate_uid=4,aim_decision={"ready":True},
                 aim_age=.03,move_action_enabled=True,hunter_action_name=move,health=110,
                 hunter_motion_bank_id=20,hunter_motion_id=129,hunter_action_frame=12)
        obs.update(changes)
        return dict(obs=obs,session="A",boot=1,line=int(t*10),observed_at=t,phase="hunt",
                    foreground=True,dispatch="sent" if action else None,intent={"action":action})

    def test_first_safe_chance(self):
        rows=[self.row(1,"cGuardReaction_Tech",just_guard_action=True,body_attack_shapes=1),
              self.row(1.1,"cGuardReaction_Tech",just_guard_action=True),
              self.row(1.2,"cAttackToWalk",action="attack",offense={"resumed":"strafe"})]
        r=summarize(rows)
        self.assertEqual(r["counts"]["resume"],1)
        self.assertEqual(r["episodes"],[dict(at=1,line=10,kind="guard",ready=1.1,issued=1.2)])
        for change in ({"aim_age":None},{"aim_age":.43},{"aim_candidate_uid":5},{"ground_sensor_error":True}):
            self.assertFalse(in_range(self.row(1,**change)["obs"],"cMove"))

    def test_gap_and_target_change(self):
        for end in (self.row(1.5,action="charge"),
                    self.row(1.2,action="charge",target_object_address="monster B"),
                    self.row(1.2,action="charge",quest_asset_id="600100"),
                    {**self.row(1.2,action="charge"),"foreground":False}):
            result=summarize([self.row(1,"cGuardReaction_Tech",just_guard_action=True),end])
            self.assertIsNone(result["episodes"][0]["issued"])
            self.assertEqual(result["counts"]["time"],0)

    def test_offset_follow_requires_receipt(self):
        mark=dict(at=1,started=True,proof="hunter_success_and_target")
        rows=[self.row(1,action="offset"),
              self.row(1.2,"cParrySlashHitL",offset_response=mark,hunter_motion_id=482),
              self.row(1.4,"cCloseMove","attack",offset_response={**mark,"state":"follow_requested"},
                       aim_decision=None,hunter_motion_id=482,hunter_action_frame=85,
                       facing_bearing_deg=9,aim_distance=3)]
        r=summarize(rows)
        self.assertTrue(r["offsets"][0]["confirmed"])
        self.assertFalse(r["offsets"][0]["follow"])
        self.assertEqual(r["episodes"][0]["ready"],1.4)
        self.assertEqual(r["episodes"][0]["issued"],1.4)
        rows.append(self.row(1.6,"cCloseSlash",offset_response={**mark,"state":"follow_observed"}))
        self.assertTrue(summarize(rows)["offsets"][0]["follow"])

    def test_stagger_uses_only_same_target_hunter_receipts(self):
        mark=dict(direct_hunter=True,at=1.3,index=4,uid=4,damage=650)
        parts=[mark,{**mark,"index":2,"uid":8},{**mark,"index":3,"direct_hunter":False}]
        monster=dict(action_name="cDamageCriticalHit",motion_bank_id=3,motion_id=79)
        rows=[self.row(1,**monster),self.row(1.1,action="dodge",**monster),
              self.row(1.2,action="charge",**monster),self.row(1.3,action="attack",**monster),
              self.row(1.4,action="attack",hit_parts=parts,**monster),
              self.row(1.6,hit_parts=parts,**monster),self.row(1.7)]
        rows[1]["intent"]["close_route"]="pierce_roll"
        rows[2]["intent"]["sustain"]=True
        rows[3]["dispatch"]="rejected"
        r=summarize(rows)
        self.assertEqual(r["counts"]["attack"],1)
        self.assertEqual(r["counts"]["damage"],650)
        gap,=r["windows"]
        self.assertAlmostEqual(gap["cancel"],.1)
        self.assertAlmostEqual(gap["issued"],.4)
        self.assertAlmostEqual(gap["impact"],.3)
        self.assertEqual(gap["damage"],650)
