"""Build and device selection tests. No Apple account, iPad or game required."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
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
                     "CFBundleShortVersionString": build.VERSION}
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
        self.info["CFBundleShortVersionString"] = "stale"
        self.plist()
        with self.assertRaisesRegex(ValueError, "iOS app version"):
            build.package(self.app, self.output)
        self.assertFalse(self.output.exists())

    def test_sim_and_phone_only(self):
        for key, value in (("CFBundleSupportedPlatforms", ["iPhoneSimulator"]), ("UIDeviceFamily", [1])):
            old = self.info[key]
            self.info[key] = value
            self.plist()
            with self.assertRaises(ValueError):
                build.package(self.app, self.output)
            self.info[key] = old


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
