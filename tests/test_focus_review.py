import unittest
from calibration.focus_review import measure
from calibration.guard_clock import ACTIVE_TRACKS, complete_tracks


def frame(line, t, h="cTackle", action=None, **fields):
    o = dict(quest_id=450, target_id=23, target_legendary=2, target_found=True, playing=True,
             target_unique_index=1, target_object_address="boss", hunter_action_name=h,
             aim_kind="active_head", aim_age=.05, aim_reachable=True, focus_active=True, aim_candidate_uid=1,
             gs_tracks=dict(slot=0,slots=3,focus_strike=dict(index=54, source="bits", pre=True)))
    o.update(fields)
    return dict(line=line, observed_at=t, phase="hunt", foreground=True, session="solo", obs=o,
                intent=dict(action=action,leap=action=="secondary"),dispatch="sent")


class FocusReview(unittest.TestCase):
    def test_active_layer_does_not_require_a_retired_input(self):
        tracks = {name:dict(source="bits") for name in ACTIVE_TRACKS}
        tracks.update(slot=0,slots=3)
        self.assertNotIn("leap",tracks)
        self.assertTrue(complete_tracks(tracks))
        tracks.pop("focus_strike")
        self.assertFalse(complete_tracks(tracks))
        tracks["focus_strike_bits"]=dict(source="bits")
        self.assertTrue(complete_tracks(tracks))
        tracks["slot"]=1
        self.assertFalse(complete_tracks(tracks))

    def test_critical_after_multiple_hits_is_paired_without_extending_across_actions(self):
        hit=dict(uid=1,index=8,at=1.25,damage=70,action="cPenetrateSlashHigh",direct_hunter=True)
        h="cPenetrateSlashHighHitWeakGround"
        data=[frame(1,1,action="focus_strike"),frame(2,1.22,"cPenetrateSlashHigh"),
              frame(3,1.3,h,hit_parts=[hit],action_name="cDamagePrePointHit")]
        for i in range(4,9):
            data.append(frame(i,1.3+(i-3)*.30,h,action_name="cDamagePrePointHit"))
        data.append(frame(9,2.87,h,action_name="cDamageCriticalHit",weak_damage_action=True))
        self.assertEqual(measure(data)["count"]["critical"],1)
        data[6]["obs"]["hunter_action_name"]="cMove"
        self.assertEqual(measure(data)["count"]["critical"],0)
        for r in data[2:]:
            r["obs"].update(action_name="cDamageCriticalHit",weak_damage_action=True,hunter_action_name=h)
        data[1]["obs"]["action_name"]="cDamageCriticalHit"
        self.assertEqual(measure(data)["count"]["critical"],0)

    def test_conflict_requires_matched_target_fresh_active_point_and_sent_input(self):
        rows=[frame(1,1,action="secondary"),frame(2,1.1,action="secondary",aim_age=.31),
              frame(3,1.2,action="secondary",aim_candidate_uid=5),
              frame(4,1.3,action="secondary",gs_tracks={}),frame(5,1.4,action="secondary")]
        rows[-1]["dispatch"]="rejected"
        audit=measure(rows)
        self.assertEqual(audit["conflicts"],[1])
        self.assertEqual(audit["count"]["sweep"],4)

    def test_starts_separate_from_receipts_and_weak_reaction(self):
        hit=dict(uid=1,index=9,at=1.3,damage=80,action="cPenetrateSlashHigh",direct_hunter=True)
        rows=[frame(1,1,action="focus_strike"),frame(2,1.22,"cPenetrateSlashHigh"),
              frame(3,1.33,"cPenetrateSlashHighHitWeakGround",action="focus_strike",hit_parts=[hit]),
              frame(4,1.52,"cPenetrateSlashHighHitWeakGround",hit_parts=[hit,dict(hit,index=10,uid=3),
                   dict(hit,index=11,direct_hunter=False),dict(hit,index=12,action="cSpiritSideSlash")])]
        rows[2]["intent"]["wound_finish"]=True
        result=measure(rows)
        c=result["count"]
        self.assertEqual([c[k] for k in ("requests","paired","finish","hits","weak_segments","damage")],
                         [1,1,1,1,1,80])
        self.assertAlmostEqual(result["events"][0]["delay"],.22)

    def test_never_pair_across_discontinuity_or_reused_identity(self):
        for next_frame in (frame(2,1.6,"cPenetrateSlashHigh"),
                           frame(2,1.2,"cPenetrateSlashHigh",target_object_address="other")):
            a=measure([frame(1,1,action="focus_strike"),next_frame])
            self.assertEqual(a["count"]["paired"],0)
            self.assertIsNone(a["events"][0]["delay"])

    def test_monster_ride_counts_ground_order_not_mounted_button(self):
        a=measure([frame(1,1,"cBattleRideMove","dodge"),frame(2,1.1,"cBattleRideMove","ride_weapon")])
        self.assertEqual(a["rides"],[1,2])
        self.assertEqual(a["count"]["ground"],1)
