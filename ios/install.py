#!/usr/bin/env python3
"""Sign and install or refresh a personal iPad build without removing its data."""
from __future__ import annotations

import argparse
import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

from build import DEFAULT, ENGINE, ROOT, build, bundle_id, check_device_cache, check_translation, check_version


def capture(*args):
    return subprocess.run([str(x) for x in args], check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE).stdout


def control(work, *args, timeout=40):
    with tempfile.TemporaryDirectory(dir=work) as temp:
        result = Path(temp) / "result.json"
        cmd = ["xcrun", "devicectl", *args, "--timeout", str(timeout), "--json-output", str(result)]
        with (work / "install-device.log").open("ab") as log:
            subprocess.run(cmd, check=True, stdout=log, stderr=log)
        return json.loads(result.read_bytes())["result"]


def select_device(devices, selector=None):
    connected, paired = [], 0
    for d in devices:
        h, c = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
        if not h.get("productType", "").startswith("iPad") or h.get("reality") == "simulated":
            continue
        if c.get("transportType") == "sameMachine" or c.get("pairingState") != "paired":
            continue
        if selector and selector not in (d.get("identifier"), h.get("udid")):
            continue
        paired += 1
        if c.get("transportType") == "wired" or c.get("tunnelState") == "connected":
            connected.append(d)
    if not connected:
        if paired:
            raise ValueError("The iPad is paired but unreachable. Unlock it, check USB and Developer Mode, "
                             "then open Xcode's device window.")
        raise ValueError("Connect your iPad by USB, unlock it and accept Trust on both devices.")
    if len(connected) != 1:
        raise ValueError("More than one iPad is connected. Specify --device or disconnect the other iPad.")
    return connected[0]


def signing_teams():
    # Match only identities that have a usable private key. Read the team ID
    # from the public certificate's organizational unit, never from its name.
    identities = capture("security", "find-identity", "-v", "-p", "codesigning").decode()
    valid = set(re.findall(r'\b([0-9A-Fa-f]{40})\s+"(?:Apple Development|iPhone Developer):', identities))
    teams = set()
    if not valid:
        return teams
    for name in ("Apple Development", "iPhone Developer"):
        try:
            certs = capture("security", "find-certificate", "-a", "-c", name, "-p")
        except subprocess.CalledProcessError:
            continue
        for cert in re.findall(rb"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", certs, re.S):
            process = subprocess.run(["openssl", "x509", "-noout", "-subject", "-nameopt", "multiline",
                                      "-fingerprint", "-sha1"], input=cert + b"\n", capture_output=True)
            if process.returncode:
                continue
            metadata = process.stdout.decode(errors="replace")
            uid = re.search(r"(?:organizationalUnitName|OU)\s*=\s*([A-Z0-9]{10})\b", metadata)
            fingerprint = re.search(r"Fingerprint\s*=\s*([A-Fa-f0-9:]+)", metadata, re.I)
            if uid and fingerprint and fingerprint[1].replace(":", "") in valid:
                teams.add(uid[1])
    return teams


def personal_teams(settings):
    # Xcode caches the signed-in accounts' team choices. Ignore organization
    # memberships. Older versions can use the project setting or --team.
    groups = settings.get("IDEProvisioningTeamByIdentifier", {})
    if not isinstance(groups, dict):
        return set()
    return {t["teamID"] for members in groups.values() if isinstance(members, list)
            for t in members if isinstance(t, dict) and t.get("isFreeProvisioningTeam") is True
            and re.fullmatch("[0-9A-Z]{10}", str(t.get("teamID", "")))}


def signing_team(work, project, supplied):
    cached = work / "team.txt"
    if not supplied and cached.is_file():
        supplied = cached.read_text().strip()
    if not supplied:
        settings = (project / "project.pbxproj").read_text()
        teams = set(re.findall(r'\bDEVELOPMENT_TEAM\s*=\s*"?([0-9A-Z]{10})"?\s*;', settings))
        if not teams:
            try:
                settings = plistlib.loads(capture("defaults", "export", "com.apple.dt.Xcode", "-"))
                teams = personal_teams(settings)
            except (subprocess.CalledProcessError, plistlib.InvalidFileException):
                pass
        if not teams:
            teams = signing_teams()
        if len(teams) == 1:
            supplied, = teams
    if not supplied or not re.fullmatch("[0-9A-Z]{10}", supplied):
        raise ValueError("In Xcode, sign in under Settings > Apple Accounts, then choose your team in "
                         "the FFXRecomp target under Signing & Capabilities. Or specify --team TEAMID.")
    return supplied


