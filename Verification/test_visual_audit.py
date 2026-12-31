"""Tests for partial, stale and mixed screenshot runs."""
import json
import io
from contextlib import redirect_stdout
import os
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
import time
import unittest
from unittest.mock import patch

audit = runpy.run_path(str(Path(__file__).with_name("Run-VisualAudit.py")))


class GalleryTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.start = time.time() - 5

    def gallery(self, folder, steps, clip=False):
        shots = self.root / "Containers/Data/Application" / folder / "tmp/owl_visual_shots"
        shots.mkdir(parents=True)
        records = []
        for step in steps:
            filename = step + ".png"
            (shots / filename).write_bytes(b"\x89PNG\r\n\x1a\n")
            records.append(dict(step=step, file=filename, headerClipped=clip))
        (shots / audit["SUMMARY"]).write_text(json.dumps(records))
        return shots

    def collect(self):
        return audit["collect_screenshots"](self.root, self.start, self.root / "output")

    def test_full_then_stale_or_corrupt(self):
        shots = self.gallery("one", audit["REQUIRED"])
        self.assertTrue(self.collect())
        item = next(shots.glob("*.png"))
        os.utime(item, (1, 1))
        self.assertFalse(self.collect())
        item.write_bytes(b"invalid")
        self.assertFalse(self.collect())
        os.utime(shots / audit["SUMMARY"], (1, 1))
        self.assertFalse(self.collect())

    def test_incomplete_runs_cannot_combine(self):
        names = sorted(audit["REQUIRED"])
        self.gallery("left", names[:6])
        self.gallery("right", names[6:])
        self.assertFalse(self.collect())

    def test_failure_diagnostic_is_never_an_accepted_frame(self):
        shots = self.gallery("one", audit["REQUIRED"] - {"04_favorites_strip_bottom"})
        (shots / "diagnostic_04.png").write_bytes(b"\x89PNG\r\n\x1a\n")
        (shots / "diagnostic_unknown.png").write_bytes(b"\x89PNG\r\n\x1a\n")
        self.assertFalse(self.collect())
        self.assertTrue((self.root / "output/diagnostic_04.png").exists())
        self.assertFalse((self.root / "output/diagnostic_unknown.png").exists())

    def test_header_clipped(self):
        self.gallery("clipped", audit["ALLOWED"], clip=True)
        self.assertFalse(self.collect())

    def test_editor_phases_are_fresh_and_exclude_content(self):
        temp = self.root / "Containers/Data/Application/one/tmp"
        temp.mkdir(parents=True)
        stale = temp / "owl-editor-1.txt"
        stale.write_text("1 pickerPresented\n")
        os.utime(stale, (1, 1))
        (temp / "owl-editor-2.txt").write_text(
            "10 documentOpening\n11 canvasLoaded\n12 private.docx\n13 pickerRequested\n")
        report = io.StringIO()
        with redirect_stdout(report):
            audit["report_editor_phases"](self.root, self.start, "picker")
        self.assertEqual(report.getvalue().splitlines(), [
            "EDITOR_PHASE=picker documentOpening +0.00s", "EDITOR_PHASE=picker canvasLoaded +1.00s",
            "EDITOR_PHASE=picker pickerRequested +3.00s"])


class AuditSchedulingTests(unittest.TestCase):
    def simulate(self, results):
        calls = []
        clock = [0]
        def simulate_phase(action, options, tests, deadline):
            calls.append((action, tests, deadline - clock[0]))
            clock[0] = deadline
            return results[len(calls) - 1]
        device = dict(name="Test iPad", state="Booted", udid="unit-test")
        with patch.dict(audit["main"].__globals__, pick_ipad_simulator=lambda: device,
                        run_phase=simulate_phase, collect_screenshots=lambda *_: True), \
             patch.object(time, "monotonic", side_effect=lambda: clock[0]):
            rc = audit["main"]()
        return rc, calls

    def test_extent_audit_isolated_then_storage_same_build(self):
        with patch.dict(os.environ, OWL_EXTENT_AUDIT="1"):
            for results, expected in [([0, 0, 0], 0), ([0, 65, 0], 65), ([0, 0, 124], 124)]:
                rc, calls = self.simulate(results)
                self.assertEqual(rc, expected)
                self.assertEqual([c[0] for c in calls], ["build-for-testing", "test-without-building", "test-without-building"])
                self.assertTrue(calls[1][1][0].endswith("/testPageExtentAndInkRoundTrip"))
                self.assertTrue(calls[2][1][0].endswith("/OwlFileImportTests"))

    def test_one_compile_with_independent_deadlines(self):
        rc, calls = self.simulate([0, 0, 0, 0, 0, 0])
        self.assertEqual(rc, 0)
        self.assertEqual([item[0] for item in calls], ["build-for-testing"] + ["test-without-building"] * 5)
        self.assertIn("OwlEraserTests", calls[1][1][0])
        self.assertIn("OwlFileImportTests", calls[2][1][0])
        self.assertIn("testImportPicker", calls[3][1][0])
        self.assertTrue(all(seconds > 0 for _, _, seconds in calls))

    def test_no_retry_after_build_failure(self):
        rc, calls = self.simulate([65])
        self.assertEqual(rc, 65)
        self.assertEqual(len(calls), 1)

    def test_timeout_keeps_independent_evidence(self):
        rc, calls = self.simulate([0, 0, 0, 124, 0, 0])
        self.assertEqual(rc, 124)
        self.assertEqual(len(calls), 6)

    def test_p0_failure_keeps_other_results_and_cannot_pass(self):
        rc, calls = self.simulate([0, 65, 0, 0, 0, 0])
        self.assertEqual(rc, 65)
        self.assertEqual(len(calls), 6)


if __name__ == "__main__":
    unittest.main()
