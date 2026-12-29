"""Build and device selection tests. No Apple account, iPad or game required."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build
import install


class Profiles(unittest.TestCase):
    def test_serial(self):
        for name in (*build.EUROPE, build.INTERNATIONAL):
            for slash in ("/", "\\"):
                self.assertEqual(build.boot_id("BOOT2 = cdrom0:" + slash + name + ";1\r\n"), name)
        self.assertEqual(build.boot_id("\ufeff  boot2=cdrom0:/slps_250.88"), build.INTERNATIONAL)

    def test_reject_other_editions_and_paths(self):
        for name in ("SLUS_203.12", "../SCES_504.90", "SCES_504.95", "SLPS_250.50", "SCES_504.90;2"):
            with self.assertRaises(ValueError):
                build.boot_id("BOOT2=cdrom0:/" + name + "\n")
        with self.assertRaises(ValueError):
            build.boot_id("BOOT=cdrom0:/SCES_504.90")

    def test_all_profiles(self):
        with tempfile.TemporaryDirectory() as d:
            for name in (*build.EUROPE, build.INTERNATIONAL):
                with self.subTest(name=name):
                    for file in build.profile(Path(d), name):
                        self.assertTrue(file.is_file() and file.stat().st_size)

    def test_battle_markers_use_the_hud_condition(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            for name in (*build.EUROPE, build.INTERNATIONAL):
                _, source, _ = build.profile(root, name)
                original = source.read_text()
                adjusted = build.camera_toggles(root, source).read_text()
                self.assertEqual(original, adjusted.replace("0001000C", "00010000"))
                self.assertEqual(source.read_text(), original)
                changed = [line for line in adjusted.splitlines() if "0001000C" in line]
                self.assertEqual(len(changed), 31)
                self.assertEqual(sum(line.startswith("001B") for line in changed), 4)
                self.assertEqual(sum(line.startswith("001D") for line in changed), 27)
            broken = root / "changed-profile.txt"
            broken.write_text(original.replace("00010000 ", "00010004 "))
            with self.assertRaisesRegex(ValueError, "camera profile"):
                build.camera_toggles(root, broken)

    def test_bundle_stability(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            first = build.bundle_id(root, None)
            self.assertEqual(first, build.bundle_id(root, None))
            with self.assertRaises(ValueError):
                build.bundle_id(root, "x/test app")
            self.assertEqual(first, build.bundle_id(root, None))


class Packaging(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.app = root / "FFXRecomp.app"
        self.app.mkdir()
        self.output = root / "device.ipa"
        self.info = {"CFBundleSupportedPlatforms": ["iPhoneOS"], "UIDeviceFamily": [1, 2],
                     "CFBundleShortVersionString": build.VERSION, "CFBundleVersion": build.BUILD_NUMBER}
        for file in ("FFXRecomp", "Assets.car", "Blank.ps2"):
            (self.app / file).write_bytes(b"test")
        (self.app / "disc.json").write_text(json.dumps({"serial":build.INTERNATIONAL}))
        self.plist()

    def plist(self):
        (self.app / "Info.plist").write_bytes(plistlib.dumps(self.info))

    def test_layout_and_private_files(self):
        with redirect_stdout(io.StringIO()):
            build.package(self.app, self.output)
        with zipfile.ZipFile(self.output) as z:
            self.assertIsNone(z.testzip())
            self.assertIn("Payload/FFXRecomp.app/FFXRecomp", z.namelist())
        before = self.output.read_bytes()
        for bad in ("anything.iso", "other.CHd", "card.state", "table.cpp", "embedded.mobileprovision"):
            path = self.app / bad
            path.touch()
            with self.assertRaises(ValueError):
                build.package(self.app, self.output)
            path.unlink()
            self.assertEqual(self.output.read_bytes(), before)

    def test_version(self):
        self.assertRegex(build.VERSION, r"^\d+\.\d+\.\d+$")
        self.assertRegex(build.BUILD_NUMBER, r"^[1-9]\d*$")
        self.info["CFBundleIdentifier"] = "dev.test.app"
        for key in ("CFBundleShortVersionString", "CFBundleVersion"):
            with self.subTest(key=key), patch.object(install, "capture") as capture:
                old, self.info[key] = self.info[key], "stale"
                self.plist()
                with self.assertRaisesRegex(ValueError, "iOS app version"):
                    build.package(self.app, self.output)
                with self.assertRaisesRegex(ValueError, "iOS app version"):
                    install.check_profile(self.app, "team", "dev.test.app", "ipad")
                capture.assert_not_called()
                self.assertFalse(self.output.exists())
                self.info[key] = old

    def test_sim_and_phone_only(self):
        for key, value in (("CFBundleSupportedPlatforms", ["iPhoneSimulator"]), ("UIDeviceFamily", [1])):
            old = self.info[key]
            self.info[key] = value
            self.plist()
            with self.assertRaises(ValueError):
                build.package(self.app, self.output)
            self.info[key] = old


class Update(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = Path(folder.name).resolve()

    def device_cache(self, *, app=True, **overrides):
        folder = self.work / ("ios-app" if app else "ios-check")
        folder.mkdir(exist_ok=True)
        values = dict(CMAKE_HOME_DIRECTORY=build.IOS if app else build.ENGINE,
                      CMAKE_GENERATOR="Xcode" if app else "Unix Makefiles",
                      CMAKE_CACHEFILE_DIR=folder, CMAKE_OSX_SYSROOT="iphoneos", CMAKE_OSX_ARCHITECTURES="arm64")
        if app:
            values.update(CMAKE_PROJECT_VERSION=build.VERSION, FFX_BUNDLE_ID="dev.test.original",
                          FFX_DATA=self.work, FFX_LIBS=self.work / "ios-check", FFX_WGPU=self.work / "wgpu-ios")
        else:
            values.update(PS2_GENERATED=self.work / "generated", PS2_EFFECTS=self.work / "effects",
                          PS2_WGPU_DIR=self.work / "wgpu-ios", PS2_AOT_ONLY="ON",
                          PS2_SEPARATE_MARKERS="ON", CMAKE_BUILD_TYPE="Release")
        values.update(overrides)
        (folder / "CMakeCache.txt").write_text("".join(f"{k}:STRING={v}\n" for k, v in values.items() if v is not None))
        return folder

    def test_recover_identity_without_changing_an_existing_app(self):
        marker = self.work / "bundle-id.txt"
        self.device_cache(CMAKE_PROJECT_VERSION="0.0.1")
        self.assertEqual(build.bundle_id(self.work, None), "dev.test.original")
        self.assertEqual(marker.read_text().strip(), "dev.test.original")
        self.assertEqual(build.bundle_id(self.work, "dev.test.sim", target="sim"), "dev.test.sim")
        with self.assertRaisesRegex(ValueError, "new --work"):
            build.bundle_id(self.work, "dev.test.different")
        self.assertEqual(marker.read_text().strip(), "dev.test.original")
        self.device_cache()
        marker.write_text("dev.test.mismatch\n")
        for signing in (False, True):
            with self.assertRaisesRegex(ValueError, "disagree"):
                build.bundle_id(self.work, None, signing=signing)
        marker.unlink()
        self.assertEqual(build.bundle_id(self.work, None, signing=True), "dev.test.original")
        self.assertFalse(marker.exists())  # install --check is read-only

    def test_no_new_identity_for_an_unverifiable_update(self):
        marker = self.work / "bundle-id.txt"
        self.assertEqual(build.bundle_id(self.work, "dev.test.sim", target="sim"), "dev.test.sim")
        for change in (dict(CMAKE_HOME_DIRECTORY=None), dict(CMAKE_CACHEFILE_DIR=self.work),
                       dict(CMAKE_GENERATOR=None), dict(CMAKE_PROJECT_VERSION=None),
                       dict(CMAKE_OSX_SYSROOT="iphonesimulator"), dict(FFX_LIBS=self.work / "other"),
                       dict(FFX_BUNDLE_ID=None), dict(FFX_BUNDLE_ID="bad/id")):
            folder = self.device_cache(**change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                build.bundle_id(self.work, None)
            self.assertFalse(marker.exists())
        (folder / "CMakeCache.txt").unlink()
        (folder / "FFXRecomp.xcodeproj").mkdir()
        with self.assertRaisesRegex(ValueError, "Restore bundle-id.txt"):
            build.bundle_id(self.work, None)
        self.assertFalse(marker.exists())

    def test_native_cache_must_match_work_and_device(self):
        with self.assertRaisesRegex(ValueError, "Regenerate"):
            build.check_device_cache(self.work, build.ENGINE, signing=True)
        for change in (dict(CMAKE_OSX_SYSROOT="iPhoneSimulator26.0.sdk"), dict(PS2_AOT_ONLY="OFF"),
                       dict(PS2_SEPARATE_MARKERS="OFF"), dict(PS2_SEPARATE_MARKERS=None),
                       dict(CMAKE_OSX_ARCHITECTURES="x86_64"), dict(CMAKE_GENERATOR="Xcode"),
                       dict(PS2_RUNTIME_LIB="old.a"), dict(PS2_GENERATED=self.work / "other"),
                       dict(CMAKE_BUILD_TYPE="Debug"), dict(PS2_EFFECTS=None)):
            self.device_cache(app=False, **change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                build.check_device_cache(self.work, build.ENGINE, signing=True)
        self.device_cache(app=False, CMAKE_OSX_SYSROOT="/SDKs/iPhoneOS26.0.sdk")
        build.check_device_cache(self.work, build.ENGINE, signing=True)

    def seed_translation(self):
        for name in build.TRANSLATION_INPUTS:
            (self.work / name).parent.mkdir(exist_ok=True)
            (self.work / name).write_text("{}")
        build.update(self.work / "translation.json", build.translation_stamp(self.work))

    def test_translation_stamp_detects_changed_tables_and_interruption(self):
        self.seed_translation()
        build.check_translation(self.work)
        with patch.object(build, "TRANSLATION_REVISION", 1), self.assertRaisesRegex(ValueError, "full build"):
            build.check_translation(self.work)
        for name in build.TRANSLATION_INPUTS:
            (self.work / name).write_text("changed")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "full build"):
                build.check_translation(self.work)
            (self.work / name).write_text("{}")
        (self.work / "translation.json").unlink()
        with self.assertRaisesRegex(ValueError, "full build"):
            build.check_translation(self.work)

    def test_wrong_image_keeps_cache_but_partial_translation_invalidates_it(self):
        self.seed_translation()
        image = self.work / "input.iso"
        image.write_bytes(b"sample")
        manifest = dict(serial=build.INTERNATIONAL, size=image.stat().st_size, sha256=build.sha256(image))
        (self.work / "disc.json").write_text(json.dumps(manifest))
        build.update(self.work / "translation.json", build.translation_stamp(self.work))

        def extract(script, command, source, folder, name):
            self.assertEqual(command, "extract")
            Path(folder, name).write_text("BOOT2=cdrom0:/" + build.INTERNATIONAL)

        with (patch.object(build, "python", side_effect=extract),
              patch.object(build, "run", side_effect=RuntimeError("interrupted")),
              patch.object(build, "profile", return_value=(None, None, None)), redirect_stdout(io.StringIO())):
            image.write_bytes(b"different")
            with self.assertRaisesRegex(ValueError, "different image"):
                build.translate(self.work, image, 1)
            build.check_translation(self.work)
            image.write_bytes(b"sample")
            with self.assertRaisesRegex(RuntimeError, "interrupted"):
                build.translate(self.work, image, 1)
            with self.assertRaisesRegex(ValueError, "full build"):
                build.check_translation(self.work)

    def test_install_refreshes_native_archives_before_signing(self):
        project = self.device_cache() / "FFXRecomp.xcodeproj"
        project.mkdir()
        (project / "project.pbxproj").touch()
        libs = self.device_cache(app=False)
        for name in ("libps2game.a", "libps2effects.a", "libps2runtime.a"):
            (libs / name).touch()
        gpu = self.work / "wgpu-ios/lib/libwgpu_native.a"
        gpu.parent.mkdir(parents=True)
        gpu.touch()
        device = ipad()

        def control(work, *args, **kwargs):
            if args[0] == "list":
                return {"devices": [device]}
            return {"deviceProperties": {"developerModeStatus": "enabled"}}

        argv = ["install.py", "--work", str(self.work), "--team", "AAAA000000"]
        actions = Mock()
        with (patch.object(install, "control", side_effect=control), patch.object(install.os, "umask"),
              patch.object(install, "sign", actions.sign), patch.object(build, "run", actions.refresh),
              patch.object(subprocess, "run", side_effect=AssertionError("unexpected subprocess")),
              redirect_stdout(io.StringIO())):
            with patch.object(sys, "argv", argv + ["--check"]):
                with self.assertRaisesRegex(ValueError, "full build"):
                    install.main()
                self.seed_translation()
                install.main()
            (libs / "CMakeCache.txt").unlink()
            with patch.object(sys, "argv", argv), self.assertRaisesRegex(ValueError, "Regenerate"):
                install.main()
            self.device_cache(app=False)
            self.assertFalse(actions.mock_calls)
            for mode in ([], ["--sign-only"]):
                actions.reset_mock()
                with patch.object(sys, "argv", argv + mode):
                    install.main()
                self.assertEqual([c[0] for c in actions.mock_calls], ["refresh", "sign"])
                actions.refresh.assert_called_once_with("cmake", "--build", libs, "--target",
                                                        "ffx_ios_libraries", "--parallel", 2)
                actions.sign.assert_called_once_with(self.work, project, device, "AAAA000000", "dev.test.original")
            actions.reset_mock()
            actions.refresh.side_effect = subprocess.CalledProcessError(1, "cmake")
            with patch.object(sys, "argv", argv), self.assertRaisesRegex(ValueError, "device libraries"):
                install.main()
            actions.sign.assert_not_called()

    def test_cache_paths_and_version(self):
        cache = self.work / "CMakeCache.txt"
        build.check_cache(self.work, build.IOS)
        with self.assertRaisesRegex(ValueError, "Regenerate"):
            build.check_cache(self.work, build.IOS, signing=True)
        def write(source, destination, version):
            cache.write_text(f"CMAKE_HOME_DIRECTORY:INTERNAL={source}\n"
                             f"CMAKE_CACHEFILE_DIR:INTERNAL={destination}\n"
                             f"CMAKE_PROJECT_VERSION:STATIC={version}\n")
        write(build.IOS, self.work, "0.0.1")
        build.check_cache(self.work, build.IOS)  # a rebuild can upgrade an older version
        with self.assertRaisesRegex(ValueError, "before signing"):
            build.check_cache(self.work, build.IOS, signing=True)
        write(build.IOS, self.work, build.VERSION)
        build.check_cache(self.work, build.IOS, signing=True)
        for src, dst in ((build.ENGINE, self.work), (build.IOS, self.work / "original")):
            write(src, dst, build.VERSION)
            with self.assertRaisesRegex(ValueError, "different checkout"):
                build.check_cache(self.work, build.IOS)

    def test_app_only_refreshes_libraries_before_linking(self):
        work = self.work / "test build"
        work.mkdir()
        (work / "disc.json").write_text(json.dumps({"serial": build.INTERNATIONAL}))
        (self.work / "bundle-id.txt").write_text("dev.test.original")
        (self.work / "team.txt").write_text("AAAA000000")
        with (patch.object(sys, "argv", ["build.py", "--app-only", "--work", str(work), "--jobs", "2"]),
              patch.object(build.platform, "system", return_value="Darwin"),
              patch.object(build.platform, "machine", return_value="arm64"),
              patch.object(build.os, "chdir"), patch.object(build.os, "umask"),
              patch.object(build, "translate") as translate, patch.object(build, "wgpu", return_value=work / "gpu"),
              patch.object(build, "run") as invoke, patch.object(build, "xcode") as link):
            with self.assertRaisesRegex(ValueError, "full build"):
                build.main()
            invoke.assert_not_called()
            link.assert_not_called()
            for name in build.TRANSLATION_INPUTS:
                if name == "disc.json":
                    continue
                (work / name).parent.mkdir(exist_ok=True)
                (work / name).touch()
            with self.assertRaisesRegex(ValueError, "full build"):
                build.main()
            build.update(work / "translation.json", build.translation_stamp(work))
            for name in ("libps2game.a", "libps2effects.a", "libps2runtime.a"):
                (work / "ios-check").mkdir(exist_ok=True)
                (work / "ios-check" / name).touch()
            build.main()
            translate.assert_not_called()
            self.assertEqual(invoke.call_args_list[0].args[:5], ("cmake", "-S", build.ENGINE, "-B", work / "ios-check"))
            self.assertIn("-DPS2_SEPARATE_MARKERS=ON", invoke.call_args_list[0].args)
            invoke.assert_called_with("cmake", "--build", work / "ios-check", "--target", "ffx_ios_libraries",
                                      "--parallel", 2)
            link.assert_called_once()
            self.assertEqual(link.call_args.args[:4], (work, "ios", work / "gpu", work / "ios-check"))
        self.assertNotEqual(build.bundle_id(work, None), "dev.test.original")
        self.assertEqual((self.work / "bundle-id.txt").read_text(), "dev.test.original")
        self.assertEqual((self.work / "team.txt").read_text(), "AAAA000000")


def ipad(name="test", transport="wired", reality="physical", paired=True):
    return {"identifier": name,
            "hardwareProperties": {"productType": "iPad", "reality":reality},
            "connectionProperties":{"transportType":transport, "pairingState":"paired" if paired else "unpaired"}}


class Installation(unittest.TestCase):
    def test_filter(self):
        real = ipad()
        self.assertEqual(install.select_device([ipad(reality="simulated"), ipad(transport="sameMachine"),
                                                ipad(paired=False), ipad(transport=None), real]), real)
        with self.assertRaisesRegex(ValueError, "unreachable"):
            install.select_device([ipad(transport=None)])

    def test_ambiguous(self):
        ds = [ipad("one"), ipad("two")]
        with self.assertRaisesRegex(ValueError, "More than one"):
            install.select_device(ds)
        self.assertEqual(install.select_device(ds, "two"), ds[1])

    def test_personal_team(self):
        example = {"IDEProvisioningTeamByIdentifier": {
            "test": [{"isFreeProvisioningTeam": False, "teamID":"AAAA000000"},
                     {"isFreeProvisioningTeam": True, "teamID":"AAAA000001"}]}}
        self.assertEqual(install.personal_teams(example), {"AAAA000001"})
        self.assertFalse(install.personal_teams({}))


if __name__ == "__main__":
    unittest.main()
