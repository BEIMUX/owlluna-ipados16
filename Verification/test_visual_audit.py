"""Tests for partial, stale and mixed screenshot runs."""
import json
import os
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
import time
import unittest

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

    def test_header_clipped(self):
        self.gallery("clipped", audit["ALLOWED"], clip=True)
        self.assertFalse(self.collect())


if __name__ == "__main__":
    unittest.main()
