#!/usr/bin/env python3
"""Exercise the AOT renderer on an Apple silicon Mac. No disc, iPad or signing required."""
import argparse
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile

TESTS = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(TESTS.parent))
import build


def compile_test(source, out, wgpu):
    exe = out / source.stem
    extra = ("-DFFX_SPATIAL_TEST", "-fobjc-arc", TESTS.parent / "MetalFX.mm",
             "-framework", "MetalFX") if source.name == "blit.mm" else ("-lobjc",)
    build.run("xcrun", "clang++", "-DPS2_GPU", "-std=c++20", "-O2", "-ffp-contract=off",
              "-I", build.ENGINE / "runtime/include", "-I", build.ENGINE / "runtime/src",
              "-I", wgpu / "include", source, *extra, out / "libps2runtime.a", wgpu / "lib/libwgpu_native.a",
              "-framework", "Metal", "-framework", "QuartzCore", "-framework", "Foundation",
              "-framework", "CoreFoundation", "-framework", "IOKit", "-framework", "IOSurface",
              "-o", exe)
    return exe


def check_memory(scale):
    # ScaleBuffers uses 16 MiB per sample. Include the temporary CPU copies and
    # GPU staging used by these tests, plus room for fixed caches and shaders.
    peak = (256 + 28 * scale * scale) << 20
    pressure = int(subprocess.check_output(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]))
    stats = subprocess.check_output(["vm_stat"], text=True)
    page = re.search(r"page size of (\d+) bytes", stats)
    pages = {k: int(v) for k, v in re.findall(r"^([^:\n]+):\s+(\d+)\.", stats, re.MULTILINE)}
    reclaimable = min(pages.get("File-backed pages", 0), pages.get("Pages inactive", 0))
    available = int(page[1]) * (pages.get("Pages free", 0) + reclaimable) if page else 0
    if pressure not in (1, 2) or available < peak * (2 if pressure == 1 else 3):
        raise RuntimeError(f"Insufficient memory headroom for {scale}x. Retry when the Mac is less busy.")


def run(exe, scale, *args, target=1, **options):
    peak_scale = max(scale, target)
    if peak_scale > 2:
        check_memory(peak_scale)
    # Ignore local diagnostics, renderer overrides and game paths for these synthetic runs.
    env = {k: v for k, v in os.environ.items() if not k.startswith(("PS2_", "WGPU_"))}
    env.update(PS2_GS="gpu", PS2_SCALE=str(scale), **options)
    result = subprocess.run([exe, *args], cwd=exe.parent, env=env, timeout=300,
                            capture_output=True, text=True)
    # Upstream tests exit successfully even when there is no graphics adapter.
    if result.returncode or not re.search(r"^\[gpu\] .+ on Metal$", result.stderr, re.MULTILINE):
        sys.stderr.write(result.stdout + result.stderr)
        raise RuntimeError(f"{exe.name} at {peak_scale}x failed or did not use Metal")
    return result


def cases(exe, scale, count, expected):
    values = {}
    bad = []
    for line in run(exe, scale).stdout.splitlines():
        match = re.fullmatch(rf"(.+?) +scale {scale}: {expected}", line)
        if not match or match[1] in values:
            bad.append(line)
            continue
        values[match[1]] = int(match.groupdict().get("samples", 0))
    if bad:
        issue = "mesh seams" if exe.name == "scale_cover" else "texture edge errors"
        raise RuntimeError(f"{exe.name} at {scale}x found {issue} or invalid results:\n" + "\n".join(bad))
    if len(values) != count:
        raise RuntimeError(f"{exe.name} at {scale}x ran {len(values)} of {count} cases")
    return values


