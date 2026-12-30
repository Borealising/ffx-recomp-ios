#!/usr/bin/env python3
"""Summarize a private FFX_TEST stream, or compare two runs of the same input.

Read the baseline from stdin. With --compare, use the same checkpoint and
script in both launches. The counters can verify the time and settings,
but cannot identify a scene. No paths or console text enter the report.
"""
from __future__ import annotations

import argparse
import json
import math
import sys

COUNTERS = ("consoleNS", "presented", "fxFrames", "fxGPUUS", "fxWaitUS", "fxFailures",
            "audioRequested", "audioMissing", "textFrames", "glyphs", "textFallbacks")
FIELDS = COUNTERS + ("footprint", "scale", "thermal", "options", "segment")
# gpu.cpp waits_ms. These are elapsed times on different threads and
# can overlap. They cannot be added together or converted to GPU load.
WAITS = ("postPresent", "rendererIdle", "acquireDrawable", "presentationPacing",
         "surfacePresent", "submitThread")
FX_STATES = ("idle", "running", "size", "memory", "unavailable", "failed")
EXTRA_COUNTERS = ("ticks", "fallbacks", "switches", "displayRequests", "loads", "saves", "errors")
HW_COUNTERS = ("hwShapes", "hwDrawn", "hwFallbacks")
HW_FIELDS = ("hwEnabled", "hwActive") + HW_COUNTERS
SLOW_PERCENT = 95
MAX_SAMPLE = 16 * 1024


def counter(value):
    return type(value) is int and 0 <= value < 2**63


def optional_fields(record, row):
    # Historical logs may omit a complete group, never part of one.
    for key in EXTRA_COUNTERS:
        if key in record:
            if not counter(record[key]):
                raise ValueError("Invalid diagnostic counter.")
            row[key] = record[key]
    if "waitsMS" in record:
        waits = record["waitsMS"]
        if (not isinstance(waits, list) or len(waits) != len(WAITS) or
                any(type(v) not in (int, float) or not 0 <= v < 2**63 for v in waits)):
            raise ValueError("Invalid renderer wait times.")
        row["waitsMS"] = waits
    if any(k in record for k in HW_FIELDS):
        if (any(not counter(record.get(k)) for k in HW_FIELDS) or
                not record["hwActive"] <= record["hwEnabled"] <= 1 or
                record["hwDrawn"] > record["hwShapes"]):
            raise ValueError("Invalid hardware renderer sample.")
        row.update((k, record[k]) for k in HW_FIELDS)
    for key, maximum in (("fxState", len(FX_STATES) - 1), ("textStyle", 2), ("requestedScale", 5)):
        if key in record:
            if not counter(record[key]) or record[key] > maximum:
                raise ValueError("Invalid renderer setting.")
            row[key] = record[key]
    if "hdTextLoaded" in record:
        if type(record["hdTextLoaded"]) is not bool:
            raise ValueError("Invalid HD text status.")
        row["hdTextLoaded"] = record["hdTextLoaded"]
    if "outputWidth" in record or "outputHeight" in record:
        for key in ("outputWidth", "outputHeight"):
            if not counter(record.get(key)) or record[key] > 16384:
                raise ValueError("Invalid display dimensions.")
            row[key] = record[key]


