#!/usr/bin/env python3
"""Check the identity, sharing and signing of an isolated Stickerize beta on macOS."""

import argparse
import plistlib
from pathlib import Path
import subprocess
import tempfile

BUNDLE = "country.stickerize.ios.beta"
SCHEME = "stickerize-hs-beta"
GROUP = "group." + BUNDLE
EXTENSIONS = {
    "StickerizeMessages.appex": ".MessagesExtension",
    "StickerizeKeyboard.appex": ".Keyboard",
    "StickerizeShare.appex": ".ShareExtension",
}


def require(ok, message):
    if not ok:
        raise SystemExit("Check failed: " + message)


def plist(command):
    result = subprocess.run(command, capture_output=True, check=True)
    return plistlib.loads(result.stdout)


def verify(app, exported, team):
    plugins = app / "PlugIns"
    require({p.name for p in plugins.glob("*.appex")} == set(EXTENSIONS), "expected three extensions")
    require((app / "PrivacyPolicy.txt").is_file() and (app / "libwebp-LICENSE.txt").is_file(), "missing notices")
    if exported:
        require(team, "--team is required to verify a signed IPA")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    version = None
    for path, suffix in [(app, "")] + [(plugins / name, suffix) for name, suffix in EXTENSIONS.items()]:
        bid = BUNDLE + suffix
        info = plistlib.loads((path / "Info.plist").read_bytes())
        require(info.get("CFBundleIdentifier") == bid, "unexpected identity for " + path.name)
        require(info.get("CFBundleDisplayName") == "Stickerize Beta", bid + " display name")
        require(info.get("StickerizeAppGroup") == GROUP, bid + " shared library")
        require((path / "PrivacyInfo.xcprivacy").is_file(), bid + " privacy manifest")
        current = (info["CFBundleShortVersionString"], info["CFBundleVersion"])
        version = version or current
        require(current == version, bid + " mismatched version")
        if suffix in ("", ".MessagesExtension"):
            require(info.get("StickerizeImportScheme") == SCHEME, bid + " import link")
        if not suffix:
            require([s for t in info["CFBundleURLTypes"] for s in t["CFBundleURLSchemes"]] == [SCHEME],
                    "beta must have an isolated URL scheme")
            require(info.get("ITSAppUsesNonExemptEncryption") is False, "encryption declaration")
            if exported:
                require(info.get("TFInternalTestingOnly") is True, "export must be internal only")
        if exported:
            signature = plist(["codesign", "-d", "--entitlements", ":-", path])
            profile = plist(["security", "cms", "-D", "-i", path / "embedded.mobileprovision"])
            require(profile["TeamIdentifier"] == [team] and not profile.get("ProvisionedDevices")
                    and not profile.get("ProvisionsAllDevices"), bid + " distribution profile")
            for ent in (profile["Entitlements"], signature):
                require(ent.get("application-identifier") == team + "." + bid, bid + " signing identity")
                require(ent.get("com.apple.security.application-groups") == [GROUP], bid + " group entitlement")
                require(not ent.get("get-task-allow"), bid + " debugging enabled")
            require(profile["Entitlements"].get("beta-reports-active"), bid + " beta testing not enabled")
        print(bid, *current, "verified")
    print("Verified internal-only IPA" if exported else "Bundle checks only. Signing and export unchecked.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, help="Local .app, .xcarchive or exported .ipa")
    parser.add_argument("--team", help="Expected Apple Developer team ID for the signed IPA")
    args = parser.parse_args()
    if args.build.suffix == ".ipa":
        with tempfile.TemporaryDirectory() as temp:
            # Preserve executable permissions and symlinks when inspecting the signed payload.
            subprocess.run(["/usr/bin/ditto", "-x", "-k", args.build.resolve(), temp], check=True)
            apps = list((Path(temp) / "Payload").glob("*.app"))
            require(len(apps) == 1, "expected one application")
            verify(apps[0], True, args.team)
    else:
        bundle = args.build
        if bundle.suffix == ".xcarchive":
            bundle = bundle / "Products/Applications/Stickerize.app"
        verify(bundle, False, None)
