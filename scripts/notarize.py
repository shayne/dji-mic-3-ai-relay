"""Sign a universal build on an ephemeral GitHub-hosted Mac."""
import base64
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile

app = Path("build/Mic Relay.app")
archive = Path("build/Mic-Relay.zip")
team = os.environ.pop("NOTARIZATION_TEAM_ID")
apple_id = os.environ.pop("NOTARIZATION_APPLE_ID")
password = os.environ.pop("NOTARIZATION_PASS")
certificate = base64.b64decode(os.environ.pop("BUILD_CERTIFICATE_BASE64"), validate=True)
p12_password = os.environ.pop("P12_PASSWORD")


def private(*args):
    # Avoid printing command arguments on failure.
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        raise SystemExit(f"{args[0]} {args[1]} failed (exit {result.returncode})")
    return result.stdout


def run(*args):
    subprocess.run(args, check=True)


def package():
    archive.unlink(missing_ok=True)
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)


with tempfile.TemporaryDirectory() as directory:
    keychain = Path(directory) / "build.keychain-db"
    p12 = Path(directory) / "app.p12"
    key = secrets.token_hex(32)
    private("security", "create-keychain", "-p", key, keychain)
    try:
        private("security", "unlock-keychain", "-p", key, keychain)
        p12.write_bytes(certificate)
        private("security", "import", p12, "-P", p12_password, "-T", "/usr/bin/codesign", "-k", keychain)
        p12.unlink()
        private("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", key, keychain)
        chain = private("security", "list-keychains", "-d", "user").splitlines()
        paths = [line.strip().strip('"') for line in chain]
        if str(keychain) not in paths:
            private("security", "list-keychains", "-d", "user", "-s", *paths, keychain)
        ids = private("security", "find-identity", "-v", "-p", "codesigning", keychain)
        matches = re.findall(r'([0-9A-F]{40}) "Developer ID Application: .* \(([^)]+)\)"', ids)
        if len(matches) != 1 or matches[0][1] != team:
            raise SystemExit("Expected one valid Developer ID Application identity for the configured team")
        run("make", "ARCHS=arm64 x86_64", "SIGN_IDENTITY=" + matches[0][0])
    finally:
        run("security", "delete-keychain", keychain)

package()
result = json.loads(private(
    "xcrun", "notarytool", "submit", archive, "--apple-id", apple_id, "--password", password,
    "--team-id", team, "--wait", "--timeout", "20m", "--output-format", "json"
))
if result["status"] != "Accepted":
    raise SystemExit(f"Notarization {result['status']} for submission {result['id']}")
run("xcrun", "stapler", "staple", app)
run("xcrun", "stapler", "validate", app)
run("spctl", "--assess", "--type", "execute", app)
package()
