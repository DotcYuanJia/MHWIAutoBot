import json
from pathlib import Path
import tempfile
import unittest

from analyze_hunt import execution_review, king_hunt_metrics, king_hunt_lines, report


def frame(t, hp=100, hits=2, damage=90, fg=True, uid=4, **fields):
    sample={"playing":True,"quest_id":450,"target_found":True,"target_unique_index":uid,
            "target_hp":1000,"in_combat":True,"distance":15,"health":hp,"max_health":150,
            "hit_count":hits,"hit_damage":damage,"hit_tracking":True,
            "hunter_action_name":"app.PlayerCommonAction.cIdle","action_name":"app.Em0156_00Action.cRailgun"}
    sample.update(fields)
    return {"elapsed":t,"foreground":fg,"session":"a","boot":"boot","phase":"hunt",
            "quest":{"asset_id":"600100","mission_id":450},"obs":sample}


class KingReportTest(unittest.TestCase):
    def test_default_summary_reads_legacy_titles_and_checks_result_identity(self):
        rows = [frame(1), frame(1.2, hits=3, damage=190)]
        for row in rows:
            row["quest"] = dict(asset_id="650002", mission_id=609, title="沙之古城的睥睨者")
            row["obs"].update(quest_id=609, quest_asset_id="650002", selected_mission_id=609,
                              target_id=23, target_legendary=2)
        rows.append(dict(phase="unconfirmed", elapsed=3, outcome="success",
                         result_info=dict(mission_id=609, end_type=2, clear_time_ms=1471790)))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "event.jsonl"

            def summary():
                path.write_text("\n".join(map(json.dumps, rows)), encoding="utf-8")
                return report([path], 90)

            text = summary()
            self.assertIn("Ruler of the Desert Kingdom", text)
            self.assertIn("reward collection unconfirmed", text)
            self.assertIn("24:31.79", text)
            self.assertIn("| Full trace | 1 | 100.0 |", text)
            self.assertNotRegex(text, r"[\u3400-\u9fff]")
            rows[-1]["result_info"]["mission_id"] = 450
            self.assertIn("Clear unconfirmed", summary())
            self.assertNotIn("24:31.79", summary())
            rows[-1]["trial_stop"] = "contact budget reached"
            self.assertIn("Trial stopped", summary())

    def test_shortcut_switch_dispatch_and_effect_are_distinct(self):
        rows=[frame(1),frame(1.2),frame(1.5),frame(1.7)]
        rows[0].update(intent={"action":"radial_page"},dispatch="sent")
        rows[1].update(intent={"action":"radial_use"},dispatch="sent",
                       item_request=dict(name="max_potion",primary="strafe",path="gamepad_radial",
                                         accepted=True,at=1.2))
        rows[2].update(last_item=dict(name="max_potion",used="mega_potion",at=1.2,verified=True))
        rows[3].update(intent={"action":"radial_use"},dispatch="rejected",
                       item_request=dict(name="lifepowder",primary="strafe",path="gamepad_radial",
                                         accepted=True,at=1.7))
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"wheel.jsonl"
            path.write_text("\n".join(map(json.dumps,rows)),encoding="utf-8")
            text=report([path],90,lang="zh-CN")
            self.assertIn("轮盘换页 1 次，使用输入 1 次",text)
            self.assertIn("轮盘已派发 | 已生效（回复药 G）",text)
            self.assertIn("轮盘未派发 | 未确认",text)

    def test_ten_star_offset_results_are_distinct_and_deduplicated(self):
        def row(t,action=None,**response):
            r=frame(t,quest_asset_id="650002",quest_id=912345,selected_mission_id=912345,
                    target_id=23,target_legendary=2,offset_response=response)
            r["quest"]={"asset_id":"650002","mission_id":912345}
            if action:
                r.update(dispatch="sent",intent={"action":action,"offset_follow":action=="attack"})
            return r
        proof=dict(at=1,started=True,proof="hunter_success_and_target")
        rows=[row(1,"offset"),row(1.1,at=1,started=True),row(2,"attack",**proof),
              row(2.1,state="follow_observed",**proof),row(2.2,state="follow_observed",**proof),
              row(4,"offset"),row(4.2,at=4,started=True),row(7,"offset")]
        bad=row(8,"offset")
        bad["obs"]["selected_mission_id"]=450
        lines,_=execution_review(rows+[bad])
        self.assertIn("上捞派发 3 次，观察到起手 2 次，有成功证据 1 次。追击派发 1 次，追击动作回读 1 次","".join(lines))

    def test_baseline_and_hp_threshold_are_independent_of_monster_health(self):
        rows=[frame(0,125,13,1800),frame(.35,115,14,1940,target_hp=550,
                 hunter_action_name="app.PlayerCommonAction.cDamageEarStartS"),
              frame(1,106,14,1940,target_hp=200)]
        s=king_hunt_metrics(rows)["full"]
        self.assertEqual((s["hits"],s["damage"],s["drops"],s["hp_lost"]),(1,140,1,10))
        self.assertEqual(s["baseline"],{"at":0,"count":13,"damage":1800})
        self.assertAlmostEqual(s["coverage"],1)
        self.assertAlmostEqual(s["stun_time"],.65)
        self.assertAlmostEqual(s["ear_time"],.65)
        self.assertEqual(s["largest"]["at"],.35)

    def test_gaps_focus_tracking_uid_and_resets(self):
        rows=[frame(0),frame(.6501,70,3,160),frame(.8,50,4,200,fg=False),
              frame(1,30,5,250),frame(1.1,20,6,300,uid=7),frame(1.2,15,6,300,uid=7,hit_tracking=False),
              frame(1.3,14,7,350,uid=7),frame(1.4,13,0,0,uid=7),frame(1.5,12,1,25,uid=7)]
        s=king_hunt_metrics(rows)["full"]
        self.assertEqual((s["hits"],s["damage"],s["drops"],s["counter_resets"]),(1,25,0,1))
        self.assertAlmostEqual(s["coverage"],.4)
        self.assertAlmostEqual(s["callback_time"],.1)

    def test_opening_uses_foreground_contact_and_does_not_cross_end_cut(self):
        rows=[frame(5,in_combat=False,distance=200),frame(8,fg=False), frame(10,110,1,40),
              frame(10.3,90,2,240),frame(99.8,100,5,400),frame(100.2,50,6,650),
              frame(100.5,50,7,700,target_hp=0),frame(105,10,10,1200)]
        metrics=king_hunt_metrics(rows)
        f=metrics["first90"]
        self.assertEqual((f["start"],f["end"],f["hits"],f["damage"],f["hp_lost"]),(10,100,1,200,20))
        s=metrics["full"]
        self.assertEqual((s["start"],s["end"],s["damage"],s["hp_lost"]),(5,100.5,500,70))

    def test_unknowns_and_mission_filter(self):
        rows=[frame(0),frame(.2)]
        for r in rows:
            r["obs"].pop("health");r["obs"].pop("hunter_action_name")
            r["obs"].pop("hit_tracking");r["obs"].pop("hit_count")
        metrics=king_hunt_metrics(rows)
        text="\n".join(king_hunt_lines("run",metrics))
        for term in ("无可比回调","无动作读数","体力不可比"):
            self.assertIn(term,text)
        for r in rows:
            r["quest"]={"mission_id":580};r["obs"]["quest_id"]=580
        self.assertIsNone(king_hunt_metrics(rows))
        for r in rows:
            r["quest"]={"asset_id":"620011","mission_id":450};r["obs"]["quest_id"]=450
        self.assertIsNone(king_hunt_metrics(rows))

    def test_legacy_signature_and_drop_context(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"run.jsonl"
            rows=[frame(1),frame(1.3,60,max_health=100,action_name="app.Em0156_00Action.cBladeSlam")]
            for r in rows: del r["quest"]  # legacy ordinary mission ID still identifies this trial
            p.write_text("\n".join(map(json.dumps,rows)),encoding="utf-8")
            text=report([p],90,lang="zh-CN")
            self.assertIn("cRailgun → cBladeSlam",text)
            self.assertIn("体力上限也下降",text)
            self.assertIn("基线",text)
            self.assertIn("0.65 秒",text)


if __name__=="__main__":
    unittest.main()