def readings(lines):
    """Read only numeric counters from active-play reports, ignoring other console output."""
    previous = None
    for line in lines:
        if len(line) > MAX_SAMPLE:
            continue
        _, marker, payload = line.partition("[ios-test] ")
        if not marker:
            continue
        try:
            record = json.loads(payload)
        except (ValueError, RecursionError):
            continue
        if not isinstance(record, dict) or record.get("stage") != "playing":
            continue
        t = record.get("seconds")
        if (type(t) not in (int, float) or not 0 <= t <= 86400 or
                any(not counter(record.get(k)) for k in FIELDS)):
            raise ValueError("Missing or invalid counters. Use an unmodified diagnostic log.")
        row = {k: record[k] for k in FIELDS}
        row["seconds"] = t
        optional_fields(record, row)
        # Early 0.0.4 recordings predate live camera selection.
        dimensions = ("selectedAspect", "viewWidth", "viewHeight")
        if any(k in record for k in dimensions):
            if (any(type(record.get(k)) is not int for k in dimensions)
                    or record["selectedAspect"] not in (0, 1, 2)
                    or not all(0 <= record[k] <= 16384 for k in dimensions[1:])):
                raise ValueError("Invalid camera selection or image dimensions.")
            row.update((k, record[k]) for k in dimensions)
        expansion = ("expandedRequested", "expandedActive", "lensVerified")
        if any(k in record for k in expansion):
            if ("selectedAspect" not in row or
                    any(type(record.get(k)) is not int or record[k] not in (0, 1) for k in expansion) or
                    (record["expandedRequested"] and not row["selectedAspect"]) or
                    (record["expandedActive"] and not (record["expandedRequested"] and record["lensVerified"]))):
                raise ValueError("Invalid vertical expansion sample.")
            row.update((k, record[k]) for k in expansion)
        if not 1 <= row["scale"] <= 5 or row["thermal"] > 3:
            raise ValueError("Invalid scale or thermal reading.")
        if previous:
            if row.keys() != previous.keys():
                raise ValueError("Diagnostic fields changed. Use one complete log.")
            if (t - previous["seconds"] < 0.001 or
                    any(row[k] < previous[k] for k in COUNTERS + EXTRA_COUNTERS + HW_COUNTERS if k in row) or
                    any(b < a for a, b in zip(previous.get("waitsMS", ()), row.get("waitsMS", ())))):
                raise ValueError("Use a single launch with monotonic counters.")
        previous = row
        yield row


def window(lines, skip, duration):
    if not math.isfinite(skip) or skip < 0 or (duration is not None and (not math.isfinite(duration) or duration <= 0)):
        raise ValueError("Use a nonnegative warmup and a positive duration.")
    rows = []
    start = None
    for row in readings(lines):
        if start is None:
            start = row["seconds"] + skip
        if row["seconds"] < start:
            continue
        rows.append(row)
        if duration is not None and row["seconds"] - rows[0]["seconds"] >= duration:
            break
    if len(rows) < 2:
        raise ValueError("Need at least two active-play samples after warmup.")
    elapsed = rows[-1]["seconds"] - rows[0]["seconds"]
    if duration is not None and elapsed < duration:
        raise ValueError("The selected recording ends before the requested duration.")
    return rows


