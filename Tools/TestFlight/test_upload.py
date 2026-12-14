"""Exercise the deployment gate without Apple credentials or network calls."""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import upload


class UploadTests(unittest.TestCase):
    def setUp(self):
        sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(sandbox.cleanup)
        self.root = Path(sandbox.name)
        app = self.root / "MathCLI.xcarchive/Products/Applications/Math Zen.app"
        app.mkdir(parents=True)
        self.info = app / "Info.plist"
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": upload.BUNDLE}))
        secret = subprocess.check_output([
            "/usr/bin/openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
        ], text=True)
        environment = patch.dict(os.environ, {
            "GITHUB_REPOSITORY": "Schaafd/math_cli_iOS", "GITHUB_EVENT_NAME": "push",
            "GITHUB_REF": "refs/heads/testflight/internal", "RUNNER_TEMP": str(self.root),
            "GITHUB_STEP_SUMMARY": str(self.root / "summary"), "ASC_PRIVATE_KEY": secret,
            "ASC_KEY_ID": "ABC123DEFG", "ASC_ISSUER_ID": "12345678-1234-1234-1234-123456789012",
        })
        environment.start()
        self.addCleanup(environment.stop)
        self.commands = []
        real_run = subprocess.run

        def fake_export(args, **kwargs):
            if args[0] == "/usr/bin/openssl":
                return real_run(args, **kwargs)
            self.assertEqual(args[:2], ["xcodebuild", "-exportArchive"])
            self.assertNotIn("ASC_PRIVATE_KEY", os.environ)
            self.assertFalse(any(secret in arg for arg in args))
            key = Path(args[args.index("-authenticationKeyPath") + 1])
            self.assertEqual(key.stat().st_mode & 0o777, 0o600)
            self.assertEqual(key.read_text().strip(), secret.strip())
            self.commands.append(key)
            if self.fail_export:
                raise subprocess.CalledProcessError(1, "xcodebuild")

        self.fail_export = False
        mock = patch.object(upload.subprocess, "run", side_effect=fake_export)
        mock.start()
        self.addCleanup(mock.stop)

    def test_upload(self):
        upload.upload()
        self.assertEqual(len(self.commands), 1)
        self.assertFalse(self.commands[0].exists())
        self.assertIn("Uploaded", (self.root / "summary").read_text())

    def test_failed_upload_also_cleans_up(self):
        self.fail_export = True
        with self.assertRaises(subprocess.CalledProcessError):
            upload.upload()
        self.assertFalse(self.commands[0].exists())
        self.assertFalse((self.root / "summary").exists())

    def test_reject_unsafe_sources_and_bad_credentials(self):
        for name, bad in [
            ("GITHUB_EVENT_NAME", "pull_request"), ("GITHUB_REPOSITORY", "someone/fork"),
            ("GITHUB_REF", "refs/heads/main"), ("ASC_KEY_ID", "../bad"),
            ("ASC_ISSUER_ID", ""), ("ASC_PRIVATE_KEY", ""),
            ("ASC_PRIVATE_KEY", "-----BEGIN PRIVATE KEY-----\ninvalid"),
        ]:
            with self.subTest(name=name), patch.dict(os.environ, {name: bad}), self.assertRaises(SystemExit):
                upload.upload()
        self.assertFalse(self.commands)
        self.assertFalse(list(self.root.rglob("*.p8")))

    def test_wrong_bundle(self):
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.example.other"}))
        with self.assertRaisesRegex(SystemExit, "bundle ID"):
            upload.upload()
        self.assertFalse(self.commands)

    def test_reject_external_distribution(self):
        options = plistlib.loads(upload.OPTIONS.read_bytes())
        options["testFlightInternalTestingOnly"] = False
        path = self.root / "external.plist"
        path.write_bytes(plistlib.dumps(options))
        with patch.object(upload, "OPTIONS", path), self.assertRaisesRegex(SystemExit, "internal"):
            upload.upload()
        self.assertFalse(self.commands)


if __name__ == "__main__":
    unittest.main()
