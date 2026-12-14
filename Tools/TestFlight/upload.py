"""Export an approved Release archive directly to internal TestFlight."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import uuid

OPTIONS = Path(__file__).with_name("ExportOptions.plist")
BUNDLE = "com.codingzen.MathCLI"
TEAM = "GBJSTNV436"


def upload():
    private_key = os.environ.pop("ASC_PRIVATE_KEY", "").strip()
    if (os.environ.get("GITHUB_REPOSITORY") != "Schaafd/math_cli_iOS"
            or os.environ.get("GITHUB_REF") != "refs/heads/testflight/internal"
            or os.environ.get("GITHUB_EVENT_NAME") not in ("push", "workflow_dispatch")):
        raise SystemExit("Unexpected deployment source.")
    temp = Path(os.environ["RUNNER_TEMP"])
    archive = temp / "MathCLI.xcarchive"
    info = archive / "Products/Applications/Math Zen.app/Info.plist"
    if plistlib.loads(info.read_bytes()).get("CFBundleIdentifier") != BUNDLE:
        raise SystemExit("Unexpected archive bundle ID.")
    options = plistlib.loads(OPTIONS.read_bytes())
    if (options.get("teamID") != TEAM or options.get("method") != "app-store-connect"
            or options.get("signingStyle") != "automatic" or options.get("destination") != "upload"
            or options.get("testFlightInternalTestingOnly") is not True):
        raise SystemExit("Expected automatic signing for internal TestFlight only.")

    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    issuer = os.environ.get("ASC_ISSUER_ID", "").strip()
    if not re.fullmatch(r"[A-Z0-9]{10}", key_id):
        raise SystemExit("Missing or invalid ASC_KEY_ID in testflight-internal.")
    try:
        issuer = str(uuid.UUID(issuer))
    except ValueError:
        raise SystemExit("Missing or invalid ASC_ISSUER_ID in testflight-internal.") from None
    if not private_key.startswith("-----BEGIN PRIVATE KEY-----"):
        raise SystemExit("ASC_PRIVATE_KEY must contain the original .p8 file.")

    # Restrict the key to this step. No key contents in command arguments,
    # child environments, build settings, log messages or uploaded artifacts.
    with tempfile.TemporaryDirectory(dir=temp) as folder:
        key = Path(folder) / f"AuthKey_{key_id}.p8"
        key.touch(mode=0o600)
        key.write_text(private_key + "\n")
        valid = subprocess.run(
            ["/usr/bin/openssl", "ec", "-in", str(key), "-pubout", "-passin", "pass:"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if valid.returncode:
            raise SystemExit("Invalid App Store Connect signing key.")
        subprocess.run([
            "xcodebuild", "-exportArchive", "-archivePath", str(archive),
            "-exportPath", str(temp / "Distribution"), "-exportOptionsPlist", str(OPTIONS),
            "-allowProvisioningUpdates", "-authenticationKeyPath", str(key),
            "-authenticationKeyID", key_id, "-authenticationKeyIssuerID", issuer,
        ], check=True)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print("Uploaded for internal testing. Check processing in "
              "[App Store Connect](https://appstoreconnect.apple.com/apps).", file=summary)


if __name__ == "__main__":
    upload()
