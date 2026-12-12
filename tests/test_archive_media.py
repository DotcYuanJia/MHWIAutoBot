"""Use a disposable tree only. No real recordings involved."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from capture.archive_media import raw_files, stage


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        temp=TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base=Path(temp.name).resolve()
        self.folder=self.base/"runs"/"capture-example"
        self.folder.mkdir(parents=True)
        self.movie=self.folder/"game.mp4"
        self.movie.write_bytes(b"video")
        self.manifest=self.folder/"media.json"
        self.manifest.write_text(json.dumps(dict(streams=[dict(codec_name="aac"),dict(codec_name="h264")],
                                             format=dict(size="5",duration="1.2"))),encoding="utf-8")
        for name in ("game.mkv","game.wav","game.stop","game.wav.stop","game.json","hit-replay.html"):
            (self.folder/name).write_text("small",encoding="utf-8")

    def test_move_is_reversible_and_preserves_links(self):
        files=raw_files(self.base,self.folder,self.movie)
        folder=stage(self.base,files)
        plan=json.loads((folder/"manifest.json").read_bytes())
        self.assertEqual(len(plan),4)
        for r in plan:
            self.assertTrue((folder/r["original"]).is_file())
            self.assertFalse((self.base/r["original"]).exists())
            self.assertEqual(r["bytes"],5)
        self.assertEqual({x.name for x in self.folder.iterdir()},
                         {"game.mp4","media.json","game.json","hit-replay.html"})

    def test_invalid_movie_keeps_raw(self):
        self.movie.write_bytes(b"bad")
        with self.assertRaises(ValueError):
            raw_files(self.base,self.folder,self.movie)
        self.assertTrue((self.folder/"game.mkv").exists())
        self.assertFalse((self.base/"trash").exists())

    def test_bad_batch_rejected_before_any_rename(self):
        for bad in ["runs/../other","README.md",self.movie.resolve(),"runs/capture-example/missing"]:
            with self.assertRaises(ValueError):
                stage(self.base,["runs/capture-example/game.wav",bad])
            self.assertTrue((self.folder/"game.wav").exists())
        self.assertFalse((self.base/"trash").exists())
