"""Kinematic observations only. No game or Windows interaction."""
import unittest

from calibration.wing_intercepts import episode_rows, first_entry, collision_cloud, source


def sample(n, t, m, bank, clip, frame, actor="rey"):
    return dict(line=n, elapsed=t, observed_at=t, session="one", boot="launch",
                foreground=True, phase="hunt",
                obs=dict(action_name="app.Em0156_00Action."+m, target_id=23, quest_id=450,
                         target_legendary=2, target_found=True, target_unique_index=3,
                         target_object_address=actor, target_profile="rey_dau", weapon_type=0,
                         playing=True, mounted=False, action_frame=frame,
                         motion_bank_id=bank, motion_id=clip))


class WingTests(unittest.TestCase):
    def test_no_slam_as_glide(self):
        self.assertEqual(source("cToSlashLeftDoubleSecond",180),"return")
        self.assertIsNone(source("cToSlashLeftDoubleSecond",179))
        self.assertIsNone(source("cBladeSwingFly",183))
        self.assertIsNone(source("cBladeSlam",315))

    def test_takeoff_and_approach_are_one(self):
        a="cBladeGlideFromGroundToGround"
        b="cToBladeGlideFromGroundToGroundAttack"
        rows=[sample(1,1,a,50,213,4),sample(2,1.16,a,50,215,3),
              sample(3,1.3,b,2,167,1),sample(4,1.5,b,2,27,4),
              sample(5,1.7,b,2,27,19,actor="different")]
        only,=episode_rows(rows)
        self.assertEqual(len(only["rows"]),4)
        self.assertEqual((only["sign"],only["request"]),(-1,7))
        rows[1]["foreground"]=False
        self.assertEqual(len(next(episode_rows(rows))["rows"]),1)

    def test_probe_only_real_matching_shapes(self):
        m="cSlashRightDouble"
        rows=[sample(1,1,m,50,180,4)]
        for i in range(1,5):
            t=1+.15*i
            row=sample(i+1,t,m,2,87,44+10*i)
            shape=[4-i,1.,0.,4-i,1.,0.,.5,2,16,11,1,3]
            row["obs"].update(body_attack_set=2,hit_volumes=dict(at=t,shapes=[shape]))
            rows.append(row)
        episode=next(episode_rows(rows))
        cloud=collision_cloud(episode)
        self.assertEqual(len(cloud),4)
        close,away=first_entry(cloud,[(0,0,0),(0,3,0)])
        self.assertAlmostEqual(close,1.45)
        self.assertIsNone(away)
        rows[1]["obs"]["hit_volumes"]["shapes"][0][10]=2
        rows[2]["obs"]["hit_volumes"]["preview"]=True
        self.assertEqual(collision_cloud(episode),[])

    def test_second_wing_is_not_first(self):
        rows=[sample(1,1,"cSlashRightDouble",50,180,5),
              sample(2,1.25,"cSlashRightDouble",2,87,8),
              sample(3,1.4,"cToSlashRightDoubleSecond",50,179,3)]
        first,second=episode_rows(rows)
        self.assertEqual([first["sign"],second["sign"]],[-1,1])
