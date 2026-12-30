# Stickerize Beta for internal TestFlight

Use the standard Stickerize scheme with the [beta build settings](Config/HiddenStateBeta.xcconfig) applied only to the beta archive. Personal builds and the beta must keep separate libraries. The beta starts empty. Use sample stickers for testing and keep any existing installation and backups intact.

| Setting | Internal beta |
| --- | --- |
| iOS app | `country.stickerize.ios.beta` |
| Embedded extensions | Append `.MessagesExtension`, `.Keyboard` and `.ShareExtension` |
| App Group for all four | `group.country.stickerize.ios.beta` |
| Messages import URL | `stickerize-hs-beta://import` |
| Name on device | Stickerize Beta |
| Support | [stickerize.country/support/](https://stickerize.country/support/) |
| Privacy | [stickerize.country/privacy/](https://stickerize.country/privacy/) |

## Build and verify

Use a separate, restricted working directory outside this repository. Run from the folder containing Stickerize.xcodeproj. Set WORK to that directory and TEAM_ID to the intended Hidden State developer team. Keep keys and profiles outside the project.

1. In Apple Developer, register the beta App Group and assign it to each explicit beta App ID. Check all four profiles authorize that exact group. Enabling the capability alone can produce an empty list.
2. Set a new build number for subsequent uploads. Supply signing settings for each target using local Xcode settings or an external configuration that includes the beta file.
3. Archive the Release configuration. For local inspection without signing, add `CODE_SIGNING_ALLOWED=NO` and stop before export.

```sh
xcodebuild -project Stickerize.xcodeproj -scheme Stickerize -configuration Release \
  -destination 'generic/platform=iOS' -xcconfig Config/HiddenStateBeta.xcconfig \
  DEVELOPMENT_TEAM="$TEAM_ID" -archivePath "$WORK/Stickerize.xcarchive" archive
python3 scripts/verify-internal-beta.py "$WORK/Stickerize.xcarchive"
```

4. Export using the App Store Connect method with **TestFlight Internal Only** selected. With an export options plist, use `method=app-store-connect`, `destination=export`, `testFlightInternalTestingOnly=true` and `manageAppVersionAndBuildNumber=false`. Verify the exported IPA before any upload.

```sh
python3 scripts/verify-internal-beta.py "$WORK/Stickerize.ipa" --team "$TEAM_ID"
```

5. Use the matching iOS beta record in App Store Connect. Confirm processing succeeds and the build is shown as internal only before assigning it to a manually managed internal group. Keep tester invitations separate from the upload. Expire the build in TestFlight to withdraw it.

## What to test

Use the [read-only Mac export](../README.md#bringing-a-directly-installed-library-into-testflight) for a directly installed library. In Beta, try **Choose Files** or **+ → Files** with [the synthetic collection](samples/legacy-collection.zip). Check that cancellation leaves the library unchanged. Confirm one top-level PNG and one animated GIF inside Ocean. Rename a sticker and import the same ZIP again. The edits should stay and no duplicates should appear. Test **+ → Export Collection** and open the saved file on another installation. The storage section under the keyboard icon shows total stickers and folders.

Import a ZIP with nested folders and an animated GIF. Stop and resume the import without closing the sheet. Check sticker order and search. Try Messages and the Share extension. In Settings, add the Stickerize Beta keyboard and switch to it with the globe. With Full Access off, browse stickers, tap ABC to type, and return to Stickers. Turn suggestions off and check that the grid stops matching words. If comfortable granting Full Access, copy a sticker and paste it in a chat that supports images. Turn access off again when finished. Use sample content in any feedback.