def check_zoom(zoom, scale):
    # Each process reads its shader settings once. Compare the two renders
    # on the same adapter and wait for the fast pipeline instead of falling back.
    with tempfile.TemporaryDirectory(dir=zoom.parent) as folder:
        reference = Path(folder) / "zoom.bin"
        options = dict(PS2_GPU_VARIANTS_WAIT="1", PS2_SCALE_AHEAD="0")
        run(zoom, scale, "reference", reference, PS2_GPU_ZOOM="0", **options)
        result = run(zoom, scale, "compare", reference, PS2_GPU_ZOOM="1", **options)
        lines = result.stdout.splitlines()
        if not lines or not lines[-1].startswith("Zoom passed"):
            raise RuntimeError("Missing filtered and point copy results")
        print(lines[-1], flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--extended", action="store_true",
                        help="also test 3x, 4x and 5x in order, requires additional free memory")
    choice.add_argument("--scale", type=int, choices=(3, 4, 5),
                        help="test one additional scale alongside the standard 1x and 2x checks")
    args = parser.parse_args()
    targets = [2]
    if args.extended:
        targets.extend((3, 4, 5))
    elif args.scale:
        targets.append(args.scale)
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ValueError("Run the Metal tests on an Apple silicon Mac with Xcode.")
    os.umask(0o077)
    work = Path(os.environ.get("FFX_WORK") or build.DEFAULT).expanduser().resolve()
    out = work / "tests-metal"
    if work == build.ROOT or build.ROOT in work.parents or out.is_symlink():
        raise ValueError("Choose an FFX_WORK outside the checkout with its own tests-metal directory.")
    build.check_cache(out, build.ENGINE)
    out.mkdir(parents=True, exist_ok=True)
    wgpu = build.wgpu(work, "mac")
    build.run("cmake", "-S", build.ENGINE, "-B", out, "-G", "Unix Makefiles",
              "-DCMAKE_BUILD_TYPE=Release", "-DPS2_AOT_ONLY=ON", f"-DPS2_WGPU_DIR={wgpu}",
              "-DCMAKE_DISABLE_FIND_PACKAGE_SDL2=TRUE")
    build.build(out, 2, "ps2runtime")

    # Exercise the present shader and real MetalFX pipeline offscreen. The
    # headless geometry tests below never run the full-screen present pass.
    blit = compile_test(TESTS / "blit.mm", out, wgpu)
    subprocess.run([blit, build.ENGINE / "runtime/src/gs/gpu/blit.wgsl"], cwd=out, check=True, timeout=120)
    cover = compile_test(build.ENGINE / "tests/scale_cover.cpp", out, wgpu)
    edges = compile_test(build.ENGINE / "tests/scale_edges.cpp", out, wgpu)
    scale = compile_test(TESTS / "scale.cpp", out, wgpu)
    blend = compile_test(TESTS / "hardware_blend.cpp", out, wgpu)
    for dual in ("1", "0"):
        result = run(blend, 2, PS2_GPU_HW="1", PS2_GPU_HW_ASYNC="0", PS2_GPU_HW_SWITCH_MIN="0",
                     PS2_GPU_HW_INDEP_MAX="all", PS2_GPU_HW_DUAL=dual, PS2_SCALE_AHEAD="0")
        if not result.stdout.startswith("Metal hardware blend passed"):
            raise RuntimeError("Missing hardware blend result")
        print(result.stdout.strip(), flush=True)
    coverage = r"never 0, once (?P<samples>[1-9]\d*), twice or more 0"
    texture = r"sheet 0, other piece 0, empty 0"
    native = cases(cover, 1, 12, coverage)
    native_edges = cases(edges, 1, 10, texture)

    def switch(mode, target, **options):
        start = target if mode in ("budget", "hardware") else 1
        result = run(scale, start, mode, str(target), target=target, **options)
        if mode == "budget":
            # A 1x picture alone would also pass if the startup request was ignored.
            for action in ("using 1x", "keeping 1x"):
                if f"could not allocate {target}x render buffers, {action}" not in result.stderr:
                    raise RuntimeError(f"Missing {target}x allocation fallback: {action}")
        if mode == "readback" and f"could not read VRAM for {target}x, keeping 1x" not in result.stderr:
            raise RuntimeError("Missing readback refusal")
        if mode == "pipeline" and f"could not prepare {target}x shaders, keeping 1x" not in result.stderr:
            raise RuntimeError("Missing shader fallback")
        if mode == "immediate":
            captured = 512 * 416 * 4 * target * target
            if f"released {captured} bytes of capture buffers at 1x" not in result.stderr:
                raise RuntimeError(f"Downscale from {target}x did not release the pause captures")
        lines = result.stdout.splitlines()
        if not lines or not lines[-1].startswith(f"Metal {mode} passed"):
            raise RuntimeError(f"Missing Metal {mode} result: {lines}")
        print(lines[-1], flush=True)

    switch("readback", 2, PS2_SCALE_AHEAD="0", PS2_TEST_SCALE_READBACK_FAIL="1")
    # A 1x launch must defer the optional letter sheets until the first
    # successful upscale. An incomplete set keeps all original glyphs.
    assets = build.ROOT / "games/SCES-50490/assets"
    def lettering(manifest, style, expected):
        result = run(scale, 1, "letters", "2", target=2, PS2_SCALE_AHEAD="0",
                     PS2_HD_LETTERS=style, PS2_HD_LETTERS_FILE=str(manifest),
                     PS2_TEST_EXPECT_LETTERS="1" if expected else "0")
        if "Metal letters passed" not in result.stdout:
            raise RuntimeError("Missing letter switch result")
    lettering(assets / "international/letters.txt", "1", True)
    lettering(assets / "letters/letters.txt", "slim", True)
    with tempfile.TemporaryDirectory(dir=out) as scratch:
        manifest = Path(scratch) / "letters.txt"
        original = assets / "letters"
        manifest.write_text((original / "letters.txt").read_text())
        for image in ("numbers.png", "letters.png", "slim-numbers.png", "digits.png"):
            (manifest.parent / image).symlink_to(original / image)
        lettering(manifest, "1", False)
    print("Metal HD letters passed for both editions and an incomplete set", flush=True)
    zoom = None
    for target in targets:
        if target > 2:
            limit = int(subprocess.check_output([scale, "limit"], cwd=out, timeout=30))
            scratch = (8 * target * target) << 20
            if scratch > limit:
                raise RuntimeError(f"{target}x needs {scratch} bytes per binding, Metal supports {limit}")
            print(f"Metal binding limit {limit} bytes, {target}x scratch {scratch >> 20} MiB", flush=True)
        if target in (2, 4):
            switch("budget", target, PS2_SCALE_AHEAD="0", PS2_TEST_SCALE_BUDGET_MB="32")
        if target in (3, 4):
            if zoom is None:
                zoom = compile_test(TESTS / "zoom.cpp", out, wgpu)
            check_zoom(zoom, target)
        if target in (2, 3):
            switch("pipeline", target, PS2_TEST_SCALE_PIPELINE_FAIL_ONCE="1")
        if target <= 4:
            switch("hardware", target, PS2_GPU_HW="1", PS2_GPU_HW_ASYNC="0", PS2_SCALE_AHEAD="0",
                   PS2_GPU_HW_SWITCH_MIN="0", PS2_GPU_HW_INDEP_MAX="all", PS2_GPU_HW_CAP_MB="192")
        switch("immediate", target, PS2_SCALE_AHEAD="0")
        switch("warmup", target)
        if native_edges != cases(edges, target, 10, texture):
            raise RuntimeError("Edge cases differ between scales")
        print(f"Metal texture edges passed for 10 cases at 1x and {target}x", flush=True)
        scaled = cases(cover, target, 12, coverage)
        if scaled != {name: target * target * n for name, n in native.items()}:
            raise RuntimeError(f"Wrong sample counts at {target}x, got {native} -> {scaled}")
        print(f"Metal coverage passed for 12 meshes, {sum(native.values())} -> {sum(scaled.values())} samples", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
