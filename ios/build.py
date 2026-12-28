#!/usr/bin/env python3
"""Private ARM64 build from the player's own PS2 disc image, using Xcode on an Apple silicon Mac."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import sys
import tempfile
import uuid
import zipfile

IOS = Path(__file__).resolve().parent
VERSION = (IOS / "VERSION").read_text().strip()
ROOT = IOS.parent
ENGINE = ROOT / "framework/engines/ps2-native-recomp"
GAME = ROOT / "games/SCES-50490"
DEFAULT = Path.home() / "Library/Developer/FFX-Recomp-iOS"
WGPU = "v29.0.1.1"
# Official release archives for the same wgpu-native version as the engine.
ARCHIVES = {
    "ios": ("ios-aarch64", "e36c9913b9e5095a530fa9121c50b16a4e3dd020e1eebf601f2f47ce24d56941"),
    "sim": ("ios-aarch64-simulator", "750e706765bef3744313745194774d095c916fc21d2a0e7d4d7b0bc4d0c92789"),
    "mac": ("macos-aarch64", "a5797a37b1adf720bcd5dcffb291edbbd5b7b14be0a3874c28e6393a655a7a3e"),
}
INTERNATIONAL = "SLPS_250.88"
EUROPE = tuple(f"SCES_504.9{i}" for i in range(5))


def run(*args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, **kwargs)


def python(script, *args):
    run(sys.executable, "-I", script, *args)


def sha256(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(4 << 20), b""):
            h.update(block)
    return h.hexdigest()


def update(path, value):
    if not path.exists() or path.read_bytes() != value:
        tmp = path.with_name(path.name + ".tmp")
        tmp.write_bytes(value)
        tmp.replace(path)


def wgpu(work, target):
    platform_name, expected = ARCHIVES[target]
    archive = work / (target + ".zip")
    path = work / ("wgpu-" + target)
    if not archive.exists() or sha256(archive) != expected:
        url = f"https://github.com/gfx-rs/wgpu-native/releases/download/{WGPU}/wgpu-{platform_name}-release.zip"
        tmp = archive.with_suffix(".part")
        run("curl", "-fL", "--retry", "3", "-o", tmp, url)
        if sha256(tmp) != expected:
            tmp.unlink()
            raise ValueError("Unexpected wgpu-native checksum")
        tmp.replace(archive)
    with zipfile.ZipFile(archive) as z:
        for name in z.namelist():
            if name.startswith("include/webgpu/") and name.endswith(".h") or name == "lib/libwgpu_native.a":
                (path / name).parent.mkdir(parents=True, exist_ok=True)
                update(path / name, z.read(name))
    if not (path / "lib/libwgpu_native.a").is_file():
        raise ValueError("Missing wgpu-native library")
    return path


def boot_id(text):
    for line in text.lstrip("\ufeff").splitlines():
        m = re.match(r"\s*BOOT2\s*=\s*(\S+)", line, re.I)
        if m:
            name = re.fullmatch(r"cdrom0:[\\/]+([A-Z0-9_.]+)(?:;1)?", m[1], re.I)
            if name and name[1].upper() in (*EUROPE, INTERNATIONAL):
                return name[1].upper()
            break
    raise ValueError("Expected the European or Japanese International PS2 release of FFX")


def profile(work, serial):
    base = GAME / "recomp"
    if serial == INTERNATIONAL:
        p = base / "international"
        return p / "entries.txt", p / "toggles.txt", p / "vu1.txt"
    if serial not in EUROPE:
        raise ValueError("Unsupported disc")
    entries = base / "entries.txt"
    toggles = GAME / "patches/widescreen.toggles"
    if serial in ("SCES_504.92", "SCES_504.94"):
        python(GAME / "scripts/shift_addresses.py", base / "de-es.shift", entries,
               work / "shifted.txt", toggles, work / "toggles.txt")
        entries, toggles = work / "shifted.txt", work / "toggles.txt"
    return entries, toggles, base / "vu1.txt"


def build(folder, jobs, *targets):
    run("cmake", "--build", folder, "--target", *targets, "--parallel", jobs)


def translate(work, image, jobs):
    print("Checking the disc and selecting the upstream translation profile", flush=True)
    disc = work / "disc"
    disc.mkdir(exist_ok=True)
    script = ENGINE / "scripts/disc.py"
    # Extract into a fresh folder. A partial extraction cannot reuse an old executable.
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        python(script, "extract", image, tmp, "SYSTEM.CNF")
        cnf = Path(tmp, "SYSTEM.CNF")
        serial = boot_id(cnf.read_text(encoding="utf-8-sig", errors="replace"))
        python(script, "extract", image, tmp, serial)
        manifest = dict(serial=serial, size=image.stat().st_size, sha256=sha256(image))
        metadata = work / "disc.json"
        if metadata.exists() and json.loads(metadata.read_bytes()) != manifest:
            raise ValueError("This work folder belongs to a different image. Use --work with a new directory.")
        update(disc / serial, Path(tmp, serial).read_bytes())
        update(disc / "SYSTEM.CNF", cnf.read_bytes())
        update(metadata, json.dumps(manifest).encode())
    entries, toggles, recipe = profile(work, serial)
    tools = work / "tools"
    run("cmake", "-S", ENGINE, "-B", tools, "-G", "Unix Makefiles", "-DCMAKE_BUILD_TYPE=Release",
        "-DPS2_EFFECT_TOOL=ON", "-DPS2_AOT_ONLY=OFF")
    build(tools, jobs, "eerecomp", "vurecomp", "ffx_effects")
    generated = work / "generated"
    generated.mkdir(exist_ok=True)
    print("Translating the disc effects and their calls before signing", flush=True)
    run(tools / "ffx_effects", image, work / "effects", work / "extra.txt")
    update(work / "entries.txt", entries.read_bytes() + b"\n" + (work / "extra.txt").read_bytes())
    run(tools / "eerecomp", disc / serial, "--entries", work / "entries.txt",
        "--toggles", toggles, "--out", generated)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        vu0, vu1 = Path(tmp, "vu0"), Path(tmp, "vu1")
        vu0.mkdir()
        python(GAME / "scripts/vu_from_recipe.py", disc / serial, recipe, vu1)
        run(tools / "vurecomp", vu1, generated, "--vu0-dir", vu0)
    return manifest


def resources(work):
    card = work / "Blank.ps2"
    if not card.exists():
        python(ENGINE / "scripts/mcformat.py", card)
    python(ENGINE / "scripts/mcformat.py", "check", card)
    catalog = work / "AppIcon.xcassets"
    icons = catalog / "AppIcon.appiconset"
    icons.mkdir(parents=True, exist_ok=True)
    info = {"info": {"author": "xcode", "version": 1}}
    update(catalog / "Contents.json", json.dumps(info).encode())
    info["images"] = [dict(idiom="universal", platform="ios", size="1024x1024", filename="Icon.png")]
    update(icons / "Contents.json", json.dumps(info).encode())
    png = icons / "Icon.png"
    swift = IOS / "Icon.swift"
    if not png.exists() or png.stat().st_mtime < swift.stat().st_mtime:
        run("xcrun", "swift", swift, png)


def bundle_id(work, supplied):
    path = work / "bundle-id.txt"
    if supplied:
        if not re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", supplied):
            raise ValueError("Invalid development bundle identifier")
        update(path, (supplied + "\n").encode())
    if not path.exists():
        update(path, f"dev.local.ffxrecomp.p{uuid.uuid4().hex[:10]}\n".encode())
    value = path.read_text().strip()
    if not re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", value):
        raise ValueError("Invalid saved bundle identifier")
    return value


def package(app, output):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"] or 2 not in info.get("UIDeviceFamily", []):
        raise ValueError("Expected a device build with iPad support")
    if info.get("CFBundleShortVersionString") != VERSION:
        raise ValueError(f"Expected iOS app version {VERSION}. Rebuild the Xcode project.")
    if (app / "embedded.mobileprovision").exists():
        raise ValueError("Use the unsigned build when packaging")
    for name in ("FFXRecomp", "disc.json", "Blank.ps2", "Assets.car"):
        if not (app / name).is_file():
            raise ValueError(f"Missing resource {name}")
    tmp = output.with_suffix(".part")
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for path in sorted(app.rglob("*")):
            if not path.is_file():
                continue
            if path.is_symlink() or path.suffix.lower() in {".iso", ".chd", ".elf", ".state", ".cpp", ".a"}:
                raise ValueError(f"Unexpected file in the app: {path.name}")
            z.write(path, "Payload/" + path.relative_to(app.parent).as_posix())
    with zipfile.ZipFile(tmp, "r") as z:
        bad = z.testzip()
        if bad:
            raise ValueError("Package verification failed")
    tmp.replace(output)
    print(f"Personal unsigned IPA ready at {output}\nKeep the IPA private. It includes your translated game code.")


def xcode(work, target, gpu, libs, manifest, args):
    resources(work)
    sdk = "iphoneos" if target == "ios" else "iphonesimulator"
    folder = work / (target + "-app")
    project = folder / "FFXRecomp.xcodeproj"
    opts = ["-DCMAKE_SYSTEM_NAME=iOS", f"-DCMAKE_OSX_SYSROOT={sdk}", "-DCMAKE_OSX_ARCHITECTURES=arm64",
            "-DCMAKE_OSX_DEPLOYMENT_TARGET=17.0", f"-DFFX_DATA={work}", f"-DFFX_WGPU={gpu}",
            f"-DFFX_LIBS={libs}", f"-DFFX_BUNDLE_ID={bundle_id(work, args.bundle_id)}",
            "-DFFX_INTERNATIONAL=" + ("ON" if manifest["serial"] == INTERNATIONAL else "OFF")]
    if target == "ios":
        team = args.team
        saved = work / "team.txt"
        if not team and saved.is_file():
            team = saved.read_text().strip()
        if not team and (project / "project.pbxproj").is_file():
            settings = (project / "project.pbxproj").read_text()
            selected = set(re.findall(r'\bDEVELOPMENT_TEAM\s*=\s*"?([A-Z0-9]{10})"?\s*;', settings))
            if len(selected) == 1:
                team, = selected
        if team:
            if not re.fullmatch("[A-Z0-9]{10}", team):
                raise ValueError("Invalid development team identifier")
            opts.append("-DFFX_TEAM=" + team)
    run("cmake", "-S", IOS, "-B", folder, "-G", "Xcode", *opts)
    print(f"Signing project at {project}", flush=True)
    if args.project_only:
        return
    destination = "iOS" if target == "ios" else "iOS Simulator"
    signing = ["CODE_SIGNING_ALLOWED=NO"] if target == "ios" else []
    run("xcodebuild", "-project", project, "-scheme", "FFXRecomp", "-configuration", "Release", "-sdk", sdk,
        "-destination", f"generic/platform={destination}", "-derivedDataPath", folder / "DerivedData",
        "-jobs", args.jobs, *signing, "build")
    app = folder / f"Release-{sdk}/FFXRecomp.app"
    if target == "ios":
        package(app, work / "FFX-Recomp-unsigned.ipa")
    else:
        print(f"Simulator app at {app}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("iso", type=Path, nargs="?", help="original PS2 ISO used for a private build")
    p.add_argument("--work", type=Path, default=DEFAULT, help="private work directory outside this repository")
    p.add_argument("--target", choices=ARCHIVES, default="ios")
    p.add_argument("--jobs", type=int, default=min(5, os.cpu_count() or 2))
    p.add_argument("--team", help="development team for Xcode, stored locally")
    p.add_argument("--bundle-id", help="unique identifier (generated and reused by default)")
    p.add_argument("--project-only", action="store_true", help="generate the signing project without building the app")
    p.add_argument("--app-only", action="store_true", help="reuse completed libraries after changing only UIKit files")
    args = p.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        p.error("Use an Apple silicon Mac with Xcode")
    if args.jobs <= 0:
        p.error("--jobs must be positive")
    if args.iso:
        args.iso = args.iso.expanduser().resolve()
    if args.app_only and (args.iso or args.target == "mac"):
        p.error("--app-only takes no disc and requires an iOS target")
    if not args.app_only and (not args.iso or not args.iso.is_file()):
        p.error("Pass the original disc image, or use --app-only with existing libraries")
    work = args.work.expanduser().resolve()
    if ROOT == work or ROOT in work.parents:
        p.error("Use a private directory outside the source repository")
    os.umask(0o077)
    work.mkdir(parents=True, exist_ok=True)
    os.chdir(work)
    target = args.target
    gpu = wgpu(work, target)
    libs = work / {"ios": "ios-check", "sim": "sim-engine", "mac": "mac-static"}[target]
    if args.app_only:
        manifest = json.loads((work / "disc.json").read_bytes())
        if not all((libs / name).is_file() for name in ("libps2runtime.a", "libps2game.a", "libps2effects.a")):
            raise ValueError("Build the libraries before using --app-only")
    else:
        manifest = translate(work, args.iso, args.jobs)
        opts = ["-DCMAKE_BUILD_TYPE=Release", "-DPS2_AOT_ONLY=ON", f"-DPS2_WGPU_DIR={gpu}",
                f"-DPS2_GENERATED={work / 'generated'}", f"-DPS2_EFFECTS={work / 'effects'}"]
        if target == "mac":
            opts += ["-DCMAKE_DISABLE_FIND_PACKAGE_SDL2=TRUE", "-DCMAKE_CXX_FLAGS_RELEASE=-O2 -DNDEBUG"]
        else:
            sdk = "iphoneos" if target == "ios" else "iphonesimulator"
            opts += ["-DCMAKE_SYSTEM_NAME=iOS", f"-DCMAKE_OSX_SYSROOT={sdk}",
                     "-DCMAKE_OSX_ARCHITECTURES=arm64", "-DCMAKE_OSX_DEPLOYMENT_TARGET=17.0"]
            if target == "sim":
                opts += ["-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG"]
        run("cmake", "-S", ENGINE, "-B", libs, "-G", "Unix Makefiles", *opts)
        build(libs, args.jobs, "ps2run" if target == "mac" else "ffx_ios_libraries")
    if target != "mac":
        xcode(work, target, gpu, libs, manifest, args)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError, zipfile.BadZipFile) as exc:
        print(f"Build stopped. {exc}", file=sys.stderr)
        sys.exit(1)
