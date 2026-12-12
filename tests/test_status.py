import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import bot


class StatusReading(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "status.json"
        self.reader = bot.StatusReader(self.path)

    def put(self, text, sec):
        other = self.path.with_suffix(".next")
        other.write_text(text, encoding="utf-8-sig")
        os.utime(other, (sec, sec))
        os.replace(other, self.path)

    def test_no_repeated_opens_and_no_reuse_after_disappearance(self):
        self.put('{"sequence":17}', 1200)
        with patch("bot._snapshot", wraps=bot._snapshot) as opened:
            for _ in range(10):
                self.assertEqual(self.reader.poll()[0], {"sequence": 17})
            self.assertEqual(opened.call_count, 1)
            self.path.unlink()
            self.assertEqual(self.reader.poll(), ({}, float("inf")))
            self.put('{"sequence":18}', 1200)
            self.assertEqual(self.reader.poll()[0], {"sequence": 18})

    def test_error_does_not_preserve_old_input_or_poison_cache(self):
        self.put('{"intent":"old"}', 1200)
        self.assertTrue(self.reader.poll()[0])
        self.put('{"intent":', 1201)
        self.assertEqual(self.reader.poll(), ({}, float("inf")))
        self.put('{"intent":"next"}', 1201)
        self.assertEqual(self.reader.poll()[0], {"intent": "next"})

    def test_replace_during_parse_keeps_original_age(self):
        self.put('{"sequence":15}', 1200)
        decode = bot.json.loads

        def replace(text):
            self.put('{"sequence":16}', 1202)
            return decode(text)

        with patch("bot.time.time_ns", return_value=1202_050_000_000):
            with patch("bot.json.loads", side_effect=replace):
                self.assertEqual(self.reader.poll(), ({"sequence": 15}, 2.05))
            self.assertEqual(self.reader.poll(), ({"sequence": 16}, .05))
