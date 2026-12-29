# Spoolman for iOS: agent instructions

Durable rules for coding agents working in this repo. `docs/HANDOFF-grok-build.md` has the
current state and the first-session checklist.

## What this is

An iPhone and iPad client for a self-hosted Spoolman server (https://github.com/Donkie/Spoolman):
servers, spools, filaments and vendors (enough to create a spool), usage by weight or length,
reweighing, archive and delete. It talks only to Spoolman's REST API under `<server>/api/v1`
(tested against Spoolman 0.27.1). Never change Spoolman itself; API gaps become issues in this
repo.

## Invariants

1. **Secrets.** A proxy password or custom header value goes only in the Keychain and only in a
   request header. Never in a URL, a log, UserDefaults, a file, or an error message.
2. **Confirm before destructive actions.**
   - Deleting a spool.
   - Forgetting a server.
   - A reweigh that resets the initial weight (reading above a full spool).
   Archive is reversible and does not ask.
3. **ATS.** `NSAllowsLocalNetworking` plus the `ts.net` exception domain (plain HTTP,
   with subdomains). Never `NSAllowsArbitraryLoads`. Servers added with plain HTTP show a
   per-server warning (`TransportSecurity.warning`). Other public hosts over HTTP are blocked.
4. **Logic lives in SpoolmanKit**, with tests that pass under `swift test` on Linux.
   Apple-only code sits behind `#if canImport(...)`. The app layer is views and Apple frameworks.
5. **License header** on every Swift, shell, and Python file (`scripts/check-headers.sh`):
   ```
   // Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
   // no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
   ```
6. **Redirects are never followed** and the session has no shared credential storage, so a proxy
   credential can't travel to another host.

## Git workflow

- Never commit to `main` by hand, never force-push shared stack branches.
- A push to `main` that does not already change `MARKETING_VERSION` or
  `CURRENT_PROJECT_VERSION` in `Config/Spoolman.xcconfig` gets one follow-up
  commit from `.github/workflows/version.yml`. That commit raises the minor
  version and the build number by one, authored as `shikkie`, and skips CI.
  Phone builds of `main` use that new version.
- One branch and one PR per issue chunk, stacked. The PR body names its base and `Closes #N`.
- CI lives in `.github/workflows/` and runs on every push and pull request.
- Source-only changes: the owner builds in Xcode himself. Don't commit built products.

## Build and test

```sh
# Kit: runs on Linux and macOS.
cd SpoolmanKit && swift test            # contract tests skip without SPOOLMAN_CONTRACT_URL

# Contract tests against a real Spoolman (see docs/contract-tests.md).
scripts/install-spoolman.sh ~/opt/spoolman-0.27.1    # once
SPOOLMAN_HOME=~/opt/spoolman-0.27.1 scripts/contract-test.sh

# App (macOS, Xcode 16+): scheme Spoolman.
xcodebuild -project Spoolman.xcodeproj -scheme Spoolman \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

./scripts/check-headers.sh
```

On a Linux box without SwiftUI, type-check the model layer with
`swiftc -typecheck -swift-version 5 -I SpoolmanKit/.build/x86_64-unknown-linux-gnu/debug/Modules Spoolman/Model/*.swift`
(after `swift build` in `SpoolmanKit`), and `swiftc -parse` on each view file.

Build settings: iOS 17, iPhone and iPad, Swift 5 mode. `SPOOLMAN_BUNDLE_ID`
(`dev.rcoon.spoolman`) lives in `Config/Spoolman.xcconfig`, where `DEVELOPMENT_TEAM` is left empty.
`Config/Local.xcconfig` (git-ignored, see `Local.example.xcconfig`) overrides them; set your own
Apple Team ID there to sign for a device. The project
uses synchronized folder groups, so a new Swift file under `Spoolman/` needs no project edit.

## Layout

- `SpoolmanKit/Sources/SpoolmanKit/`
  - `Models/`: Codable mirrors of Spoolman's `Spool`, `Filament`, `Vendor`, `ExtraField`, info,
    plus request bodies (`SpoolCreate`, `SpoolPatch` with `PatchField`, `SpoolUse`).
    Explicit `CodingKeys` everywhere; extra values are JSON-encoded strings.
  - `Client/`: `SpoolmanClient` (one method per route), `ServerAddress` (bare host gets port
    7912; keeps a base path), `TransportSecurity`, `ProxyAuth`, `SpoolmanError` (`userMessage` is
    safe to show).
  - `Servers/`: `ServerRegistry` (servers.json plus Keychain secrets), `SecretStore`,
    `ConnectionCheck`, `ServerDraft`, `ServerFeatures` (version gates, `/measure` is 0.17+).
  - `Drafts/`: form logic, one type per form: `SpoolDraft` and `FilamentDraft` (create),
    `SpoolEditDraft`, `UseDraft`, `ReweighPlan`, `MaterialDefaults`.
  - `Presentation/`: `SpoolmanFormat` (the web client's weight, length, price rules),
    `FilamentMath`, `SpoolFilter` (search, filters, sort, totals).
- `SpoolmanKit/Tests/SpoolmanKitTests/`: unit tests on JSON fixtures captured from a real
  Spoolman (`Fixtures/`, refreshed with `scripts/capture-fixtures.py`), `StubProtocol`, and
  `ContractTests` (live).
- `Spoolman/Model/`: `AppModel` (servers, selection, live connection) and `ServerConnection`
  (client, info, currency, spools, catalog, banner, notice).
- `Spoolman/Views/`: `RootView` (tabs or split), `Spools/`, `Servers/`, `Settings/`, `Common/`.

## Patterns

- Actions go through `connection.perform { ... }`, which turns failures into the banner. Put the
  server's returned spool back with `connection.upsert(_:)`, then `connection.announce("...")`
  (toast, haptic, VoiceOver announcement).
- Forms are a Kit draft struct (text fields as strings, `problems`, `request`/`patch`) plus a
  thin view. Add rules to the draft with tests, not to the view.
- PATCH sends only changed fields; a field the user emptied is sent as `null`. Extra fields are
  never sent, so they are kept.
- `PUT /use` takes `use_weight` or `use_length`, never both. `PUT /measure` takes the gross
  weight. `ReweighPlan` mirrors the server's rules and a contract test keeps them in step.
- Both `/use` and `/measure` omit null fields in the response; the models treat them as optional.
- Only the selected server is live.

## Spoolman facts worth knowing

- No auth of its own; a reverse proxy may add it (Basic or one header here).
- `X-Total-Count` is on list responses. Errors: `{"message"}` for 400, 403, 404; FastAPI
  `{"detail": [...]}` for 422. Deleting a filament that spools still use is a 403.
- `GET /setting/currency` returns a JSON-encoded string (`"\"EUR\""`).
- Weight display follows the web client: grams under 1000 g, otherwise kg to one decimal.
