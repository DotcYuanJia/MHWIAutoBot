import json
from pathlib import Path
import tempfile
import unittest

from analyze_hunt import opening_and_wakes, opening_wake_lines, report


def sample(t, *, wake=None, first=None, uid=7, count=0, sneak=None, **extra):
    o = {"quest_id":450, "target_unique_index":uid, "hit_count":count}
    for field, value in (("wakeup",wake),("sleep_first_hit",first),("sneak_report",sneak)):
        if value is not None:
            o[field] = value
    return {"elapsed":t, "observed_at":t, "obs":o, "boot":"b", "session":"s", **extra}


def plan(at, baseline, **more):
    return {"at":at, "uid":7, "stable":at+1, "baseline":baseline, "requests":[],
            "confirmed":0, "consumed":0, **more}


def hit(index, at, **extra):
    return {"index":index, "at":at, "damage":123,
            "action":"app.Wp00Action.cSpiritVerticalSlash2", **extra}


class WakeReportTest(unittest.TestCase):
    def test_barrel_during_slash_does_not_count_as_direct_hit(self):
        proof = hit(3, 2, attack_type="app.cAttackParamGimmick", head_part=True, direct_hunter=False)
        _, wakes = opening_and_wakes([sample(2, wake=plan(0, 2), count=3, first=proof)])
        output = "\n".join(opening_wake_lines("run", None, wakes))
        self.assertIn("机关伤害", output)
        self.assertIn("受击部位为头部", output)
        self.assertNotIn("猎人直接命中", output)

    def test_original_format_silent_and_opening_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"example.jsonl"
            p.write_text(json.dumps(sample(0))+"\n", encoding="utf-8")
            self.assertNotIn("眠爆", report([p],90,lang="zh-CN"))
            self.assertNotIn("开局潜袭", report([p],90,lang="zh-CN"))
            p.write_text(json.dumps(sample(1,sneak={"state":"monster_engaged","attempts":0}))+"\n",
                         encoding="utf-8")
            output=report([p],90,lang="zh-CN")
            self.assertIn("开局潜袭请求 0 次", output)
            self.assertNotIn("眠爆", output)

    def test_opening_request_dispatch_and_contact_are_separate(self):
        s={"attempts":1,"uid":7,"at":2}
        rows=[sample(2,sneak=s,intent={"action":"sneak_attack"},dispatch="rejected"),
              sample(2.1,sneak=dict(s,executed=True))]
        opening,wakes=opening_and_wakes(rows)
        output="\n".join(opening_wake_lines("run",opening,wakes))
        self.assertIn("派发未确认", output)
        self.assertIn("已回读潜袭动作", output)
        self.assertFalse(opening["hit"])
        rows[0]["dispatch"]="sent"
        rows.append(sample(2.5,sneak=dict(s,executed=True,hit_confirmed=True,damage=187)))
        opening,_=opening_and_wakes(rows)
        self.assertTrue(opening["sent"] and opening["hit"])
        self.assertEqual(opening["damage"],187)

    def test_count_consumption_and_distinct_uids_without_summing_snapshots(self):
        r=plan(0,8,started=2,stage="heavy",
               requests=[{"kind":"mega_barrel_bomb","consumed":True,"uid":11},
                         {"kind":"large_barrel_bomb","consumed":True}],consumed=2,confirmed=1)
        first=hit(9,4,head_error=0.01)
        rows=[sample(3,wake=r,count=8),sample(4,wake=r,count=10,first=first),
              sample(5,count=10,first=first)]
        _,wakes=opening_and_wakes(rows)
        result=wakes[0]
        self.assertEqual((result["requests"],result["consumed"],result["uids"]),(2,2,{11}))
        self.assertTrue(result["heavy"])
        self.assertEqual(result["first"]["index"],9)
        output="\n".join(opening_wake_lines("run",None,wakes))
        self.assertIn("头部关节未核实",output)
        self.assertIn("无法区分剑击与爆炸",output)

    def test_retained_hit_accepted_only_for_correct_sleep_and_target(self):
        r1=plan(0,5)
        r2=plan(8,6,started=12)
        old=hit(6,3,head_joint=True)
        rows=[sample(2,wake=r1,count=5),sample(3,first=old,count=6),
              sample(8.5,wake={"at":8,"uid":7},first=old,count=6),
              sample(10,wake=r2,first=old,count=6),sample(11,wake=r2,first=hit(8,10),count=8),
              sample(12,wake=r2,first=hit(7,7),count=8),
              sample(13,first=hit(7,12),count=8,uid=9)]
        _,wakes=opening_and_wakes(rows)
        self.assertEqual(len(wakes),2)
        self.assertEqual(wakes[0]["first"],old)
        self.assertIsNone(wakes[1]["first"])
        output="\n".join(opening_wake_lines("run",None,wakes))
        self.assertEqual(output.count("受击关节匹配 Head"),1)

    def test_other_action_can_be_first_even_if_heavy_seen_later(self):
        r=plan(0,2,started=1.2)
        earlier=hit(3,2,action="app.Wp00Action.cStrongVerticalSlash")
        _,wakes=opening_and_wakes([sample(2,wake=r,count=3,first=earlier),
            sample(3,wake=dict(r,stage="heavy"),count=4,first=hit(4,3,head_joint=True))])
        self.assertEqual(wakes[0]["first"],earlier)
        self.assertTrue(wakes[0]["heavy"])


if __name__ == "__main__":
    unittest.main()
