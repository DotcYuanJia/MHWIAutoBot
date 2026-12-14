import unittest
from calibration.frame_review import summarize, aggregate


class FrameReviewTest(unittest.TestCase):
    def test_weighted_windows_and_foreground_only(self):
        base = dict(foreground=True, phase="hunt", intent={"action":"guard"})
        a = dict(ticks=75, updates=150, files=50, seconds=3, avg_tick=2,
                 avg_write=1.3, peak_tick=6, high=24, slow=0, p95=21)
        b = dict(a, ticks=50, updates=100, files=30, avg_tick=1, avg_write=1.7, slow=2,
                 high=109, peak_write=90, encode=.4, bytes=8900, renders=158,render_span=3002,render_peak=33)
        rows=[dict(base,perf=a),dict(base,perf=b,dispatch="stale"),dict(base,foreground=False,perf=a),
              dict(base,phase="loading",perf=b), dict(base,perf=None)]
        periods, instructions, stale = summarize(rows)
        self.assertEqual((len(periods),instructions,stale),(2,3,1))
        q=aggregate(periods)
        self.assertEqual((q["n"],q["interval"],q["high"],q["slow"]),(250,24,109,2))
        self.assertAlmostEqual(q["tick"],1.6)
        self.assertAlmostEqual(q["cost"],1.45)
        self.assertEqual(q["size"],8900)
        self.assertEqual(q["render_ms"],19)
        self.assertEqual(q["render_peak"],33)
        self.assertIsNone(aggregate([]))
