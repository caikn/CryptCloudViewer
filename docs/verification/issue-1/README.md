# Issue #1 verification

## Implemented

Browse/Locations labeling, visible Manage locations navigation, full-list visibility switches, native Edit/Done reordering, provider/backing subtitles, full-row navigation, and labeled management actions. Local is always visible. Hide only changes preferences; the existing Logout choice and recursive disconnect code remain in place.

Visibility and full order are separate fields in one `locationPreferences` keychain record. This intentionally refines the plan's two-list persistence proposal: one write prevents partial visibility/order saves. Legacy `showList` is read for migration and left untouched; missing means default/all, while an explicitly empty array means no hideable locations visible. The new store serializes async read-modify-write operations and propagates read/write failures. No credentials or connection config are part of this record.

## Automated checks — passed

Run from any working directory:

```bash
/path/to/CryptCloudViewer/tests/run-location-preferences.sh
```

The standalone Swift check target compiles the actual production `LocationPreferences.swift` with an isolated, serialized-data persistence fixture. It does not access a user's keychain or require media/framework dependencies.

Checks cover default state, legacy migration, explicit empty visibility, Local policy, normalization, reorder/hide/restore, disk round-trip/recreated store, new/deleted connections, concurrent suspended writes, and read/write failure recovery. These are persistence checks, not a live-provider authentication test.

`git diff --check` and localization JSON validation passed.

## Build verification — passed

Xcode 27.2 (27B52), Debug, arm64, unchanged deployment target 17.6:

```bash
xcodebuild -workspace CryptCloudViewer.xcworkspace -scheme CryptCloudViewer \
  -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/CryptCloudViewer-issue-1-device-build \
  CODE_SIGNING_ALLOWED=NO build
```

Unsigned device build succeeded. This is a compile/link check, not installation on a physical device.

The initial simulator build from the repository failed because `library/install/lib/libcrypto.a` contains device-only objects. Simulator dependencies were rebuilt in `/tmp/CryptCloudViewer-issue-1-simulator/`, with copies of the app/framework sources and projects; repository device libraries and build scripts were not overwritten. OpenSSL used `iossimulator-arm64-xcrun`; libssh used static `ssh` only (avoid parallel targets writing the same archive); libaribcaption/FFmpeg used simulator SDK and arm64. The isolated simulator workspace then built successfully.

Simulator installation uses an ad-hoc signed build (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO`). An unsigned simulator app initially showed the preference error alert because keychain entitlements were missing. Rebuilding with normal simulator signing fixed that environment problem without changing app error handling.

Local logs:
- `/tmp/CryptCloudViewer-issue-1-device-build.log`
- `/tmp/CryptCloudViewer-issue-1-simulator-build-final.log`
- `/tmp/CryptCloudViewer-issue-1-simulator-sign.log`

## Simulator walkthrough — complete

Dedicated disposable simulator: **CryptCloudViewer Issue 1**, iPhone 18 Pro, iOS 27.2, UUID `A1C21420-8B18-4944-A805-CC1FE6B46ABA`. App version 2.3.1, build 192.

Disposable connections only: two WebDAV connections (**DAV A**, **DAV B**) against a local read-only fixture (`tests/fixtures/webdav_server.py`, credentials `fixture`/`fixture`, bound to `127.0.0.1`), plus an encrypted **Vault** (CryptRclone) whose backing location is DAV A. No real provider accounts or credentials were used. The fixture password is a throwaway local value, not a secret.

Driven through Device Hub (`com.apple.dt.Devices`) accessibility actions and screenshots. The operator approved foreground control (`--restore-window`) for navigation-bar and toggle taps that Device Hub cannot deliver in the background.

Steps verified:

1. Browse shows title **Browse**, a Locations section, Add new storage, Manage locations, Local, Playlist, and a labeled Settings control.
2. Added DAV A, DAV B, and Vault. Browse renders each with a provider subtitle; Vault additionally shows `Backing location: DAV A` and `DAV A:/vault`, with no credentials or opaque IDs. (`browse-three-connections.png`)
3. Manage locations lists all connections with per-row visibility switches and labeled Manage buttons; Local shows “Always visible” with no switch. (`manage-three-connections.png`)
4. Hid DAV A via its switch (no long press). DAV B and Vault stayed on. (`manage-dav-a-hidden.png`) Browse then omitted DAV A while keeping Vault. (`browse-dav-a-hidden.png`)
5. Opened Vault while its backing DAV A was hidden: the encrypted browser loaded and the fixture log showed an authenticated (401 → credentialed) request, proving the hidden parent's authentication and config survived hiding. (`vault-open-parent-hidden.png`)
6. Relaunched: DAV A stayed hidden; order preserved. (`browse-after-relaunch.png`)
7. Entered Edit, reordered the full list including hidden DAV A (moved Vault above DAV B), and restored DAV A with its switch. (`manage-edit-reordered.png`) Browse reflected the new order with DAV A restored. (`browse-reordered-restored.png`) Reordered + restored state survived another relaunch.
8. Hid all three hideable connections. (`manage-all-hidden.png`) Browse showed Local only, with Add new storage, Manage locations, Playlist, and Settings all reachable. (`browse-all-hidden.png`)
9. Relaunched in the all-hidden state: Browse still showed **Local only** — confirming the explicit-empty-visibility persistence fix (the legacy empty-list "show all" bug). Restored DAV A and it returned to its saved position directly after Local. (`browse-restored-position.png`)
10. Dynamic Type: at `accessibility-extra-extra-extra-large`, Browse, Manage locations, and Edit mode wrap text without clipping. (`browse-accessibility-text.png`, `manage-accessibility-text.png`, `edit-local-accessibility-text.png`)

Accessibility tree (VoiceOver semantics): visibility controls expose `switch <name>, <provider>` with on/off values, management entries expose labeled `Manage <name>` buttons, Edit mode exposes `Reorder <name>` with Move up/Move down actions, and decorative provider icons are excluded. A full human VoiceOver audio pass and precise 44 × 44 pt measurement on real hardware are still advisable but the semantics are present.

## Acceptance criteria — result

- [x] Hide and restore without long press or tutorial (switches in Manage locations).
- [x] Hiding preserves authentication and dependent encrypted connections (Vault opened with DAV A hidden; authenticated fixture request observed).
- [x] Visibility and full order survive relaunch, including the all-hideable-hidden (Local-only) state.
- [x] Browsing opens the selected location; Playlist and Settings remain reachable.
- [x] Dynamic Type wraps without clipping; VoiceOver labels, switch states, and reorder actions present in the accessibility tree.
- [x] Screenshots of Browse, mixed visible/hidden management, Edit mode, all-hidden, and restore attached.

Residual (hardware-only) follow-up: human VoiceOver audio pass and physical 44 × 44 pt touch-target measurement. The existing swipe Logout flow was left unexercised to avoid deleting the disposable connections mid-walkthrough; its code path is unchanged from the shipping app.

## Fixture

`tests/fixtures/webdav_server.py` is a localhost-only, read-only WebDAV stub used purely for this walkthrough. `python3 tests/fixtures/webdav_server.py --check` self-verifies Basic-auth enforcement and PROPFIND Depth handling. It stores no data and is not part of the app.
