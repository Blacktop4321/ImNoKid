"""Offline checks. Never install packages, pair a device or start XCTest."""
from contextlib import redirect_stderr, redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

WINDOWS = Path(__file__).resolve().parents[1] / "windows"
spec = importlib.util.spec_from_file_location("finder", WINDOWS / "Find-Speed-Helper.py")
finder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finder)
ORIGINAL = "com.chrismack.locus.nativespeed.xctrunner"
RESIGNED = "org.tests.renamed"
DISPLAY = {"CFBundleDisplayName": "Locus Speed Helper"}


class HelperTests(unittest.TestCase):
    def test_matches_id_or_display_name(self):
        self.assertEqual(finder.find_helper({ORIGINAL: {}}), ORIGINAL)
        apps = {"com.chrismack.locus": {"CFBundleDisplayName": "RimoSpoof"}, RESIGNED: DISPLAY}
        self.assertEqual(finder.find_helper(apps), RESIGNED)
        self.assertEqual(finder.find_helper({ORIGINAL: DISPLAY}), ORIGINAL)

    def test_reject_missing_ambiguous_or_unusable_matches(self):
        for apps in (None, [], {}, {RESIGNED: None}, {"--help": DISPLAY}, {RESIGNED: DISPLAY, ORIGINAL: {}}):
            with self.subTest(apps=apps), self.assertRaises(ValueError):
                finder.find_helper(apps)

    def invoke(self, arguments, version=finder.PIN, apps=None, fail_at=None):
        commands = []

        def fake_process(command, **kwargs):
            self.assertEqual(command[:3], [sys.executable, "-P", "-m"])
            self.assertTrue(kwargs["check"])
            commands.append(command[3:])
            if command[4] == fail_at:
                raise subprocess.CalledProcessError(17, command)
            return subprocess.CompletedProcess(command, 0, stdout=json.dumps(apps).encode("utf-8"))

        with patch.object(finder, "installed_version", return_value=version), \
             patch.object(subprocess, "run", side_effect=fake_process), \
             redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            return finder.main(arguments), commands

    def test_check_only_has_no_side_effects(self):
        self.assertEqual(self.invoke(["--check-only"], version="11.0"), (0, []))

    def test_bad_id_and_old_python_fail_before_install(self):
        self.assertEqual(self.invoke(["--launch", "--runner-bundle-id", "bad id"], version=None), (1, []))
        with patch.object(sys, "version_info", (3, 10, 0)):
            self.assertEqual(self.invoke(["--launch"], version=None), (1, []))

    def test_discovery_mount_and_launch_with_pinned_package(self):
        code, commands = self.invoke(["--launch"], apps={RESIGNED: DISPLAY})
        self.assertEqual(code, 0)
        self.assertEqual(commands, [
            [finder.PACKAGE, "apps", "list", "--type", "User"],
            [finder.PACKAGE, "mounter", "auto-mount"],
            [finder.PACKAGE, "developer", "dvt", "xcuitest", RESIGNED,
             "--env", "USE_PORT=8100", "--env", "USE_IP=127.0.0.1",
             "--env", "WDA_PRODUCT_BUNDLE_IDENTIFIER=" + RESIGNED],
        ])

    def test_explicit_bundle_skips_discovery_and_installs_only_pinned_version(self):
        code, commands = self.invoke(["--launch", "--runner-bundle-id", RESIGNED], version="10.1")
        self.assertEqual(code, 0)
        self.assertEqual(commands[0], ["pip", "install", "pymobiledevice3==11.24.0"])
        self.assertEqual([cmd[1] for cmd in commands], ["install", "mounter", "developer"])

    def test_failure_stops_at_first_error(self):
        for fail_at in ("install", "apps", "mounter", "developer"):
            with self.subTest(fail_at=fail_at):
                code, commands = self.invoke(["--launch"], version=None, apps={ORIGINAL: {}}, fail_at=fail_at)
                self.assertEqual(code, 17)
                self.assertEqual(commands[-1][1], fail_at)


PWSH = shutil.which("pwsh")


@unittest.skipUnless(os.name == "posix" and PWSH, "needs PowerShell Core and POSIX stubs")
class BootstrapTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="native speed kit ")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.kit = self.base / "windows"
        self.bin = self.base / "bin"
        self.bin.mkdir()
        self.local = self.base / "Local App Data"
        shutil.copytree(WINDOWS, self.kit)

    def stub(self, name, code):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + code + "\n")
        path.chmod(0o700)

    def check(self):
        env = dict(os.environ, PATH=str(self.bin), LOCALAPPDATA=str(self.local))
        return subprocess.run([PWSH, "-NoProfile", "-File", str(self.kit / "Start-Native-Speed.ps1"),
                               "-CheckOnly"], capture_output=True, text=True, env=env, timeout=20)

    def test_older_and_missing_interpreters_fail_cleanly(self):
        self.stub("py.exe", "exit 1")
        self.stub("python.exe", "echo 3.10.0; exit 1")
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("3.10.0", result.stdout)
        self.assertIn("3.12", result.stderr)

    def test_fallback_when_py_is_broken_and_default_is_old(self):
        self.stub("py.exe", "echo 'No Python found' >&2; exit 1")
        self.stub("python.exe", "echo 3.10.0; exit 1")
        (self.bin / "python3.exe").symlink_to(sys.executable)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("No packages installed or device commands run", result.stdout)

    def test_private_runtimes_without_system_python(self):
        for path in (self.kit / ".venv/Scripts/python.exe", self.kit / "runtime/python.exe",
                     self.local / "RimoSpoof/Python/python.exe"):
            with self.subTest(path=path):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.symlink_to(sys.executable)
                result = self.check()
                path.unlink()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("Launcher checks passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
