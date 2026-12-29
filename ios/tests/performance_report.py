#!/usr/bin/env python3
"""Summarize one private FFX_TEST console stream. No paths or free text in the report."""
from __future__ import annotations

import argparse
import json
import math
import sys

COUNTERS = ("consoleNS", "presented", "fxFrames", "fxGPUUS", "fxWaitUS", "fxFailures",
            "audioRequested", "audioMissing", "textFrames", "glyphs", "textFallbacks")
FIELDS = COUNTERS + ("footprint", "scale", "thermal", "options", "segment")
MAX_SAMPLE = 16 * 1024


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
                any(type(record.get(k)) is not int or not 0 <= record[k] < 2**63 for k in FIELDS)):
            raise ValueError("Missing or invalid counters. Use an unmodified 0.0.4 diagnostic log.")
        row = {k: record[k] for k in FIELDS}
        row["seconds"] = t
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
            if t - previous["seconds"] < 0.001 or any(row[k] < previous[k] for k in COUNTERS):
                raise ValueError("Use a single launch with monotonic counters.")
        previous = row
        yield row


def summarize(lines, skip=4.0, duration=None):
    if not math.isfinite(skip) or skip < 0 or (duration is not None and (not math.isfinite(duration) or duration <= 0)):
        raise ValueError("Use a nonnegative warmup and a positive duration.")
    rows = []
    start = None
    for row in readings(lines):
        if start is None:
            start = row["seconds"] + skip
        if row["seconds"] < start:
            continue
        if rows and (row["segment"] != rows[-1]["segment"] or row["seconds"] - rows[-1]["seconds"] > 4):
            raise ValueError("Play was interrupted or samples are missing. Choose a continuous interval.")
        rows.append(row)
        if duration is not None and row["seconds"] - rows[0]["seconds"] >= duration:
            break
    if len(rows) < 2:
        raise ValueError("Need at least two active-play samples after warmup.")
    elapsed = rows[-1]["seconds"] - rows[0]["seconds"]
    if duration is not None and elapsed < duration:
        raise ValueError("The selected recording ends before the requested duration.")
    if len({(r["options"], r.get("selectedAspect"), r.get("expandedRequested"), r.get("lensVerified"))
            for r in rows}) != 1:
        raise ValueError("Picture options changed. Compare one setting at a time.")
    delta = {key: rows[-1][key] - rows[0][key] for key in COUNTERS}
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
    return {
        **camera,
        "seconds": round(elapsed, 2), "samples": len(rows),
        "scales": sorted({row["scale"] for row in rows}),
        "speedPercent": round(delta["consoleNS"] / (1e7 * elapsed), 2),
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip", type=float, default=4, help="seconds to skip from the first playing report (default 4)")
    parser.add_argument("--seconds", type=float, help="minimum span to include, ending at the next complete sample")
    args = parser.parse_args()
    try:
        result = summarize(sys.stdin, args.skip, args.seconds)
    except UnicodeError:
        parser.error("Use a UTF-8 console log.")
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
