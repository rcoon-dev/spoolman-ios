# Handoff: Spoolman for iOS → Grok Build

The MVP (milestone **MVP**, issues #1–#20) is merged and is on `main`. The SwiftUI views are
compiled and tested by GitHub Actions Xcode CI (`.github/workflows/ci.yml`): the
`app-macos` job builds and tests the app unsigned on an iPhone simulator, and the `kit-linux`
job runs the license-header check and `swift test`. The Kit and its tests also run on Linux
(138 Kit tests, 21 of them contract tests against a real Spoolman 0.27.1). A hands-on simulator
or device walkthrough is still worth doing for UI and accessibility details.

## What the MVP covers

| Area | What |
|---|---|
| Project | Xcode project, xcconfig, Info.plist ATS, icon, header check, CI in `.github/workflows/` |
| Kit | Codable models, request bodies, JSON fixtures, formatting, `SpoolmanClient`, `ServerAddress`, errors, proxy auth, transport policy |
| Contract tests | `install-spoolman.sh`, `contract-test.sh`, basic-auth proxy, live tests |
| Servers | `ServerRegistry` (servers.json plus Keychain secrets), connection check, server form, HTTP warning |
| App shell | `AppModel`, `ServerConnection`, tabs or split, Settings, banner, toast |
| Spools | List with search, filters, sort, remaining bars, totals; detail; add (new filament and vendor on the way); edit (changed fields only) |
| Usage | Use by weight or length; reweigh with `/measure`, PATCH fallback before 0.17, confirm before a reset |
| Lifecycle | Archive, restore, delete with confirmation; accessibility text sizes |

Work on new changes the usual way: a branch and a pull request against `main`, reviewed before
merge. Never push to `main` directly and never force-push a shared branch.

## First session checklist

1. `cd SpoolmanKit && swift test`: 138 tests pass (21 contract tests skip without a server).
2. Open `Spoolman.xcodeproj` and build with destination `generic/platform=iOS Simulator`.
   Keep fixes small, on a branch.
3. Signing: no team is set in the repo. For a device build, copy `Config/Local.example.xcconfig`
   to `Config/Local.xcconfig` (git-ignored) and set `DEVELOPMENT_TEAM` to your own Apple Team ID.
   Change the bundle id there too if `dev.rcoon.spoolman` is taken. Simulator builds and CI use
   `CODE_SIGNING_ALLOWED=NO`.
4. Run `scripts/install-spoolman.sh` and `scripts/contract-test.sh` on the Mac (needs Python
   3.10+ and `uv` or `python3 -m venv`). 21 tests should pass. On macOS the proxy test also
   sends a `WWW-Authenticate` challenge; if it misbehaves, note it in an issue.
5. Point the simulator at a real Spoolman (`http://<host>:7912`). Walk it: add server, list,
   search, add a spool with a new filament, use by weight and by length, put back, reweigh
   (normal, heavier than full), edit, archive, restore, delete, switch servers.
6. Device pass: VoiceOver, Dynamic Type at AX5, dark mode, iPad split view and shortcuts
   (⌘N new, ⌘U use, ⇧⌘W reweigh, ⌘E edit, ⌘, settings), Keychain persistence across launches,
   plain-HTTP warning on an `http://` server.

## Extra fields checklist (simulator)

Needs a Spoolman with extra fields defined (Settings, Extra fields in the web client) for
spools, filaments, and vendors, one of each type: text, integer, float, integer range, float
range, datetime, boolean, choice, multi choice. Give one a unit and one a default.

1. Add Spool: the spool extra fields appear in the server's order, with units beside numbers and
   defaults filled in. Fill each type, save, and check the detail shows them as the web client does.
2. Add Spool with a new filament and a new vendor: filament and vendor extra fields appear, and
   the vendor ones only when "New vendor…" is chosen. Check them in the web client.
3. Edit Spool: change one extra field, empty another, leave the rest. Save. Only those change,
   and the emptied one is gone. Save stays disabled until something changes.
4. Type "abc" in a number field, "1.5" in an integer field, or a range whose start is above its
   end: the problem shows and nothing is sent.
5. Spool detail: filament and vendor extra fields show under the spool's, with Set/Edit Extra
   Fields. Edit them, save, and check the detail updates.
6. Datetime: set, change, and clear (switch off). Boolean: Yes, No, Not set.

## Design decisions

- ATS allows plain HTTP for IP literals, `.local`, single-label names, and `*.ts.net`
  (`NSAllowsLocalNetworking` plus the `ts.net` exception domain). Other hosts over plain HTTP,
  including a private home DNS suffix such as `*.home.arpa` or `*.lan`, are blocked with
  guidance: use HTTPS, an IP address, or a `.local` name. Plain HTTP gets an orange per-server
  warning; Tailscale a soft note.
- Proxy auth is HTTP Basic or one custom header. Cloudflare Access's two-header service tokens
  are not supported yet. Redirects are never followed.
- App name "Spoolman", an original placeholder icon, and Spoolman's orange accent.
- The list requests 100 spools at a time (including archived) and, if that is the whole server,
  filters and sorts on the device. Larger servers use server-side filters and sorting and load
  more pages as the user scrolls ( `SpoolPager` ). Spoolman's spool endpoint has no free-text search,
  so search scans pages on the device. Default sort is newest.
- Extra fields can be edited (#2 on this repo). ExtraFieldsDraft (SpoolmanKit) holds the form
  state for one entity's extra fields: create forms start each field at its default_value, edit
  forms start from the stored values and send only changed keys (an emptied field is sent as
  null, which clears it; PATCH merges extra per key). Values are JSON-encoded strings.
  Unknown field types are shown but not edited.
- Reweigh is computed locally as a preview and for servers older than 0.17 (PATCH fallback).
  Servers 0.17+ use `PUT /measure`; a contract test checks all three agree.
- Archive does not ask (reversible). Delete, forget server, and a reweigh that resets the
  initial weight do.
- "Save anyway" is allowed after a failed connection check.
- Only the selected server is live. The list refreshes on open, on foreground, and by pull.
- CI does not run contract tests.

## Simulator checklist: import from SpoolmanDB

- Add Spool → New filament → Import from external catalog. Search for a manufacturer and
  material, open a result, go back (results stay), and use Load more.
- Choose a filament whose manufacturer is already a vendor: the vendor is selected. Choose an
  unknown manufacturer: check both "create vendor" and "without a vendor". Cancel and verify
  that nothing was saved.
- Import a single-colour filament with missing temperatures, then a multi-colour filament.
  Check that imported values stay as given, edit the colours and direction, and switch to a
  single colour. Save and check the filament in Spoolman.
- Change the material by hand and check that typical material values still fill in.
- With the server started with `EXTERNAL_DB_URL=` and a fresh data directory, or with the
  device offline, check the unavailable message, Try again, and manual entry.

## Needs the human

- Xcode signing and any App Store or TestFlight steps.
- Real-device testing.

## Later milestone

#21 QR/barcode scanning · #22 websocket live updates · #23 widgets · #24 NFC · #25 currencies ·
#26 labels · #27 filament and vendor management · #28 extra field editing · #29 SpoolmanDB
import (implemented) · #30 paging · #31 App Intents · #32 undo. Epics #33–#41 group the issues.

## Simulator checklist: paged spool list

1. Connect to a Spoolman server with more than 250 spools. The list opens with the first 100;
   scrolling to the end loads the next pages without duplicate rows, until the footer shows the
   final total.
2. Search for text that only occurs on an old spool, and search for text that matches nothing.
   Change each sort option and combine vendor, material, location, and "Show archived" filters.
3. Load several pages, pull to refresh, and confirm the list returns to the first page.
4. Open a spool from a later page, edit it, archive it, restore it, and delete another one.
   On iPad, change a filter while a detail is open and confirm the detail stays available.
5. Go offline while scrolling to the end of a loaded page; the footer shows an error and
   "Try Again", which loads the page when the server is reachable again.
6. Connect to a server with fewer than 100 spools and confirm the list behaves as before.

## Known rough edges

- On Linux, `URLSession` hangs on a 401 with `WWW-Authenticate: Basic`, so the contract proxy
  omits the challenge there (`--no-challenge`). The iOS client declines challenges and sends
  credentials itself.

## Ready-to-paste Grok Build prompt

```text
You are working in rcoon-dev/spoolman-ios, an iOS app (SwiftUI, @Observable, iOS 17,
iPhone and iPad, Swift 5 mode) for a self-hosted Spoolman server. Read AGENTS.md and
docs/HANDOFF-grok-build.md first. The MVP is on main and builds in GitHub Actions Xcode CI.

1. Start from main and create a branch for your change.
2. Run `cd SpoolmanKit && swift test` (138 tests should pass; 21 contract tests skip).
3. Build with:
   xcodebuild -project Spoolman.xcodeproj -scheme Spoolman \
     -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
   Fix any compile error in Spoolman/Views/** and Spoolman/Model/**. Keep the fixes small,
   source-only, with the license header on any new file, and commit often. Do not change
   SpoolmanKit behaviour to make a view compile unless a Kit test proves it.
4. Run the app tests (scheme Spoolman, `test` action) and ./scripts/check-headers.sh.
5. If Python 3.10+ is available, run scripts/install-spoolman.sh ~/opt/spoolman-0.27.1 and
   SPOOLMAN_HOME=~/opt/spoolman-0.27.1 scripts/contract-test.sh (21 tests should pass).
6. Push your branch and open a PR against main listing what you changed and anything you
   could not verify. Never merge, never push to main, never force-push a shared branch.
   Keep secrets out of logs. Do not add NSAllowsArbitraryLoads.
7. Report: build result, test counts, each file you changed, and open questions.
```

## Live updates over the websocket (issue #1)

While the app is in the foreground, `ServerConnection` runs a `LiveUpdates` loop (SpoolmanKit,
`Live/`) on the root websocket `<base>/api/v1/`. Spoolman 0.27.1 refuses `/api/v1` without the
trailing slash. The root socket carries spool, filament, vendor, and setting events shaped
`{type: added|updated|deleted, resource, date, payload}`. A spool event carries the full spool,
so the list and detail are patched in place; a deleted spool leaves the list, and an open detail
then says "Spool not found". Spoolman does not re-send spools when their filament or vendor
changes, so those events reload the spool list and catalog. A currency setting event updates the
currency. The upgrade request carries the saved proxy header or Basic credentials and sends no
`Origin` header (Spoolman trusts handshakes without one). Drops reconnect with backoff from 1 s
up to 30 s, and a reconnect reloads because missed events are not replayed. Leaving the
foreground closes the socket. Failures stay quiet; pull to refresh is still the fallback.

Simulator check (needs Xcode; not done on Linux):

1. Run the app in the simulator against a Spoolman 0.27.x and open the spool list.
2. In Spoolman's web UI, use, edit, archive, add, and delete a spool. The list and an open
   detail should change without pulling to refresh. Delete the spool whose detail is open: the
   detail should say "Spool not found".
3. Rename a filament used by a spool in the web UI; the spool rows should pick up the new name.
4. Background the app, change a spool, and return: the list refreshes and live updates resume.
5. Stop Spoolman, then start it again: the app reconnects on its own and catches up.
6. Repeat step 2 through a reverse proxy that requires Basic auth or a custom header, and with a
   base path.
7. iPad split view: change the selected spool elsewhere and watch the detail column.

Linux note: swift-corelibs-foundation's `URLSessionWebSocketTask` does not complete the
websocket handshake on Linux, so the contract test uses a small POSIX-socket websocket client
(`Tests/SpoolmanKitTests/POSIXWebSocket.swift`) there. On macOS it uses the URLSession transport.
The contract proxy (`scripts/basic-auth-proxy.py`) does not forward websocket upgrades, so proxy
headers on the upgrade are checked by unit tests only.

## Undo the last use or reweigh (#5)

1. Log a use by weight on a spool. After the sheet closes, the toast offers **Undo** for
   10 seconds (30 with VoiceOver or Switch Control). Tap it and check the detail and list restore
   the previous weight. Repeat with length and with **Put back**.
2. Reweigh a spool and undo it. Then reweigh above a full spool, confirm the reset, and undo:
   both the initial weight and the used weight return to what they were.
3. Log two changes: only the second can be undone. Let the toast expire and check it disappears.
4. Change the spool from the web client during the undo window, then tap Undo: the app refuses
   and shows the current weights. Turn off the network and check that an error appears.
5. Check the toast on iPhone and iPad, in dark mode, with large Dynamic Type and with VoiceOver.

## Multiple currencies and locale-aware prices (#9)

`CurrencyFormatter` in SpoolmanKit formats and parses prices with the server's
`GET /setting/currency` value and the device locale. Each saved server's last currency is kept
in `currencies.json` beside `servers.json`, keyed by server and address, so switching servers
shows that server's currency immediately. A missing or invalid code shows plain localized
numbers. `ServerConnection.currency` remembers every change, including a direct assignment.
The currency contract test is `CurrencyContractTests.swift`.

Simulator check (needs Xcode; not done on Linux):

1. Save two Spoolman servers, one set to EUR and one to JPY. Switch between them and open a
   spool: filament price, price per kg, spool price, remaining value and all price fields should
   show only that server's currency, including right after launch and when the server is offline.
2. Set the device region to Germany, Japan and Switzerland and check the symbols, separators and
   price input. In Germany, `12,50` should save as 12.5.
3. Change a server's currency in Spoolman's web UI and pull to refresh. Set an invalid code
   through the API and confirm prices show plain numbers and Settings says the currency is unknown.
4. Open Edit on a spool that has a price without changing it: Save should stay disabled.

## Filament and vendor management

- iPhone has Filaments and Vendors tabs between Spools and Settings. On iPad, the bar at the
  bottom of the sidebar switches between Spools, Filaments and Vendors.
- Both screens list, search, sort, pull to refresh, create, edit and delete. Logic is in
  `CatalogDrafts.swift`, `CatalogFilter.swift`, `CatalogManagement.swift` and
  `CatalogDetailModel.swift` in SpoolmanKit. `Spoolman/Model/CatalogObservation.swift` redraws
  the views when that state changes.
- `CatalogExtraFieldsSection` in `Spoolman/Views/Catalog/CatalogDetailView.swift` shows the
  filament's or vendor's extra fields and opens the extra-fields editor from #17
  (`EditExtraFieldsView`), then reloads the detail.
- Prices use the existing `connection.price(_:)`.

Simulator checklist:

1. On iPhone and iPad, open Filaments and Vendors, search, filter, sort and pull to refresh.
   Switch servers and confirm the other server's catalog appears.
2. Create a vendor, then create a filament for that vendor, including with a new inline vendor.
   Edit every field, switch between single and multiple colours, and clear optional fields.
3. Try to delete a filament used by an active spool and one used only by an archived spool:
   Delete is disabled and the detail explains why. Delete or reassign the spools, then delete it.
4. Cancel a delete confirmation and confirm nothing changes. Delete a vendor that has filaments
   and confirm its filaments and spools remain without a vendor.
5. Edit a filament used by a spool and check that the spool list and spool detail show the change.
   Check the existing add-spool and settings flows still work.

## Epic batch handoff

Branch `epic/later-batch-1` combines PRs #16 (websocket live updates, issue #1), #17 (extra
fields, #2), #18 (SpoolmanDB import, #3), #19 (paging, #4), #20 (undo, #5), #21 (currencies, #9)
and #22 (filament and vendor screens, #11) into one epic PR against `main`.

1. Check out `epic/later-batch-1`.
2. Build: `xcodebuild -project Spoolman.xcodeproj -scheme Spoolman -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
3. Test: `xcodebuild -project Spoolman.xcodeproj -scheme Spoolman -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO build test`
   (pick another installed iPhone simulator if iPhone 16 is missing; list them with `xcrun simctl list devices available`).
4. Run the combined simulator checklist: "First session checklist", "Extra fields checklist
   (simulator)", "Simulator checklist: import from SpoolmanDB", "Simulator checklist: paged spool
   list", "Live updates over the websocket (issue #1)", "Undo the last use or reweigh (#5)",
   "Multiple currencies and locale-aware prices (#9)" and "Filament and vendor management" above.
   Also open a filament and a vendor detail, tap Set/Edit Extra Fields, save, and check the detail
   shows the new values. On a server with more than 100 spools, change a spool in the web UI and
   check the paged list updates in place.
5. Fix only real Xcode build or test issues, and commit them to `epic/later-batch-1`. Do not merge
   into `main`.

## Home and Lock Screen widgets (issue #7)

Branch `feat/widgets`, based on `main`. Adds a `SpoolmanWidget` WidgetKit extension (embedded in
the app) with **Pinned Spool** (configurable with an `AppIntentConfiguration` spool picker) and
**Lowest Spools**, each in small and medium Home Screen sizes and the circular, rectangular and
inline Lock Screen families.

- The snapshot model, its JSON file store, lowest-spool selection, percent, staleness and
  updated-ago text, the `spoolman://` link format and the reload throttle are in
  `SpoolmanKit/Sources/SpoolmanKit/Widgets/` and tested on Linux.
- `Spoolman/Model/WidgetSnapshotSync.swift` writes `widget-snapshot.json` into the App Group
  container about a second after spools load or change (reload, use, reweigh, edit, archive,
  delete, live updates, filament or vendor edits, server rename). On a large (paged) server it
  reads all spools from the server, because the loaded pages are only part of the list. It skips
  the write when nothing changed and the file is under 15 minutes old, and reloads widgets at
  most every 10 seconds, with a trailing reload so the last change is not lost.
- The app registers the `spoolman` URL scheme. `spoolman://spool/<id>?server=<saved server id>`
  switches to that server if needed and opens the spool; `spoolman://spools` opens the list.

### App Group and signing (important)

App Groups need a **paid Apple Developer Program membership**. A free Personal Team cannot use
them, so signing for a device with a free team fails on the App Group entitlement. The group id
is `SPOOLMAN_APP_GROUP = group.$(SPOOLMAN_BUNDLE_ID)` in `Config/Spoolman.xcconfig` (default
`group.dev.rcoon.spoolman`), overridable in the git-ignored `Config/Local.xcconfig`. Both
entitlements files (`Spoolman/Spoolman.entitlements`, `SpoolmanWidget/SpoolmanWidget.entitlements`)
use `$(SPOOLMAN_APP_GROUP)`, and both Info.plists pass it to the code as `SpoolmanAppGroup`.
When the container is unavailable, the app skips writing and the widgets show "Open Spoolman to
set up widgets"; Settings > Widgets says whether this build can share data with the widgets.
No Team ID is committed.

### Simulator and device checklist: widgets

1. Build: `xcodebuild -project Spoolman.xcodeproj -scheme Spoolman -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
   and check `Spoolman.app/PlugIns/SpoolmanWidget.appex` exists.
2. Test: `xcodebuild -project Spoolman.xcodeproj -scheme Spoolman -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO build test`.
3. Run the app in the simulator against a Spoolman with a few spools. Open Settings and note what
   the Widgets section says. Unsigned simulator builds may or may not get the App Group
   container; if it says widgets are not set up, run on a simulator or device signed with a paid
   team for the rest.
4. Touch and hold the Home Screen, add **Pinned Spool** (small and medium) and **Lowest Spools**
   (small and medium). Edit Pinned Spool and pick a spool; check the ring, percent, remaining
   weight and "Updated ..." line.
5. Add both widgets to the Lock Screen in circular, rectangular and inline styles and check they
   are legible.
6. Log use or reweigh a spool in the app and check the widgets update within a few seconds.
   Change a spool in the web UI while the app is open and check the live update reaches the
   widgets.
7. Tap a pinned widget and check the app opens that spool (iPhone: pushed on the Spools tab;
   iPad: selected in the split view). Tap a row of Lowest Spools (medium) and check it opens that
   spool. With two servers saved, switch servers in the app, then tap a widget made for the other
   server and check the app switches back.
8. Archive or delete the pinned spool and check the widget's message or archived mark.
9. Leave the app closed for more than 6 hours (or set the clock forward) and check the widgets
   mark the data as old.
10. On a server with more than 100 spools, check Lowest Spools shows the true lowest spools, not
    only ones from the first page.
11. Switch to another server and check the widgets follow the selected server.
12. With a paid team, build and run on a device and repeat steps 4 to 7.
