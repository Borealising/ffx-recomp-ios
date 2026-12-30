import io
import json
import unittest
from unittest import mock

from performance_report import COUNTERS, compare, main, summarize


def line(t, **changes):
    record = dict.fromkeys(COUNTERS, 0)
    record.update(stage="playing", seconds=t, consoleNS=int(t * 1e9), presented=t * 30,
                  scale=3, thermal=0, options=387, segment=0, footprint=800 << 20,
                  fxFrames=30*t, fxGPUUS=60_000*t, fxWaitUS=30_000*t, glyphs=123*t,
                  audioRequested=t*48_000, audioMissing=t*24, textFrames=2*t,
                  extra="sensitive diagnostic", device="private name")
    record.update(changes)
    return "console prefix [ios-test] " + json.dumps(record)


def timed(t, **changes):
    fields = dict(ticks=60*t, waitsMS=[v*t for v in (60, 100.25, 32, 0, 7, 0)],
                  displayRequests=60*t, fallbacks=0, switches=0, fxState=1, requestedScale=3,
                  loads=1, saves=0, errors=0, textStyle=2, outputWidth=2048, outputHeight=1536,
                  gpuUS=123456789*t)
    return line(t, **(fields | changes))


def hardware(t, **changes):
    return timed(t, **(dict(hwEnabled=1, hwActive=1, hwShapes=100*t,
                            hwDrawn=75*t, hwFallbacks=3*t) | changes))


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
                         minSpeedPercent=100, slowSamples=0, speedSamples=2, slowThresholdPercent=95,
                         presentationsHz=30, metalFXFrames=120, metalFXGPUMs=2, metalFXWaitMs=1,
                         metalFXFailures=0, nativeTextFrames=8, glyphs=492, textPreparationFailures=0,
                         audioGapMs=2, peakMiB=900, peakThermal="fair"))

    def test_delta_waits_and_fallback_semantics(self):
        report = summarize([timed(2), timed(4, fxState=2), timed(6, fxState=3, fallbacks=1,
                            switches=1, fxFailures=2, textFallbacks=3)], 0)
        self.assertEqual(report["waitsMs"], dict(postPresent=240, rendererIdle=401, acquireDrawable=128,
                         presentationPacing=0, surfacePresent=28, submitThread=0))
        self.assertEqual(report["postPresentMsPerTick"], 1)
        self.assertEqual(report["postPresentWallPercent"], 6)
        self.assertEqual(report["ticks"], 240)
        self.assertEqual(report["displayRequests"], 240)
        self.assertEqual(report["scaleFallbacks"], 1)
        self.assertEqual(report["scaleSwitches"], 1)
        self.assertEqual(report["metalFXFailures"], 2)
        self.assertEqual(report["textPreparationFailures"], 3)
        self.assertEqual(report["metalFXFallbackSamples"], dict(size=1, memory=1, unavailable=0, failed=0))
        self.assertEqual(report["textStyle"], "HD Slim")
        self.assertNotIn("gpuUS", json.dumps(report))
        result = summarize([timed(0), timed(2, ticks=0)], 0)
        self.assertIsNone(result["postPresentMsPerTick"])

    def test_slow_intervals_use_actual_elapsed_time(self):
        # One second at 95%, then three seconds at 75%. The overall speed
        # uses total elapsed time, not the mean of the two interval speeds.
        result = summarize([line(0), line(1, consoleNS=950_000_000), line(4, consoleNS=3_200_000_000)], 0)
        self.assertEqual(result["speedPercent"], 80)
        self.assertEqual(result["minSpeedPercent"], 75)
        self.assertEqual(result["speedSamples"], 2)
        self.assertEqual(result["slowSamples"], 1)

    def test_hardware_coverage(self):
        result = summarize([hardware(2), hardware(4, hwActive=0), hardware(6)], 0)
        self.assertTrue(result["hwEnabled"])
        self.assertEqual(result["hwActiveSamples"], 2)
        self.assertEqual(result["hwShapes"], 400)
        self.assertEqual(result["hwDrawn"], 300)
        self.assertEqual(result["hwDrawnPercent"], 75)
        self.assertEqual(result["hwFallbacks"], 12)
        off = [hardware(t, hwEnabled=0, hwActive=0, hwShapes=0, hwDrawn=0, hwFallbacks=0)
               for t in (2, 4)]
        self.assertIsNone(summarize(off, 0)["hwDrawnPercent"])
        self.assertNotIn("hwFallbacks", summarize([timed(2), timed(4)], 0))

    def test_bad_or_disappearing_optional_data(self):
        for row in (timed(4), timed(4, hwEnabled=1), hardware(4, hwActive=True),
                    hardware(4, hwEnabled=0), hardware(4, hwEnabled=0, hwActive=0),
                    hardware(4, hwShapes=100), hardware(4, hwDrawn=401), hardware(4, hwFallbacks=1),
                    hardware(4, textStyle=0), hardware(4, ticks=1), hardware(4, fallbacks=-1),
                    hardware(4, fxState=6), hardware(4, outputWidth="private"), hardware(4, requestedScale=6)):
            with self.subTest(), self.assertRaises(ValueError):
                summarize([hardware(2), row], 0)
        for waits in (None, [], [1]*7, "secret", [1000]*4 + [1, 0],
                      [1000]*5 + [True], [1000]*5 + ["secret"], [float("nan")]*6,
                      [float("inf")]*6, [-1]*6):
            with self.subTest(), self.assertRaises(ValueError) as exc:
                summarize([timed(2), timed(4, waitsMS=waits)], 0)
            self.assertNotIn("secret", str(exc.exception))

    def test_comparison_uses_the_same_console_time_at_different_speeds_and_scales(self):
        base = [timed(t) for t in range(0, 12, 2)]
        other = [hardware(t, scale=4, requestedScale=4, consoleNS=t*500_000_000,
                          ticks=t*30) for t in range(0, 18, 2)]
        result = compare(base, other, 2, 4)
        self.assertEqual(result["baseline"]["seconds"], 4)
        self.assertEqual(result["candidate"]["seconds"], 8)
        for role in ("baseline", "candidate"):
            self.assertEqual(result[role]["consoleWindowSeconds"], [2, 6])
        self.assertEqual(result["candidate"]["scales"], [4])
        self.assertEqual(result["candidate"]["slowSamples"], 4)
        change = result["candidateMinusBaseline"]
        self.assertEqual(change["speedPercent"], -50)
        self.assertEqual(change["postPresentMsPerTick"], 1)
        self.assertIsNone(change["hwDrawnPercent"])
        self.assertNotIn("private", json.dumps(result))

    def test_comparison_rejects_unmatched_or_mixed_runs(self):
        base = [timed(t) for t in (0, 2, 4)]
        for change in (dict(scale=2), dict(segment=1), dict(requestedScale=0), dict(fallbacks=1),
                       dict(switches=2), dict(outputWidth=1500), dict(loads=2), dict(saves=1),
                       dict(errors=1), dict(consoleNS=3_000_000_000)):
            with self.subTest(**change), self.assertRaises(ValueError):
                compare(base, base[:2] + [timed(4, **change)], 0, 4)
        for change in (dict(options=1), dict(requestedScale=0), dict(textStyle=1),
                       dict(outputHeight=1200), dict(loads=2), dict(audioRequested=0)):
            with self.subTest(**change), self.assertRaises(ValueError):
                compare(base, [timed(t, **change) for t in (0, 2, 4)], 0, 4)
        with self.assertRaises(ValueError):
            compare(base, base[:2], 0, 4)

    def test_compare_legacy_without_claiming_unobserved_settings(self):
        old = [line(t, loads=1, ticks=60*t, outputWidth=2048, outputHeight=1536, hdTextLoaded=True)
               for t in range(0, 12, 2)]
        new = [hardware(t, hdTextLoaded=True, consoleNS=t*1_000_000_000+50_000_000, ticks=60*t+3)
               for t in range(0, 12, 2)]
        report = compare(old, new, 2, 6)
        self.assertNotIn("textStyle", report["baseline"])
        self.assertNotIn("requestedScales", report["baseline"])
        self.assertEqual(report["candidate"]["requestedScales"], [3])
        self.assertEqual(report["candidate"]["consoleWindowSeconds"], [2.05, 8.05])
        self.assertIsNone(report["candidateMinusBaseline"]["postPresentMsPerTick"])
        with self.assertRaisesRegex(ValueError, "Tick progress"):
            compare(old, [timed(t, ticks=50*t) for t in range(0, 12, 2)], 2, 6)
        with self.assertRaisesRegex(ValueError, "Match the display"):
            compare(old, [timed(t, hdTextLoaded=False) for t in range(0, 12, 2)], 2, 6)

    def test_compare_cli_keeps_only_numeric_data_and_known_labels(self):
        base, other = ("\n".join(produce(t) for t in (0, 2, 4)) for produce in (timed, hardware))
        stdout = io.StringIO()
        args = ["report", "--compare", "secret-name.log", "--skip", "0", "--seconds", "4"]
        with mock.patch("sys.argv", args), mock.patch("sys.stdin", io.StringIO(base)), \
                mock.patch("sys.stdout", stdout), mock.patch("builtins.open", return_value=io.StringIO(other)):
            main()
        result = stdout.getvalue()
        self.assertEqual(json.loads(result)["candidate"]["hwDrawnPercent"], 75)
        for value in ("secret-name", "sensitive", "private name", "console prefix"):
            self.assertNotIn(value, result)

    def test_comparison_cli_redacts_paths(self):
        err = io.StringIO()
        with mock.patch("sys.argv", ["report", "--compare", "secret-name.log"]), \
                mock.patch("sys.stderr", err), mock.patch("builtins.open", side_effect=OSError("secret-name.log")), \
                self.assertRaises(SystemExit):
            main()
        self.assertNotIn("secret-name", err.getvalue())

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