def statistics(rows):
    if any(b["segment"] != a["segment"] or b["seconds"] - a["seconds"] > 4
           for a, b in zip(rows, rows[1:])):
        raise ValueError("Play was interrupted or samples are missing. Choose a continuous interval.")
    settings = ("options", "selectedAspect", "expandedRequested", "lensVerified", "hwEnabled", "textStyle",
                "hdTextLoaded")
    if any(row.get(k) != rows[0].get(k) for row in rows for k in settings):
        raise ValueError("Picture options changed. Compare one setting at a time.")
    first, last = rows[0], rows[-1]
    elapsed = last["seconds"] - first["seconds"]
    delta = {k: last[k] - first[k] for k in COUNTERS + EXTRA_COUNTERS + HW_COUNTERS if k in first}
    speeds = [(b["consoleNS"] - a["consoleNS"]) / (1e7 * (b["seconds"] - a["seconds"]))
              for a, b in zip(rows, rows[1:])]
    fx = delta["fxFrames"]
    peak = max(row["footprint"] for row in rows)

    def cost(key):
        return round(delta[key] / (1000 * fx), 3) if fx else None

    camera = {}
    if "selectedAspect" in rows[0]:
        camera["selectedAspect"] = ("4:3", "16:10", "16:9")[rows[0]["selectedAspect"]]
        camera["viewports"] = sorted({f'{r["viewWidth"]}x{r["viewHeight"]}' for r in rows
                                      if r["viewWidth"] and r["viewHeight"]})
    if "expandedRequested" in rows[0]:
        camera["expandedRequested"] = bool(rows[0]["expandedRequested"])
        camera["lensVerified"] = bool(rows[0]["lensVerified"])
        camera["expandedSamples"] = sum(r["expandedActive"] for r in rows)
    renderer = {}
    for key, label in (("ticks", "ticks"), ("fallbacks", "scaleFallbacks"),
                       ("switches", "scaleSwitches"), ("displayRequests", "displayRequests")):
        if key in delta:
            renderer[label] = delta[key]
    if "waitsMS" in first:
        waits = [b - a for a, b in zip(first["waitsMS"], last["waitsMS"])]
        renderer["waitsMs"] = {k: round(v, 3) for k, v in zip(WAITS, waits)}
        renderer["postPresentWallPercent"] = round(waits[0] / (10 * elapsed), 2)
        renderer["postPresentMsPerTick"] = round(waits[0] / delta["ticks"], 3) if delta.get("ticks") else None
    if "fxState" in first:
        # These are observations at report time, not counts of failed frames.
        renderer["metalFXFallbackSamples"] = {
            state: sum(r["fxState"] == i for r in rows) for i, state in enumerate(FX_STATES) if i >= 2}
    if "hwEnabled" in first:
        renderer["hwEnabled"] = bool(first["hwEnabled"])
        renderer["hwActiveSamples"] = sum(r["hwActive"] for r in rows)
        renderer.update((k, delta[k]) for k in HW_COUNTERS)
        shapes, drawn = delta["hwShapes"], delta["hwDrawn"]
        renderer["hwDrawnPercent"] = round(100 * drawn / shapes, 2) if shapes and drawn <= shapes else None
    if "textStyle" in first:
        renderer["textStyle"] = ("original", "HD", "HD Slim")[first["textStyle"]]
    if "requestedScale" in first:
        renderer["requestedScales"] = sorted({r["requestedScale"] for r in rows})
    return {
        **camera, **renderer,
        "seconds": round(elapsed, 2), "samples": len(rows),
        "scales": sorted({row["scale"] for row in rows}),
        "speedPercent": round(delta["consoleNS"] / (1e7 * elapsed), 2),
        "minSpeedPercent": round(min(speeds), 2),
        "slowSamples": sum(speed < SLOW_PERCENT for speed in speeds),
        "speedSamples": len(speeds), "slowThresholdPercent": SLOW_PERCENT,
        "presentationsHz": round(delta["presented"] / elapsed, 2),
        "metalFXFrames": fx, "metalFXGPUMs": cost("fxGPUUS") if delta["fxGPUUS"] else None,
        "metalFXWaitMs": cost("fxWaitUS"),
        "metalFXFailures": delta["fxFailures"],
        "nativeTextFrames": delta["textFrames"], "glyphs": delta["glyphs"],
        "textPreparationFailures": delta["textFallbacks"],
        "audioGapMs": round(delta["audioMissing"] / 48, 2) if delta["audioRequested"] else None,
        "peakMiB": round(peak / (1 << 20), 1) if peak else None,
        "peakThermal": ("nominal", "fair", "serious", "critical")[max(row["thermal"] for row in rows)],
    }


def summarize(lines, skip=4.0, duration=None):
    return statistics(window(lines, skip, duration))


