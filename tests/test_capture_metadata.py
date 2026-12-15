"""Verify the recording title without launching the game or any capture process."""
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

from capture import hunt


class RecordingMetadata(unittest.TestCase):
    def test_title_follows_the_selected_event(self):
        info = {"streams": [{"codec_name": "h264"}, {"codec_name": "aac"}], "format": {}}
        with tempfile.TemporaryDirectory() as tmp, patch.object(hunt.subprocess, "run") as mux, \
                patch.object(hunt.subprocess, "check_output", return_value=json.dumps(info)), \
                redirect_stdout(io.StringIO()):
            folder = Path(tmp)
            (folder / "game.json").write_text('{"first": 1, "encoded": 300, "fps": 30}', encoding="utf-8")
            (folder / "game.wav.json").write_text('{"start_qpc_100ns": 10000000}', encoding="utf-8")
            for args, title in (((), "A Silent Flash"), (("650002",), "Ruler of the Desert Kingdom")):
                hunt.combine(folder, None, 1, folder / "recording.mp4", *args)
                self.assertIn("title=Monster Hunter Wilds - " + title, mux.call_args.args[0])
