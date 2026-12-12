import os
from collections import Counter
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import shutil
import struct
import sys
import unittest
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from calibration.native import rey_body_geometry as geom


GAME = Path(os.getenv("MH_WILDS_GAME_DIR", "missing-game"))
TOOLS = Path(os.getenv("REWILD_TOOLS_DIR", "missing-tools"))
SCHEMA = TOOLS / "tools/meta/rszmhwilds.json"
INDEX = geom.HERE / "rey_body_geometry.json"
MOTIONS = geom.HERE / "rey_motion.json"


class ReyBodyGeometryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not INDEX.is_file() or not MOTIONS.is_file():
            raise unittest.SkipTest("Requires locally generated Rey geometry and motion indexes")
        cls.data = json.loads(INDEX.read_bytes())
        cls.motions = json.loads(MOTIONS.read_bytes())["motions"]

    def test_all_records_and_joint_hashes(self):
        groups = self.data["groups"]
        self.assertEqual(len(groups), 14)
        self.assertEqual(sum(len(g["primary"]) for g in groups.values()), 244)
        shapes = [s for g in groups.values() for s in g["primary"] + g["extra"]]
        self.assertEqual(Counter(s["kind"] for s in shapes),
                         {"sphere": 1, "capsule": 297, "continuous_capsule": 4})
        self.assertEqual(sum(s["dual_joint"] for s in shapes), 277)
        joints = set()
        for row in shapes:
            self.assertGreater(row["radius"], 0)
            self.assertEqual("joint_b" in row, row["kind"] != "sphere")
            self.assertEqual(row["dual_joint"], "joint_b" in row and row["joint_a"] != row["joint_b"])
            for end in ("a", "b") if "joint_b" in row else ("a",):
                name = row["joint_" + end]
                self.assertEqual(geom.joint_hash(name), row["hash_" + end])
                self.assertEqual(len(row["offset_" + end]), 3)
                joints.add(name)
        self.assertEqual(len(joints), 65)
        self.assertEqual(geom.joint_hash("Head"), 935285574)
        self.assertEqual(geom.joint_hash(""), 2180083513)

    def test_request_ids_are_not_slots(self):
        req = self.data["requests"]
        self.assertEqual(set(map(int, req)), set(range(16)))
        self.assertEqual((req["15"]["slot"], req["15"]["group"]), (4, 8))
        self.assertEqual((req["4"]["slot"], req["4"]["group"]), (5, 5))
        self.assertEqual(req["3"]["group"], req["15"]["group"])
        self.assertNotEqual(req["3"]["attack_object"], req["15"]["attack_object"])
        self.assertEqual(req["1"]["group"], req["10"]["group"])
        self.assertNotEqual(req["1"]["attack"], req["10"]["attack"])
        self.assertEqual({int(i) for i, v in req.items() if v["attack"]["_IsParryBreak"]}, {5, 9, 14})
        self.assertEqual(Counter(x for v in req.values() for x in v["enchant_parts"]),
                         {None: 83, 0: 69, 1: 96, 2: 2})
        for rid, v in req.items():
            g = self.data["groups"][str(v["group"])]
            for k, row in enumerate(g["primary"] + g["extra"]):
                self.assertEqual(row["slot"], k)
                self.assertIs(geom.shape_for(self.data, rid, k), row)
        self.assertEqual(geom.shape_for(self.data, 14, 64)["slot"], 64)

    def test_wing_sides_tail_tag_and_sphere(self):
        left, right = [geom.shape_for(self.data, 6, k) for k in (0, 2)]
        self.assertEqual((left["joint_a"], left["joint_b"]), ("L_IndexW1", "L_WingU1"))
        self.assertEqual((right["joint_a"], right["joint_b"]), ("R_IndexW1", "R_WingU1"))
        self.assertAlmostEqual(left["radius"], 0.7)
        self.assertAlmostEqual(left["offset_a"][0], -right["offset_a"][0], places=6)
        self.assertAlmostEqual(geom.shape_for(self.data, 6, 1)["offset_b"][2], -2.128062, places=5)
        self.assertEqual(self.data["ignore_tags"], ["尻尾切断"])
        self.assertEqual(geom.shape_for(self.data, 8, 0)["ignore_tag_bits"], 1)
        self.assertEqual(geom.shape_for(self.data, 8, 1)["ignore_tag_bits"], 0)
        sphere = geom.shape_for(self.data, 13, 0)
        self.assertEqual((sphere["kind"], sphere["joint_a"], sphere["radius"]), ("sphere", "root", 3))
        for bad in (-1, 4):
            with self.assertRaises(IndexError):
                geom.shape_for(self.data, 6, bad)

    def test_timing_is_reproducible_and_never_bridges_a_gap(self):
        table = {"requests": self.data["requests"]}
        geom.bind_motion(table, self.motions)
        windows = table["motion_windows"]
        self.assertEqual(windows, self.data["motion_windows"])
        self.assertEqual(sha256(MOTIONS.read_bytes().replace(b"\r\n", b"\n")).hexdigest(),
                         self.data["motion_sha256_lf"])
        self.assertEqual((len(windows), sum(map(len, windows.values()))), (41, 43))
        for key in ("2/187", "2/188"):
            self.assertEqual([(w["request"], w["start_frame"], w["end_frame"]) for w in windows[key]],
                             [(3, 94, 124), (15, 168, 225)])
        self.assertNotEqual(windows["2/86"][0]["masks"], windows["2/87"][0]["masks"])
        self.assertEqual({k for k, ws in windows.items() if any(w["end_frame"] > w["clip_frames"] for w in ws)},
                         {"2/27", "2/28", "2/167"})
        used = {w["request"] for ws in windows.values() for w in ws}
        self.assertEqual(set(range(16)) - used, {4, 10, 13})

    def test_review_keeps_enabled_shapes_after_the_key(self):
        obs = dict(target_id=23, body_attack_resource=1, body_attack_set=6, body_attack_index=3,
                   body_attack_shapes=2, motion_bank_id=2, motion_id=226, action_frame=45.25,
                   body_attack_diag=dict(state="enabled", tracked=1, candidates=4, readable=4))
        rows = [obs, dict(obs, body_attack_resource=2), dict(obs, motion_id=187),
                dict(obs, body_attack_diag=dict(obs["body_attack_diag"], tracked=2))]
        path = Mock()
        path.open.return_value = BytesIO(b"\n".join(json.dumps(dict(obs=o)).encode() for o in rows))
        result = geom.review(self.data, [path])
        self.assertEqual(result["observations"]["rows"], 2)
        self.assertEqual(result["observations"]["request_not_in_motion"], 1)
        self.assertEqual(result["nearest_slot"]["2/226 request 6"], {"extra": 1})
        self.assertEqual(result["max_frames_past_end_key"], 1.25)

    def test_reject_invalid_keys_and_truncated_rcol(self):
        bad = json.loads(json.dumps(self.motions["2/187"]))
        bad["timing"][0]["request_keys"][1][1] = 15
        with self.assertRaisesRegex(ValueError, "body span"):
            geom.bind_motion({"requests": self.data["requests"]}, {"2/187": bad})
        for invalid in (b"", b"RCOL", bytes(112), struct.pack("<4s7I", b"RCOL", 14, 250, 32, 16, 15, 1, 0)):
            with self.assertRaises(ValueError):
                geom.read(invalid)

    @unittest.skipUnless(GAME.is_dir() and SCHEMA.is_file() and shutil.which("pwsh"),
                         "requires a local Wilds install and ReWildTool")
    def test_installed_variants_and_corruption(self):
        blobs = geom.load_game(GAME, TOOLS)
        self.assertEqual(geom.build(blobs, SCHEMA, MOTIONS), self.data)
        requests, = struct.unpack_from("<Q", blobs[38], 64)
        for pos, word in ((1232+44, 12), (1232+72, 0), (1232+112, 0x7fc00000),
                          (1232+320, 0), (requests+48*4, 0), (112+40, 0)):
            damaged = bytearray(blobs[38])
            struct.pack_into("<I", damaged, pos, word)
            with self.assertRaises(ValueError, msg=f"byte {pos}"):
                geom.read(damaged)
        with self.assertRaisesRegex(ValueError, "CRC"):
            geom.read_params(blobs[28], SCHEMA)


if __name__ == "__main__":
    unittest.main()
