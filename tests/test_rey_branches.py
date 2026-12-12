import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
import json
from calibration import rey_branches as fit
from calibration import rey_cursors as cur
from calibration import exchange_review as metrics


def row(line, name, frame, *, bank=50, motion=247, arg=123, branch=1, table=60, pos=8, **overrides):
    now=10+line*.1
    action="app.Em0156_00Action."+name
    o=dict(quest_id=450,target_id=23,target_profile="rey_dau",target_legendary=2,weapon_type=0,
           target_found=True,target_unique_index=3,target_object_address="x",health=110,target_hp=35000,
           playing=True,action_name=action,motion_id=motion,motion_bank_id=bank,action_frame=frame,
           distance=16,player_position={"x":0,"z":0},target_position={"x":0,"z":13,"y":9},
           hunter_action_name="app.Wp00Action.cMove",enemy_intent=dict(current_index=arg,current_category=0,sample_at=now),
           rey_ai=dict(at=now,move=action,arg_index=arg,arg_category=0,branch=branch,state=2,interrupt=-1,table_id=1,
                       main=dict(runtime=342003122,index=table,row=pos)))
    o.update(overrides)
    return dict(line=line,phase="hunt",foreground=True,elapsed=now,observed_at=now,obs=o,
                session="s",boot="b",detail="test")


def export(rows):
    folder=TemporaryDirectory()
    p=Path(folder.name)/"test-abc111.jsonl"
    p.write_text("".join(json.dumps(r)+"\n" for r in rows),encoding="utf8")
    return folder,p


class TestBranches(unittest.TestCase):
    def test_anchor_and_repeat(self):
        rows=[row(1,"cRailgunMiddle",103),row(2,"cRailgunMiddle",111),row(3,"cRailgunMiddle",172),
              row(4,"cRailgunMiddle",4,pos=12),row(5,"cRailgunMiddle",119,pos=12),
              row(6,"cBladeSlam",5,arg=113,motion=315)]
        tmp,p=export(rows)
        with tmp:
            output=list(fit.observations(fit.frames(p)))
            self.assertEqual([r[1]for r in output],["middle","slam"])
            self.assertEqual(output[1][0]["prev"],"middle")
            self.assertEqual(output[0][0]["distance"],13)
            self.assertAlmostEqual(output[0][2],.2)
        self.assertEqual([r['line'] for r in cur.spans(rows)],[1,4,6])

    def test_gap_stale_owner_and_focus(self):
        for k in ("focus","instance","gap","terminal"):
            a,b,c=row(1,"cRailgunMiddle",112),row(2,"cRailgunMiddle",137),row(3,"cStungun",0,arg=14)
            if k=="focus":b["foreground"]=False
            if k=="instance":b["obs"]["target_object_address"]="another"
            if k=="terminal":b["obs"]["target_hp"]=0
            if k=="gap":c["observed_at"]+=1
            tmp,p=export([a,b,c])
            with tmp:
                self.assertFalse(list(fit.observations(fit.frames(p))))
                self.assertFalse(cur.review(p,{})["edges"])

    def test_earlier_attack_is_a_feature_not_future_information(self):
        samples=[]
        for i in range(48):
            first=i<24
            samples.append((dict(k='hook',source=str(i%3),prev='roar' if first else 'hook',
                                 rage=None,player=None,distance=5,angle=None),'hook' if first else 'dash',.6))
        tree=fit.learn(samples)['hook']
        self.assertEqual(tree['key'],'prev')
        self.assertEqual(fit.predict(tree,dict(prev="roar"))["next"],"hook")
        self.assertEqual(fit.predict(tree,dict(prev="hook"))["next"],"dash")
        self.assertIs(fit.predict(tree,dict(prev="?")),tree)
        for sample in samples:sample[0]["source"]="only"
        self.assertNotIn("key",fit.learn(samples)["hook"])

    def test_interrupt_and_mismatched_action(self):
        r=row(10,"cRailgunMiddle",10);o=r["obs"]
        self.assertEqual(cur.identify(o,11).row,8)
        self.assertIsNone(cur.identify(o,11.3))
        o['rey_ai']['interrupt']=2
        self.assertIsNone(cur.identify(o,11))
        o['rey_ai']['interrupt']=-1
        o['enemy_intent']['current_index']=101
        self.assertIsNone(cur.identify(o,11))

    def test_conditioned_hint_cannot_jump_over_damage(self):
        rows=[row(1,"cRailgunMiddle",112,rey_selection={"next":"middle"}),
              row(2,"cDamageMax",0,rey_ai=None),row(3,"cRailgunMiddle",0)]
        tmp,p=export(rows)
        with tmp:
            data=cur.review(p,{})
            self.assertEqual(data["hits"]["middle"]["ok"],0)
            self.assertEqual(data["hints"][0][3],"cDamageMax")

    def test_pulse_reports_are_deduplicated(self):
        signal=dict(at=10.09,source="prior",correct=True,covered=True,reliable=True,**{"from":"hook"})
        rows=[row(1,"cHook",11,rey_readback=signal),row(2,"cHook",21,rey_readback=signal)]
        checks,_,_,_=metrics.readback(rows)
        self.assertEqual(checks["reliable"]["n"],1)
        self.assertEqual(checks["all"]["first"],1)

    def test_reaction_reset_after_gap(self):
        tech=dict(just_guard_action=True,hunter_action_name="app.Wp00Action.cGuardReaction_Tech",distance=6)
        rows=[row(1,"cRoar",117,hit_count=0,hit_damage=0),
              row(2,"cRoar",126,hit_count=0,hit_damage=0,**tech),
              row(3,"cRoar",133,hit_count=0,hit_damage=0,**tech),
              row(4,"cRoar",144,hit_count=1,hit_damage=220)]
        counts,*_=metrics.events(rows)
        self.assertEqual((counts["tech_close"],counts["reply"]),(1,1))
        rows[-1]["observed_at"]+=.7
        self.assertEqual(metrics.events(rows)[0]["reply"],0)


if __name__=="__main__":unittest.main()
