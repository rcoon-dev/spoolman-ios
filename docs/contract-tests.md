# Contract tests

`SpoolmanKit/Tests/SpoolmanKitTests/ContractTests.swift` runs the Kit against a real, unmodified
Spoolman. It is skipped unless `SPOOLMAN_CONTRACT_URL` is set, so a plain `swift test` never needs
a server.

Paging is covered by `PagingContractTests.swift`: it seeds 35 spools and checks that paging returns
every spool once with the right total count, for each sort option and for combined filters, and
that a deletion between pages does not skip rows.

## Install Spoolman (once)

```sh
scripts/install-spoolman.sh ~/opt/spoolman-0.27.1
```

The script does the following (the target can be any directory, for example `$SPOOLMAN_DIR`):

1. Download the official release asset
   `https://github.com/Donkie/Spoolman/releases/download/v0.27.1/spoolman.zip`
   (SHA-256 `77ba10fa505a42cef606eabec1a7c9a5b93c51dc40067456a29a7d9480ef27d6`). The release zip
   already contains the built web client; a git checkout does not, and Spoolman refuses to start
   without it.
2. Unzip it into the target directory.
3. Create a Python venv inside it (`uv venv` when `uv` is installed, else `python3 -m venv`) and
   `pip install -r requirements.txt`. Python 3.10 to 3.14; the box used 3.13.5.

Nothing is installed system-wide. Delete the directory to remove it.

## Run

```sh
SPOOLMAN_HOME=~/opt/spoolman-0.27.1 scripts/contract-test.sh
# with a specific toolchain:
SPOOLMAN_HOME=... SWIFT=/path/to/swift scripts/contract-test.sh
```

The script:

- starts Spoolman with `uvicorn spoolman.main:app` on `127.0.0.1:17913`, with SQLite in a fresh
  temp data dir, update checks and automatic backups off, and the venv on `PATH` (Spoolman runs
  `alembic` as a subprocess for migrations);
- starts `scripts/basic-auth-proxy.py` on `127.0.0.1:17914`, a tiny reverse proxy that serves
  Spoolman under `/spoolman` and needs HTTP Basic auth or an `X-Api-Key` header (random
  credentials per run);
- runs `swift test --filter ContractTests` with `SPOOLMAN_CONTRACT_URL`,
  `SPOOLMAN_CONTRACT_PROXY_URL`, and the proxy credentials in the environment;
- serves the recorded `external_filaments.json` and `external_materials.json` fixtures on
  `127.0.0.1:17915` as the external catalog, so the tests need no internet access. Set
  `CONTRACT_LIVE_EXTERNAL_DB=1` to sync the public SpoolmanDB instead;
- starts a second Spoolman on `127.0.0.1:17916` with `EXTERNAL_DB_URL` empty (external catalog
  disabled);
- stops all servers and deletes the temp dir.

On Linux the proxy leaves out `WWW-Authenticate`, because swift-corelibs-foundation's URLSession
hangs on a 401 that carries a Basic challenge. iOS and macOS handle it; the app's session delegate
declines the challenge so the 401 comes back as "needs credentials".

## External catalog

External catalog: paged search, no matches, importing single-colour, alpha-colour and multi-colour
filaments, creating and reusing vendors, access through the proxy, and a disabled external catalog.

## What they cover

Server info, health and currency; creating a vendor, filament and spool (and the weights Spoolman
copies from the filament); creating with a remaining weight; use by weight, by length (checked
against Spoolman's formula), negative use and the floor at zero; `/measure` in its normal, reset
(heavier than full) and used-up (lighter than the tare) cases, and its refusal without an initial
weight; the use-both-fields rule; PATCH with a cleared field, price, archive and unarchive, list
filters and `X-Total-Count`; suggestions (locations, lot numbers, materials); extra fields surviving
a PATCH; delete then 404; filament and vendor lists; error shapes; and the reverse proxy (no
credentials, wrong password, Basic, custom header, wrong base path).

The websocket test connects to the root websocket (`/api/v1/`), creates, uses, and deletes a
spool, and checks that `added`, `updated`, and `deleted` spool events arrive with payloads that
match the REST responses. On Linux it uses a small POSIX-socket websocket client, because
swift-corelibs-foundation's URLSession does not complete websocket handshakes there; on macOS it
uses `URLSessionWebSocketTransport`, the transport the app uses.

ExtraFieldContractTests defines one extra field of every type (text, integer, float, integer
range, float range, datetime, boolean, choice, multi choice) on spools, filaments, and vendors,
checks the definitions decode (order, unit, default, choices, multi choice), writes values through
the create drafts and reads them back, and edits them through the edit drafts, including clearing
a value with null and leaving untouched keys alone.

## Scanning labels and barcodes

`ScanContractTests.swift` checks the lookups behind scanning against the real server. It creates a
spool and a filament, reads the payloads Spoolman prints on labels (`WEB+SPOOLMAN:S-<id>` and
`F-<id>`, in upper and lower case, and `<base>/spool/show/<id>` and `<base>/filament/show/<id>`),
and checks that each one finds the right spool or filament. It also checks that an unknown ID, and
a spool deleted after its label was printed, come back as missing. For barcodes it creates
filaments whose article number is an EAN-13, the same number with a space, and a longer number
that contains it, and checks that only the matching ones are returned. It also checks a UPC-A scan
against an article number stored without its leading zero, and a barcode no filament has. Through
the reverse proxy it checks that a label URL with the `/spoolman` base path finds the spool, and
that the same URL without the base path is treated as a label from another server.
