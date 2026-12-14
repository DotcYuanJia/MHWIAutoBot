import unittest

from calibration.air_rail_review import shots, summarize, takeoff, timing


def frame(t, f, bank=50, clip=169):
    return {"elapsed":t, "line":round(100*t), "observed_at":t+20, "foreground":True, "session":"test", "phase":"hunt",
            "obs":{"quest_id":450,"target_legendary":2,"target_found":True,"playing":True,
                   "target_id":23,"target_unique_index":1,"target_object_address":"a",
                   "motion_bank_id":bank,"motion_id":clip,"action_frame":f,
                   "action_name":"app.Em0156_00Action.cToRailgunFly","hunter_action_name":"cRun",
                   "target_position":{"x":3,"y":14,"z":4},"player_position":{"x":0,"y":1,"z":0},
                   "head_position":{"x":1,"y":10,"z":0},"health":100,"max_health":150}}


def trace():
    rows=[frame(.1,85),frame(.24,95),frame(.45,109),frame(.72,125),
          frame(1.10,150),frame(1.47,173),frame(1.64,10,2,60),frame(1.81,2,2,64),
          frame(2.2,25,2,64),frame(2.5,45,2,64),frame(2.74,61,2,64),frame(3.,77,2,64)]
    rows[2]["obs"].update(beam_uid=1,beam_events=[{"family":"fan","id":1,"stage":"fire","at":20.42}])
    rows[3]["obs"].update(health=90, max_health=90)
    rows[4]["obs"].update(health=72, max_health=90)
    rows[5].update(dispatch="rejected",intent={"action":"charge"})
    rows[5]["obs"].update(air_rail={"control":True,"choice":"precharge"})
    rows[-1]["obs"]["action_name"]="cTurn"
    return rows


class AirReportTests(unittest.TestCase):
    def test_takeoff_preserves_unconfirmed_and_omits_unrelated_actions(self):
        r=trace()[:4]
        for a in r:
            a["obs"].update(action_name="cRailgunShortRange",motion_bank_id=2,motion_id=364)
        self.assertIsNone(timing(r))
        r[0]["obs"]["rail_escape"]={"response":"await_guard"}
        r[1].update(dispatch="rejected",intent={"action":"guard"})
        self.assertEqual(timing(r),"未回读指令")
        r[1]["dispatch"]="sent"
        self.assertEqual(timing(r),"未回读接触")
        r[1]["obs"]["target_object_address"]="other"
        self.assertEqual(timing(next(takeoff(r))),"未回读指令")

    def test_launch_clock_and_hit_dedup(self):
        rows=trace()
        e={"at":22.13,"index":8,"uid":1,"damage":118,"action":"cSpiritSideSlash","direct_hunter":True}
        for r in rows[-4:-1]:
            r["obs"].update(hunter_action_name="cSpiritSideSlash",
                            hit_parts=[e,dict(e,index=12,uid=4),dict(e,index=13,direct_hunter=False)])
        (group,done),=shots(rows)
        x=summarize(group,done)
        self.assertTrue(x["ended"] and x["land"] and x["measured"])
        self.assertEqual((x["body"],x["landing"],x["loss"]),(5,1,18))
        self.assertAlmostEqual(x["first"],1.71)
        self.assertEqual(x["damage"],118)
        self.assertTrue(x["leaphit"] and x["leap"])
        self.assertFalse(x["pierce_hit"] or x["focus"] or x["piercing"])
        self.assertFalse(x["precharge"])

    def test_pierce_request_animation_and_damage_are_independent(self):
        group, done = next(shots(trace()))
        group[5].update(dispatch="sent", intent={"action":"focus_strike"})
        self.assertTrue(summarize(group,done)["focus"])
        self.assertFalse(summarize(group,done)["piercing"])
        hit = dict(at=22.13,index=8,uid=1,damage=91,action="cPenetrateSlashHigh",direct_hunter=True)
        group[-3]["obs"].update(hunter_action_name="app.Wp00Action.cPenetrateSlashHigh",hit_parts=[hit])
        x=summarize(group,done)
        self.assertTrue(x["piercing"] and x["pierce_hit"])
        self.assertFalse(x["leap"] or x["leaphit"])
        hit["direct_hunter"]=False
        self.assertFalse(summarize(group,done)["pierce_hit"])

    def test_stale_or_different_owner(self):
        r=trace()
        r[2]["obs"]["beam_uid"]=2
        self.assertFalse(summarize(*next(shots(r)))["measured"])
        r[2]["obs"]["beam_uid"]=1
        r[2]["obs"]["beam_events"][0]["at"]=18.
        self.assertFalse(summarize(*next(shots(r)))["measured"])

    def test_hit_triggers_stagger_on_next_observation(self):
        rows=trace()
        rows[-1]["observed_at"]=rows[-2]["observed_at"]+.06
        rows[-2]["obs"].update(hit_count=7,hunter_action_name="cVerticalSlash")
        e=dict(index=8,uid=1,direct_hunter=True,damage=442.3,action="cVerticalSlash",at=22.79)
        rows[-1]["obs"].update(action_name="cDamageMax",hit_count=8,hit_parts=[e])
        self.assertEqual(summarize(*next(shots(rows)))["damage"],442.3)
        for change in ({"index":7},{"direct_hunter":False},{"action":"cTackle"},{"uid":2}):
            rows[-1]["obs"]["hit_parts"]=[dict(e,**change)]
            self.assertFalse(summarize(*next(shots(rows)))["hits"])

    def test_gap_or_lost_control(self):
        for key in ("focus","owner","gap","eof"):
            rows=trace()
            if key=="focus": rows[-1]["foreground"]=False
            if key=="owner": rows[-1]["obs"]["target_object_address"]="other"
            if key=="gap": rows[-1]["observed_at"]+=1.
            if key=="eof": rows.pop()
            self.assertFalse(summarize(*next(shots(rows)))["ended"],key)

    def test_aim_only_and_non_flight(self):
        self.assertIsNone(summarize(*next(shots(trace()[:2]))))
        ground=trace()
        for r in ground:r["obs"]["action_name"]="cToRailgunAttack"
        self.assertFalse(list(shots(ground)))
