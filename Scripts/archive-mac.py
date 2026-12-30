#!/usr/bin/env python3
"""Put Spool's SwiftPM release build in Xcode Organizer for Direct Distribution."""
import argparse
import datetime
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def run(*args):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--identity", required=True, help="Apple Development certificate fingerprint")
    args = parser.parse_args()
    require(re.fullmatch(r"[a-fA-F0-9]{40}", args.identity), "Expected a certificate fingerprint.")
    root = Path(__file__).resolve().parent.parent
    source = root / "dist/Spool.app"
    require(source.is_dir(), "Run ./Scripts/build.sh first.")
    run("codesign", "--verify", "--strict", "--deep", source)
    info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
    require(info == plistlib.loads((root / "Resources/Info.plist").read_bytes())
            and info["CFBundleIdentifier"] == "app.spool.mac", "Build metadata does not match Spool.")
    require(not (source / "Contents/embedded.provisionprofile").exists(),
            "Build without a development profile before archiving.")
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    require(re.fullmatch(r"[0-9.]+", version) and build.isdecimal(), "Invalid app version or build.")
    architectures = run("lipo", "-archs", source / "Contents/MacOS/Spool").split()
    require(architectures == ["arm64"], "The release ZIP targets Apple silicon.")

    now = datetime.datetime.now(datetime.timezone.utc)
    parent = Path.home() / "Library/Developer/Xcode/Archives" / now.astimezone().date().isoformat()
    parent.mkdir(parents=True, exist_ok=True)
    archive = parent / f"Spool {version} ({build}).xcarchive"
    require(not archive.exists(), f"Archive already exists in Organizer: {archive}")
    # Finish signing before Organizer sees the archive.
    with tempfile.TemporaryDirectory(dir=parent) as work:
        staging = Path(work) / "archive"
        app = staging / "Products/Applications/Spool.app"
        app.parent.mkdir(parents=True)
        run("ditto", "--norsrc", "--noextattr", "--noacl", source, app)
        run("codesign", "--force", "--sign", args.identity, "--timestamp=none", "--options", "runtime", app)
        run("codesign", "--verify", "--deep", "--strict", app)
        report = subprocess.check_output(["codesign", "-dvvv", app], stderr=subprocess.STDOUT, text=True)
        authority = re.search(r"^Authority=(Apple Development: .+)$", report, re.MULTILINE)
        team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", report, re.MULTILINE)
        require(authority and team and "(runtime)" in report, "Use a valid Apple Development identity.")
        metadata = {
            "ArchiveVersion": 2,
            "CreationDate": now.replace(tzinfo=None),
            "Name": "Spool",
            "SchemeName": "Spool",
            "ApplicationProperties": {
                "ApplicationPath": "Applications/Spool.app",
                "Architectures": architectures,
                "CFBundleIdentifier": info["CFBundleIdentifier"],
                "CFBundleShortVersionString": version,
                "CFBundleVersion": build,
                "IconPaths": ["Applications/Spool.app/Contents/Resources/Spool.icns"],
                "SigningIdentity": authority.group(1),
                "Team": team.group(1),
            },
        }
        (staging / "Info.plist").write_bytes(plistlib.dumps(metadata))
        staging.rename(archive)
    print(archive)
    print("In Xcode Organizer, choose Distribute App → Direct Distribution.")


if __name__ == "__main__":
    main()
