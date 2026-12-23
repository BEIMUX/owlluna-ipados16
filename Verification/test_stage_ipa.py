"""Synthetic metadata, never an iOS build. Exercise success and wrong-version rejection."""
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile
from stage_ipa import revision, stage
from build_version import project_version


class StagingTests(unittest.TestCase):
    def test_release_version_matches_branch_and_both_targets(self):
        root = Path(__file__).resolve().parents[1]
        project = (root / "OwlLuna.xcodeproj/project.pbxproj").read_text()
        build = project_version(project)
        self.assertNotEqual(build, "1")
        self.assertEqual(project_version(project, "codex/ipad16-build" + build), build)
        with self.assertRaises(ValueError):
            project_version(project, "codex/ipad16-build" + str(int(build) + 1))
        with self.assertRaises(ValueError):
            project_version(project.replace("CURRENT_PROJECT_VERSION = " + build + ";",
                                            "CURRENT_PROJECT_VERSION = 1;", 1))
        script = (root / "Build-Legacy.sh").read_text()
        self.assertLess(script.index("Verification/build_version.py"), script.index("xcodebuild -version"))
        self.assertEqual(script.count('OwlLuna-original16-unsigned.ipa" "$build"'), 2)

    def test_stage_checks_both_executables_and_manifest(self):
        with TemporaryDirectory() as tmp:
            archive = Path(tmp) / "synthetic.zip"
            sha = "a" * 40
            for widget_build, platform in [("19", 2), ("22", 7), ("22", 2)]:
                with ZipFile(archive, "w") as z:
                    root = "Payload/OwlLuna.app/"
                    app = "org.owlluna.community.legacy16full.OwlLuna"
                    for path, bundle, version, system in [
                        (root, app, "22", 2),
                        (root + "PlugIns/OwlLunaWidgets.appex/", app + ".OwlLunaWidgets", widget_build, platform)
                    ]:
                        info = dict(CFBundleIdentifier=bundle, MinimumOSVersion="16.6",
                                    CFBundleVersion=version, CFBundleExecutable="test",
                                    CFBundleSupportedPlatforms=["iPhoneOS"])
                        z.writestr(path + "Info.plist", plistlib.dumps(info))
                        header = struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 24, 0, 0)
                        z.writestr(path + "test", header + struct.pack("<6I", 0x32, 24, system, 0x100600, 0, 0))
                    z.writestr(root + "zh-Hans.lproj/test", "sample")
                output = Path(tmp) / "out"
                if widget_build != "22" or platform != 2:
                    with self.assertRaises(subprocess.CalledProcessError):
                        stage(archive, "22", sha, output)
                    self.assertFalse(output.exists())
                else:
                    record = stage(archive, "22", sha, output)
                    self.assertEqual(record, json.loads(next(output.glob("*.json")).read_text()))
                    self.assertEqual(record["commit"], sha)
                    self.assertEqual(record["sha256"], hashlib.sha256(archive.read_bytes()).hexdigest())
                    self.assertEqual(archive.read_bytes(), (output / record["file"]).read_bytes())

    @patch.dict("os.environ", {"GITHUB_SHA": "b" * 40, "CM_COMMIT": ""})
    @patch("subprocess.check_output", return_value="a" * 40)
    def test_wrong_commit_is_rejected(self, _):
        with self.assertRaises(ValueError):
            revision()


if __name__ == "__main__":
    unittest.main()
