from pathlib import Path
from unittest import TestCase
from calibration.compare_policy import compare, command, matrix, bridge_status
from calibration.progress_review import review, UNKNOWN
from calibration.series import independent
from tempfile import TemporaryDirectory
from types import SimpleNamespace


class MatchedReplay(TestCase):
    def test_ids_are_not_steering_changes(self):
        def row(yaw,n):
            return "attack","open","cMove",(("action","attack"),("draw_yaw",yaw),("request_id",n))
        self.assertEqual(command(row(1,3)),command(row(1,4)))
        self.assertEqual(compare({3:row(1,1)},{3:row(1,2)})["id"],1)
        self.assertEqual(compare({3:row(1,1)},{3:row(2,2)})["parameters"],1)
        with self.assertRaises(ValueError):
            compare({1:row(1,1)},{2:row(1,1)})
        def reader(path,root):
            return {1:row(1 if root.name!="new" else 2,4)},{}
        with TemporaryDirectory() as folder:
            path=Path(folder)/"a-abcdef.jsonl"
            path.write_text('{"session":"only"}')
            _,totals=matrix([path],[Path("old"), Path("split"), Path("new")],reader)
            clone=Path(folder)/"copy-123456.jsonl"
            clone.write_bytes(path.read_bytes())
            with self.assertRaises(ValueError):
                independent([path,clone])
        self.assertEqual(totals["parameters"],1)
        self.assertEqual(totals["split"],0)

    def test_legacy_ground_reader_gets_only_real_evidence(self):
        o=SimpleNamespace(ground_status=None,ground_diag=None)
        bridge_status(None,o,5)
        self.assertIsNone(o.ground_diag)
        o.ground_status={"spawn":True,"last_ready":4.8}
        bridge_status(None,o,5)
        self.assertIs(o.ground_diag,o.ground_status)


def sample(i, uid=1, phase="hunt", count=0, direct=None, **args):
    t=i*.25
    o=dict(quest_id=450,playing=True,target_id=23,target_found=True,health=150,
           target_unique_index=uid,target_object_address=f"owner{uid}",target_legendary=2,
           target_hp=5000-i,hit_tracking=True,hit_count=count,mounted=False,
           hunter_action_name="app.PlayerCommonAction.cIdle",distance=6)
    if direct is not None:
        o["hit_parts"]=[dict(at=t,uid=uid,index=count,direct_hunter=direct,damage=100,
                             attack_type="app.cAttackParamPl" if direct else "app.cAttackParamGimmick")]
    o.update(args)
    return dict(line=i+1,elapsed=t,observed_at=t,session="s",boot="b",phase=phase,foreground=True,obs=o)


class HunterProgress(TestCase):
    def test_stays_open_when_phase_or_target_changes(self):
        # 24 s labelled travel, then three aim changes. HP drifts every
        # tick and the 12 s callback belongs to a gimmick. One direct hit.
        r=[sample(i,phase="travel" if 0<i<=96 else "hunt",count=int(i>=48),
                  direct=False if i==48 else None,aim_kind=str(i//8)) for i in range(120)]
        r[70]=sample(70,uid=9,count=1)
        r.append(sample(120,count=2,direct=True))
        total,windows=review(r)
        self.assertEqual(len(windows),1)
        self.assertEqual(windows[0]["length"],30)
        self.assertEqual(windows[0]["mix"][UNKNOWN],.5)
        self.assertEqual(total["direct"],100)
        self.assertEqual(total["gimmick"],100)

    def test_deduplicates_and_does_not_splice_sessions(self):
        a,b=sample(0),sample(1,count=1,direct=True)
        c=sample(2,count=1,hit_parts=b["obs"]["hit_parts"])
        end=dict(sample(3,count=2,direct=True),boot="other")
        total,windows=review([a,b,c,end])
        self.assertEqual(total["count"],1)
        self.assertEqual(total["unknown"],0)
        self.assertEqual(len(windows),1)
        self.assertEqual(windows[0]["length"],.25)

    def test_no_progress_from_health_change_or_unobserved_hit(self):
        direct=sample(4,count=4,direct=True)
        total,windows=review([sample(0),sample(1,count=2),dict(sample(2,count=2),foreground=False),
                              sample(3,count=2),direct])
        self.assertEqual(total["count"],1)
        self.assertEqual(windows[0]["mix"][UNKNOWN],1)
