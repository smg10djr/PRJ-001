"""Exercise the supplied V1.2 checker only on disposable copies."""
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = Path("tools/inbound.py")
SOURCE = Path("docs/25-model/RECEIPT.md")
OUTPUT = Path("docs/50-results/INBOUND-ERD-check-v1.2.md")


class InboundTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        pins = runpy.run_path(str(ROOT / SCRIPT))["PINS"]
        self.assertEqual(len(pins), 11)
        for path in [SCRIPT, *map(Path, pins)]:
            target = self.root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, target)
        self.command("build")
        self.command("check")

    def command(self, action, error=None):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), action], cwd=self.root,
            capture_output=True, text=True, encoding="utf-8", errors="replace"
        )
        if error:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("BLOCK " + error, result.stderr)
        else:
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("PASS 11 sources / 8 entities / ERD matches", result.stdout)
            self.assertIn("IMPLEMENTATION NOT AUTHORIZED", result.stdout)

    def test_draft(self):
        card = self.root / SOURCE
        card.write_bytes(card.read_bytes().replace(b"status: approved", b"status: draft"))
        self.command("check", SOURCE.as_posix() + " expected status: approved")

    def test_unapproved_column(self):
        card = self.root / SOURCE
        marker = b"|`APPROVER_ID`|"
        card.write_bytes(card.read_bytes().replace(marker, b"|`INBOUND_ID`|FK|test|\n" + marker))
        self.command("check", SOURCE.as_posix() + " differs from V1.2")

    def test_preserve_modified_output(self):
        output = self.root / OUTPUT
        edited = output.read_bytes() + b"edited\n"
        output.write_bytes(edited)
        for action in ("check", "build"):
            self.command(action, "generated ERD differs, preserve it and review")
            self.assertEqual(output.read_bytes(), edited)


if __name__ == "__main__":
    unittest.main()
