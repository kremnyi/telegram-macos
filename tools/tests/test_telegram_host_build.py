import contextlib
import importlib.util
import io
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

BUILD = Path(__file__).resolve().parents[2] / "packages/TelegramHost/build.py"
spec = importlib.util.spec_from_file_location("telegram_host_build", BUILD)
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


@unittest.skipIf(os.name == "nt", "the helper belongs to Linux")
class WebHelperTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.bin, self.crate, self.output = (self.root / name for name in ("bin", "webkit", "output"))
        for path in (self.bin, self.crate, self.output):
            path.mkdir()
        self.command("cargo", 'echo "$@" > arguments; mkdir -p target/release; echo helper > target/release/loom-webkit; chmod +x target/release/loom-webkit')
        for patch in (mock.patch.object(build, "WEBKIT", self.crate), mock.patch.dict(os.environ, {"PATH": f"{self.bin}:/usr/bin:/bin"})):
            patch.start()
            self.addCleanup(patch.stop)

    def command(self, name, script):
        (self.bin / name).write_text(f"#!/bin/sh\n{script}\n")
        (self.bin / name).chmod(0o755)

    def build(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            build.build_web_helper(self.output, 3)
        return errors.getvalue()

    def test_the_helper_lies_beside_the_program(self):
        self.command("pkg-config", '[ "$*" = "--atleast-version=2.40 webkit2gtk-4.1" ]')
        self.assertEqual(self.build(), "")
        self.assertTrue(os.access(self.output / "loom-webkit", os.X_OK))
        self.assertEqual((self.crate / "arguments").read_text().split(), ["build", "--locked", "--release", "--jobs", "3"])

    def test_the_build_goes_on_without_webkit(self):
        self.command("pkg-config", "exit 1")
        self.assertIn("libwebkit2gtk-4.1-dev", self.build())
        with mock.patch.dict(os.environ, {"PATH": str(self.root)}):
            self.assertIn("libwebkit2gtk-4.1-dev", self.build())
        self.assertEqual(list(self.output.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
