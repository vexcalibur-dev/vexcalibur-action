from __future__ import annotations

import hashlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from release_common import ReleaseStateError, SemanticVersion  # noqa: E402


SPEC = importlib.util.spec_from_file_location(
    "runtime_lock", ROOT / "scripts" / "runtime-lock.py"
)
runtime_lock = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runtime_lock)

WHEEL = b"wheel"
CONSTRAINTS = f"--require-hashes\n\nrich==15.0.0 \\\n    --hash=sha256:{'b' * 64}\n"


class RuntimeLockTests(unittest.TestCase):
    """Run the script against a fake GitHub and PyPI."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.lock = Path(directory.name) / "requirements-runtime.txt"
        self.lock.write_text("unchanged", encoding="utf-8")
        self.manifest = Path(directory.name) / "action-compatibility.json"
        self.manifest.write_text(
            json.dumps(
                {
                    "python_versions": ["3.10"],
                    "vexcalibur_package": "vexcalibur==1.2.0",
                }
            ),
            encoding="utf-8",
        )
        self.latest = "v1.3.0"
        self.pypi_files = ["vexcalibur-1.3.0-py3-none-any.whl"]
        self.rejected_asset = ""
        self.verified: list[tuple[str, str]] = []
        for target, name, value in (
            (runtime_lock, "LOCK", self.lock),
            (runtime_lock, "MANIFEST", self.manifest),
            (runtime_lock, "run_gh", self.run_gh),
            (runtime_lock.urllib.request, "urlopen", self.urlopen),
            (sys, "stdout", io.StringIO()),
            (sys, "stderr", io.StringIO()),
        ):
            patcher = patch.object(target, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def run_gh(self, *arguments: str) -> str:
        if arguments[0] == "api":
            return f"{self.latest}\n"
        self.assertEqual(arguments[:2], ("release", "verify-asset"))
        tag, path = arguments[2:4]
        if Path(path).name == self.rejected_asset:
            raise ReleaseStateError("no attestation")
        self.verified.append((tag, Path(path).name))
        return ""

    def urlopen(self, url: str, timeout: int) -> io.BytesIO:
        if url.startswith("https://pypi.org/"):
            files = [{"filename": name} for name in self.pypi_files]
            return io.BytesIO(json.dumps({"urls": files}).encode())
        return io.BytesIO(WHEEL if url.endswith(".whl") else CONSTRAINTS.encode())

    def test_update_copies_the_attested_lock_and_declares_the_release(self) -> None:
        self.assertEqual(
            runtime_lock.update(None), "feat: run Vexcalibur 1.3.0 by default"
        )

        self.assertEqual(
            self.verified,
            [
                ("v1.3.0", "runtime-constraints.txt"),
                ("v1.3.0", "vexcalibur-1.3.0-py3-none-any.whl"),
            ],
        )
        lock = self.lock.read_text(encoding="utf-8")
        digest = hashlib.sha256(WHEEL).hexdigest()
        self.assertIn(f"vexcalibur==1.3.0 \\\n    --hash=sha256:{digest}\n", lock)
        self.assertTrue(lock.endswith(CONSTRAINTS))
        self.assertEqual(
            json.loads(self.manifest.read_text(encoding="utf-8")),
            {"python_versions": ["3.10"], "vexcalibur_package": "vexcalibur==1.3.0"},
        )
        runtime_lock.check()

    def test_update_changes_nothing_when_an_attestation_fails(self) -> None:
        declaration = self.manifest.read_text(encoding="utf-8")
        for asset in ("runtime-constraints.txt", "vexcalibur-1.3.0-py3-none-any.whl"):
            with self.subTest(asset=asset):
                self.rejected_asset = asset

                with self.assertRaisesRegex(ReleaseStateError, "no attestation"):
                    runtime_lock.update(None)

                self.assertEqual(self.lock.read_text(encoding="utf-8"), "unchanged")
                self.assertEqual(self.manifest.read_text(encoding="utf-8"), declaration)

    def test_update_waits_for_a_newer_release_on_pypi(self) -> None:
        for latest, files in (
            ("v1.2.0", self.pypi_files),
            ("v1.1.9", self.pypi_files),
            ("v1.3.0", ["vexcalibur-1.3.0.tar.gz"]),
        ):
            with self.subTest(latest=latest, files=files):
                self.latest, self.pypi_files = latest, files

                self.assertIsNone(runtime_lock.update(None))
                self.assertEqual(self.lock.read_text(encoding="utf-8"), "unchanged")

    def test_check_rejects_a_lock_that_differs_from_the_release(self) -> None:
        with self.assertRaisesRegex(ReleaseStateError, "doesn't match"):
            runtime_lock.check()

    def test_title_matches_the_size_of_the_vexcalibur_release(self) -> None:
        current = SemanticVersion(1, 2, 0)
        for target, kind in (
            (SemanticVersion(1, 2, 1), "fix: "),
            (SemanticVersion(1, 10, 0), "feat: "),
            (SemanticVersion(2, 0, 0), "feat!: "),
        ):
            with self.subTest(target=target):
                title = runtime_lock.change_title(current, target)
                self.assertTrue(title.startswith(kind), title)


if __name__ == "__main__":
    unittest.main()
