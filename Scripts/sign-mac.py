#!/usr/bin/env python3
"""Sign a private development build using a matching installed Apple identity."""
import datetime
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def sign(bundle, profile):
    contents = bundle / "Contents"
    bundle_id = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleIdentifier"]
    data = profile.read_bytes()
    info = plistlib.loads(subprocess.check_output(["security", "cms", "-D"], input=data))
    require("OSX" in info["Platform"] and info.get("ProvisionedDevices"),
            "Use a macOS development profile that includes this Mac.")
    require(info["ExpirationDate"] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
            "The development profile has expired.")
    team, = info["TeamIdentifier"]
    prefix, = info["ApplicationIdentifierPrefix"]
    app_id = f"{prefix}.{bundle_id}"
    allowed = info["Entitlements"]

    def matches(pattern):
        return pattern == app_id or (pattern.endswith(".*") and app_id.startswith(pattern[:-1]))

    require(allowed.get("com.apple.developer.team-identifier") == team and
            matches(allowed.get("com.apple.application-identifier", "")) and
            any(matches(group) for group in allowed.get("keychain-access-groups", [])),
            "The profile does not authorize the Spool app ID and Keychain group.")
    installed = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    # codesign accepts a certificate's SHA-1 fingerprint as an unambiguous identity.
    fingerprints = {hashlib.sha1(cert).hexdigest().upper() for cert in info["DeveloperCertificates"]}
    identity = next((key for key in re.findall(r'([A-F0-9]{40}) "Apple Development:', installed)
                     if key in fingerprints), None)
    require(identity, "No installed Apple Development identity matches this profile.")
    entitlements = {
        "com.apple.application-identifier": app_id,
        "com.apple.developer.team-identifier": team,
        "keychain-access-groups": [app_id],
    }
    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / "Spool.entitlements"
        path.write_bytes(plistlib.dumps(entitlements))
        (contents / "embedded.provisionprofile").write_bytes(data)
        subprocess.run(["codesign", "--force", "--sign", identity, "--timestamp=none", "--options", "runtime",
                        "--entitlements", str(path), str(bundle)], check=True)


if __name__ == "__main__":
    sign(Path(sys.argv[1]), Path(sys.argv[2]))
