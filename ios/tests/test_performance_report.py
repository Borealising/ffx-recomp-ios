import json
import unittest

from performance_report import COUNTERS, summarize


def line(t, **changes):
    record = dict.fromkeys(COUNTERS, 0)
    record.update(stage="playing", seconds=t, consoleNS=int(t * 1e9), presented=t * 30,
                  scale=3, thermal=0, options=387, segment=0, footprint=800 << 20,
                  fxFrames=30*t, fxGPUUS=60_000*t, fxWaitUS=30_000*t, glyphs=123*t,
                  audioRequested=t*48_000, audioMissing=t*24, textFrames=2*t,
                  extra="sensitive diagnostic", device="private name")
    record.update(changes)
    return "console prefix [ios-test] " + json.dumps(record)


class Report(unittest.TestCase):
    def test_expansion_activity_can_follow_the_scene(self):
        camera = dict(selectedAspect=2, viewWidth=2730, viewHeight=2048,
                      expandedRequested=1, expandedActive=1, lensVerified=1)
        first = line(2, **camera)
        def sample(**changes):
            return line(4, **(camera | changes))
        report = summarize([first, sample(expandedActive=0)], 0)
        self.assertEqual(report["selectedAspect"], "16:9")
        self.assertTrue(report["expandedRequested"] and report["lensVerified"])
        self.assertEqual(report["expandedSamples"], 1)
        self.assertEqual(report["viewports"], ["2730x2048"])
        for change in (dict(expandedRequested=0, expandedActive=0), dict(lensVerified=0),
                       dict(expandedActive=True), dict(expandedRequested="1"), dict(selectedAspect=0),
                       dict(lensVerified=2), dict(expandedActive=-1)):
            with self.assertRaises(ValueError):
                summarize([first, sample(**change)], 0)
        with self.assertRaises(ValueError):
            summarize([line(2, expandedRequested=1), first], 0)

    def test_camera_and_movie_viewports(self):
        wide = dict(selectedAspect=2, viewWidth=2732, viewHeight=1536)
        rows = [line(2, **wide), line(4, selectedAspect=2, viewWidth=2730, viewHeight=2048)]
        report = summarize(rows, 0)
        self.assertEqual(report["selectedAspect"], "16:9")
        self.assertEqual(report["viewports"], ["2730x2048", "2732x1536"])
        for change in (dict(selectedAspect=1), dict(selectedAspect=3), dict(viewWidth=True),
                       dict(viewHeight="private"), dict(viewWidth=65536)):
            with self.assertRaises(ValueError):
                summarize([rows[0], line(4, **(wide | change))], 0)

    def test_rates_and_privacy(self):
        rows = ["unrelated", "[ios-test] {bad", line(0, stage="boot"), line(2), line(4), line(6),
                line(8, scale=2, thermal=1, footprint=900 << 20), line(10, scale=2), line(12, options=0)]
        report = summarize(rows, 4, 4)
        self.assertEqual(report, dict(seconds=4, samples=3, scales=[2, 3], speedPercent=100,
                         presentationsHz=30, metalFXFrames=120, metalFXGPUMs=2, metalFXWaitMs=1,
                         metalFXFailures=0, nativeTextFrames=8, glyphs=492, textPreparationFailures=0,
                         audioGapMs=2, peakMiB=900, peakThermal="fair"))

    def test_missing_playback_is_not_zero_cost(self):
        result = summarize([line(t, fxFrames=0, audioRequested=0, audioMissing=0, fxGPUUS=0,
                                 fxWaitUS=0, textFrames=0, glyphs=0) for t in (2, 4)], 0)
        for key in ("metalFXGPUMs", "metalFXWaitMs", "audioGapMs"):
            self.assertIsNone(result[key])

    def test_missing_timestamps_or_footprint(self):
        result = summarize([line(t, fxGPUUS=0, fxWaitUS=0, footprint=0) for t in (2, 4)], 0)
        self.assertIsNone(result["metalFXGPUMs"])
        self.assertIsNone(result["peakMiB"])
        self.assertEqual(result["metalFXWaitMs"], 0)

    def test_pause_between_adjacent_samples(self):
        with self.assertRaisesRegex(ValueError, "interrupted"):
            summarize([line(2), line(4, segment=1)], 0)

    def test_reject_invalid_or_mixed_runs(self):
        for row in (line(0), line(2), line(4, fxFrames=0), line(4, scale=8), line(4, thermal=True),
                    line(4, options=1), line(4, footprint="sensitive diagnostic"), line(8)):
            with self.subTest(), self.assertRaises(ValueError) as error:
                summarize([line(2), row], 0)
            self.assertNotIn("sensitive", str(error.exception))
        with self.assertRaises(ValueError):
            summarize([line(2), line(4)], 0, 30)
        with self.assertRaises(ValueError):
            summarize([line(2), line(4)], float("nan"))
        with self.assertRaises(ValueError):
            summarize([line(0), line(2, seconds=5e-324)], 0)
