# Spoolman for iOS

An iPhone and iPad client for a self-hosted [Spoolman](https://github.com/Donkie/Spoolman) server,
the web service that keeps track of 3D printing filament spools. It talks to Spoolman's REST API
(`/api/v1`) and does the day-to-day spool work in a native app:

- Keep several Spoolman servers, check each connection, and switch between them.
- Browse spools with search, filters, an archived toggle, and a remaining-filament bar in the
  filament's colour.
- Add and edit spools, picking or creating the filament and vendor on the way.
- Fill in and edit extra fields (text, numbers, ranges, dates, yes/no, choices) on spools, and
  on their filaments and vendors.
- Log use by weight (g) or length (mm), or reweigh a spool on a scale and let Spoolman work out
  what was used.
- Archive, unarchive, and delete spools, with confirmation.
- Search the server's SpoolmanDB catalog to prefill a new filament, including multi-colour
  filaments, and choose an existing vendor or create a new one.

This is an independent client. It is not part of the Spoolman project and it needs no change to
Spoolman.

## Large spool lists

When a server has more than 100 spools (including archived ones), the app loads 100 spools at a
time and loads more as you scroll to the end of the list. Filters and sorting are applied by the
server, and pull-to-refresh returns to the first page. Smaller servers load all their spools at
once.

## Widgets

The app includes two WidgetKit widgets, for the Home Screen (small and medium) and the Lock
Screen (circular, rectangular, inline):

- **Pinned Spool** shows how much filament is left on one spool. Touch and hold the widget and
  choose Edit Widget to pick the spool. Until you pick one, it shows the spool with the least
  filament left.
- **Lowest Spools** lists the active spools with the least filament left.

Tapping a widget opens that spool in the app (`spoolman://spool/<id>?server=<saved server id>`).

The widgets never contact the server. The app saves a snapshot of the selected server's spools
(spool id, names, colour, remaining weight and length, remaining share, server id and time) in a
shared App Group container whenever spools load or change, and asks WidgetKit to reload the
widgets. The snapshot holds no server address and no proxy credentials. Widgets show when the
snapshot was last updated and mark it when it is more than 6 hours old.

**App Groups need a paid Apple Developer Program membership.** A free Personal Team cannot use
them, so signing the app for a device with a free team fails on the App Group entitlement. The
App Group id is `SPOOLMAN_APP_GROUP` in `Config/Spoolman.xcconfig`
(`group.$(SPOOLMAN_BUNDLE_ID)`, by default `group.dev.rcoon.spoolman`); override it in the
git-ignored `Config/Local.xcconfig`. With a paid team:

1. In the Apple Developer portal, register the App Group `group.dev.rcoon.spoolman` (or your own
   name) and enable App Groups for the app id `dev.rcoon.spoolman` and the widget's app id
   `dev.rcoon.spoolman.widget`.
2. Put your team in `Config/Local.xcconfig` (`DEVELOPMENT_TEAM = ...`), and
   `SPOOLMAN_APP_GROUP = ...` if you chose another group name.
3. Build and run the `Spoolman` scheme on the device; the widget extension is embedded in the app.

Without the App Group container (a free team, or an unsigned build where the entitlement is not
applied), the app skips writing the snapshot and the widgets show "Open Spoolman to set up
widgets". Settings shows whether this build can share data with the widgets. Unsigned simulator
builds in CI are not affected.

## Status

The MVP is on `main`: multiple servers, the spool list and detail, adding and editing spools,
logging use, reweighing, and archive, unarchive, and delete. Later features (for example QR/barcode
scanning and NFC) are not part of the MVP.

## How it talks to Spoolman

Spoolman has no login of its own; its boundary is the network. The app calls
`<server>/api/v1/...` with JSON. A server address can include a base path for a Spoolman behind a
reverse proxy (`SPOOLMAN_BASE_PATH`, for example `https://home.example.com/spoolman`). A bare host
gets Spoolman's default port, `7912`.

For a Spoolman behind a reverse proxy that asks for credentials, a server can carry HTTP Basic
credentials or one custom header (for example `Authorization: Bearer ...` or
`X-Api-Key: ...`). Those secrets live only in the iOS Keychain and are sent only as request
headers, never in a URL, a log, or settings.

While the app is in the foreground, it also listens on Spoolman's websocket (`<server>/api/v1/`).
Spools added, changed, or deleted elsewhere, for example from the web UI or another device, show
up in the list and detail right away. The same proxy credentials go on the websocket upgrade.
If the websocket cannot connect, the app keeps retrying quietly, and pull to refresh still works.
The websocket closes when the app leaves the foreground.

Most Spoolman installs are plain HTTP on a home network, so the app allows plain HTTP for
servers you add and shows a warning on each one that does not use HTTPS.

## Requirements

- Xcode 16 or later, iOS 17 or later (iPhone and iPad).
- A Spoolman server (tested against 0.27.1).

## Build

```sh
# SpoolmanKit tests (macOS or Linux):
cd SpoolmanKit && swift test && cd ..

# App, unsigned, for the iOS Simulator (macOS with Xcode 16+):
xcodebuild -project Spoolman.xcodeproj -scheme Spoolman \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

No signing team is set in the repo. To run on a device, copy `Config/Local.example.xcconfig` to
`Config/Local.xcconfig` (git-ignored) and set `DEVELOPMENT_TEAM` to your own Apple Team ID.

## License

Source-available, not open source. See [LICENSE](LICENSE):

- free personal, non-commercial use, including modifying it for yourself;
- no redistribution of modified versions, and no published forks;
- any revenue-generating use needs a paid license (contact via https://rcoon.dev).

Spoolman itself is MIT-licensed by its authors; this app contains none of its code.
