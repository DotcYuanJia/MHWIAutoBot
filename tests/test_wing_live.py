import unittest
from calibration.wing_live import audit,health_drop,summary


def row(t, move="cBladeGlideFromGroundToGround", h="cMove"):
    return dict(line=int(t*100),session="a",boot="one",observed_at=t,elapsed=t,foreground=True,
                phase="hunt",input_backend="gamepad",quest={"asset_id":"600100"},
                obs=dict(quest_id=450,playing=True,target_found=True,target_legendary=2,
                         target_id=23,target_profile="rey_dau",target_unique_index=3,
                         target_object_address="monster",mounted=False,weapon_type=0,
                         hunter_action_name="app.Wp00Action."+h,action_name="app.Em0156_00Action."+move,
                         motion_bank_id=50,motion_id=213,health=125,max_health=150,hit_count=4))


def setup():
    a=row(1.)
    a.update(dispatch="sent",intent=dict(action="offset",duration=1.,wing_offset=True),
             gamepad=dict(order=77,sequence=[dict(buttons=["B","Y"],rt=0,lt=255)]))
    a["obs"].update(wing_plan=dict(mode="jump",side=-1,set=7,left=1.8))
    b=row(1.10,h="cParryCharge")
    b["xinput_receipts"]=[dict(order=77,step=0)]
    c=row(1.35,h="cParrySlash")
    d=row(1.55,"cDamageParryFly","cParrySlashHitL")
    dmg=dict(index=5,at=1.51,uid=3,action="app.Wp00Action.cParrySlash",
             direct_hunter=True,damage=179.5,joint_a="R_IndexW1")
    d["obs"].update(hit_count=5,hit_parts=[dmg],parry_success=True,parry_target_address="monster")
    e=row(1.92,"cDamageParryFly","cCloseSlash")
    follow=dict(dmg,index=6,at=1.9,action="app.Wp00Action.cCloseSlash",damage=500.5)
    e["obs"].update(hit_count=6,hit_parts=[dmg,follow])
    return [a,b,c,d,e]


class LiveTests(unittest.TestCase):
    def test_aerial_proof_and_hit_deduplication(self):
        case,=audit(setup())
        self.assertTrue(case["echo"])
        self.assertEqual(summary(case)["stagger"],1)
        self.assertEqual(case["cut"],179.5)
        self.assertEqual(case["cross"],500.5)

    def test_different_actor_gap_or_lost_focus(self):
        for op in ("id","focus","gap"):
            rows=setup()
            if op=="id":
                rows[3]["obs"]["target_object_address"]="other"
            if op=="focus":
                rows[3]["foreground"]=False
            if op=="gap":
                rows[3]["observed_at"]=1.91
            x,=audit(rows)
            self.assertFalse(x["cross"] or x["stagger"] or x["cut"])

    def test_reaction_is_not_enemy_stagger(self):
        rows=setup()
        rows[3]["obs"].update(parry_success=False,parry_target_address=None,
                              hunter_action_name="app.Wp00Action.cParrySlashHitM")
        rows[1]["xinput_receipts"][0]["order"]=78
        x,=audit(rows)
        self.assertEqual(summary(x)["reaction"],1)
        self.assertFalse(summary(x)["stagger"] or x["cross"] or x["echo"])

    def test_meal_loss_and_hurt(self):
        before={"max_health":150,"health":120}
        self.assertEqual(health_drop(before,{"max_health":100,"health":100}),0)
        self.assertEqual(health_drop(before,{"max_health":100,"health":84}),16)
        self.assertEqual(health_drop(before,{"max_health":150,"health":0}),120)