def check_profile(app, team, bundle, udid):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    check_version(info)
    if info.get("CFBundleIdentifier") != bundle or 2 not in info.get("UIDeviceFamily", []):
        raise ValueError("The signed app does not match this iPad project.")
    capture("codesign", "--verify", "--strict", app)
    entitlements = plistlib.loads(capture("codesign", "-d", "--entitlements", "-", "--xml", app))
    if entitlements.get("application-identifier") != team + "." + bundle:
        raise ValueError("This app is signed for a different application identifier.")
    profile = plistlib.loads(capture("security", "cms", "-D", "-i", app / "embedded.mobileprovision"))
    if team not in profile["TeamIdentifier"] or udid not in profile.get("ProvisionedDevices", []):
        raise ValueError("The provisioning profile does not cover the selected team and device.")
    expires = profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc)
    if expires <= datetime.datetime.now(datetime.timezone.utc):
        raise ValueError("The provisioning profile has expired. Check your account in Xcode.")
    return expires.astimezone()


def sign(work, project, device, team, bundle):
    udid = device["hardwareProperties"]["udid"]
    output = work / "ios-signed"
    app = output / "FFXRecomp.app"
    print("Building with automatic development signing. Approve any macOS signing prompt locally.", flush=True)
    cmd = ["xcodebuild", "-project", project, "-scheme", "FFXRecomp", "-configuration", "Release",
           "-sdk", "iphoneos", "-destination", f"id={udid}", "-derivedDataPath", project.parent / "DerivedData",
           "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration",
           "DEVELOPMENT_TEAM=" + team, "PRODUCT_BUNDLE_IDENTIFIER=" + bundle, "CODE_SIGN_STYLE=Automatic",
           "CODE_SIGN_IDENTITY=Apple Development", f"CONFIGURATION_BUILD_DIR={output}", "build"]
    log_path = work / "install-signing.log"
    with log_path.open("wb") as log:
        result = subprocess.run(cmd, stdout=log, stderr=log)
    if result.returncode:
        raise ValueError(f"Xcode could not sign the app. Check Signing & Capabilities and {log_path}.")
    expires = check_profile(app, team, bundle, udid)
    (work / "team.txt").write_text(team + "\n")
    print(f"Signed through {expires:%Y-%m-%d %H:%M %Z}.", flush=True)
    return app


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--team", help="Apple development team ID, remembered after signing")
    p.add_argument("--work", type=Path, default=DEFAULT)
    p.add_argument("--device", help="device identifier from Xcode, only needed with multiple iPads")
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="check connection and local setup without signing or installing")
    mode.add_argument("--sign-only", action="store_true", help="build and verify the signature without installing")
    args = p.parse_args()
    os.umask(0o077)
    work = args.work.expanduser().resolve()
    if ROOT == work or ROOT in work.parents:
        p.error("Choose the existing private build folder outside the source tree.")
    project = work / "ios-app/FFXRecomp.xcodeproj"
    if not (project / "project.pbxproj").is_file():
        p.error("Generate the iOS project first with ios/build.py.")
    check_translation(work)
    bundle = bundle_id(work, None, signing=True)
    check_device_cache(work, ENGINE, signing=True)
    problems = []
    try:
        team = signing_team(work, project, args.team)
        print("Development team selected.")
    except ValueError as exc:
        problems.append(str(exc))
    try:
        device = select_device(control(work, "list", "devices")["devices"], args.device)
        identifier = device["identifier"]
        details = control(work, "device", "info", "details", "--device", identifier)
        if details.get("deviceProperties", {}).get("developerModeStatus") != "enabled":
            problems.append("Enable Developer Mode in iPad Settings > Privacy & Security. Restart and confirm.")
        else:
            print("The iPad is connected with Developer Mode enabled.")
    except ValueError as exc:
        problems.append(str(exc))
    libraries = ("ios-check/libps2runtime.a", "ios-check/libps2effects.a", "ios-check/libps2game.a",
                 "wgpu-ios/lib/libwgpu_native.a")
    if not all((work / name).is_file() for name in libraries):
        problems.append("Finish the device library build with ios/build.py --app-only before installing.")
    if problems:
        raise ValueError("\n".join(problems))
    if args.check:
        return
    # Xcode links prebuilt archives. Refresh changed engine sources and embedded
    # shaders even on a same-version refresh, without translating the disc again.
    try:
        build(work / "ios-check", 2, "ffx_ios_libraries")
    except (OSError, subprocess.CalledProcessError) as exc:
        raise ValueError("Could not refresh the device libraries. Run ios/build.py --app-only before signing.") from exc
    app = sign(work, project, device, team, bundle)
    if args.sign_only:
        return
    print("Installing in place on the selected iPad…", flush=True)
    control(work, "device", "install", "app", "--device", identifier, str(app), timeout=240)
    print("Installed. Open FFX Recomp on the iPad. Existing saves and the disc stay in the app folder.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError:
        sys.exit("The Apple tools could not complete this step. Check Xcode and install-device.log in the work folder.")
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as exc:
        sys.exit(str(exc))