def matched_window(lines, baseline):
    # Match the same amount of simulated play, not an equal duration of
    # wall time. Keep whole readings: never invent partial waits or frames.
    start, end = baseline[0]["consoleNS"], baseline[-1]["consoleNS"]
    tolerance = min(500_000_000, (end - start) // 50)  # 2% of the span, at most half a second
    if end == start:
        raise ValueError("Console time did not advance in the baseline.")
    rows = []
    for row in readings(lines):
        if row["consoleNS"] >= start - tolerance:
            rows.append(row)
        if row["consoleNS"] >= end:
            break
    if len(rows) >= 2:
        a, b = (min(range(len(rows)), key=lambda i: abs(rows[i]["consoleNS"] - t)) for t in (start, end))
        if (abs(rows[a]["consoleNS"] - start) <= tolerance and
                abs(rows[b]["consoleNS"] - end) <= tolerance):
            return rows[a:b + 1]
    raise ValueError("Cannot match console-time endpoints. Use the same checkpoint and input or adjust the window.")


def benchmark(rows):
    result = statistics(rows)
    first, last = rows[0], rows[-1]
    if (len(result["scales"]) != 1 or last.get("fallbacks", 0) or
            first.get("switches") != last.get("switches") or
            any(r.get("requestedScale", r["scale"]) != r["scale"] for r in rows)):
        raise ValueError("Compare fixed scales only. Auto, scale changes and allocation fallbacks are excluded.")
    if any(r.get(k) != first.get(k) for k in ("outputWidth", "outputHeight", "loads", "saves", "errors")
           for r in rows):
        raise ValueError("Display or save activity changed during the benchmark.")
    result["consoleWindowSeconds"] = [round(r["consoleNS"] / 1e9, 3) for r in (first, last)]
    if "outputWidth" in first:
        result["display"] = f'{first["outputWidth"]}x{first["outputHeight"]}'
    return result


def ticks_match(a, b):
    # Two otherwise identical 50 and 60 Hz launches can reach the same
    # console time with different script progress. Allow rounding and the
    # small gap between the tick and console time updates in pace().
    if "ticks" not in a or "ticks" not in b:
        return True
    drift = abs(b["consoleNS"] - a["consoleNS"]) / 1e9
    return abs(b["ticks"] - a["ticks"]) <= 60 * drift + 2


def compare(baseline, candidate, skip=4.0, duration=None):
    a = window(baseline, skip, duration)
    before = benchmark(a)
    b = matched_window(candidate, a)
    after = benchmark(b)
    if not ticks_match(a[0], b[0]) or not ticks_match(a[-1], b[-1]):
        raise ValueError("Tick progress differs. Use the same game speed, edition and input in both runs.")
    # A different fixed scene scale or hardware path may be the variable.
    # Early logs lack the text style, so do not claim to have checked it.
    settings = ("options", "outputWidth", "outputHeight", "loads", "selectedAspect", "expandedRequested")
    if (any(a[0].get(k, 0) != b[0].get(k, 0) for k in settings) or
            (a[0].get("expandedRequested") and a[0]["lensVerified"] != b[0]["lensVerified"]) or
            any(a[0][k] != b[0][k] for k in ("textStyle", "hdTextLoaded") if k in a[0] and k in b[0]) or
            (before["audioGapMs"] is None) != (after["audioGapMs"] is None)):
        raise ValueError("Match the display, picture options, audio and starting checkpoint in both runs.")
    # Percentage deltas are percentage points. Missing timing data stays null.
    metrics = ("seconds", "speedPercent", "minSpeedPercent", "presentationsHz", "postPresentMsPerTick",
               "postPresentWallPercent", "metalFXGPUMs", "metalFXWaitMs", "peakMiB", "audioGapMs",
               "hwDrawnPercent")
    delta = {k: round(after[k] - before[k], 3) if before.get(k) is not None and after.get(k) is not None
             else None for k in metrics if k in before or k in after}
    return {"baseline": before, "candidate": after, "candidateMinusBaseline": delta}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip", type=float, default=4, help="seconds to skip from the first playing report (default 4)")
    parser.add_argument("--seconds", type=float, help="minimum baseline span, ending at the next complete sample")
    parser.add_argument("--compare", metavar="LOG", help="match a second fixed-scale run by console time")
    args = parser.parse_args()
    try:
        if args.compare is None:
            result = summarize(sys.stdin, args.skip, args.seconds)
        else:
            with open(args.compare, encoding="utf-8") as stream:
                result = compare(sys.stdin, stream, args.skip, args.seconds)
    except OSError:
        parser.error("Could not read the diagnostic log.")
    except UnicodeError:
        parser.error("Use a UTF-8 console log.")
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
