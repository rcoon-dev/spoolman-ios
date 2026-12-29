#!/usr/bin/env bash
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# Runs SpoolmanKit's contract tests against a throwaway, unmodified Spoolman: SQLite in a temp
# data dir, plus a Basic-auth reverse proxy in front of it at /spoolman.
#
#   SPOOLMAN_HOME=~/opt/spoolman-0.27.1 scripts/contract-test.sh
#
# SPOOLMAN_HOME is a release install from scripts/install-spoolman.sh. SWIFT can point at a
# toolchain's `swift` binary. Never touches a real Spoolman and never prints a secret.
set -euo pipefail
home=${SPOOLMAN_HOME:?set SPOOLMAN_HOME to a Spoolman install (scripts/install-spoolman.sh)}
home=$(cd "$home" && pwd)
[[ -x $home/.venv/bin/uvicorn ]] || { echo "no venv in $home (run scripts/install-spoolman.sh)" >&2; exit 1; }
swift=${SWIFT:-swift}
root=$(cd "$(dirname "$0")/.." && pwd)
port=${CONTRACT_PORT:-17913}
proxy_port=${CONTRACT_PROXY_PORT:-17914}
work=$(mktemp -d)
pids=()
cleanup() {
    for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null || true; done
    wait 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

# Serve a recorded copy of SpoolmanDB locally so contract tests don't need internet access.
# CONTRACT_LIVE_EXTERNAL_DB=1 syncs the public SpoolmanDB instead.
external_port=$((proxy_port + 1))
disabled_port=$((proxy_port + 2))
mkdir "$work/catalog"
cp "$root/SpoolmanKit/Tests/SpoolmanKitTests/Fixtures/external_filaments.json" "$work/catalog/filaments.json"
cp "$root/SpoolmanKit/Tests/SpoolmanKitTests/Fixtures/external_materials.json" "$work/catalog/materials.json"
python3 -m http.server "$external_port" --bind 127.0.0.1 --directory "$work/catalog" > "$work/catalog.log" 2>&1 &
pids+=($!)
if [[ ${CONTRACT_LIVE_EXTERNAL_DB:-0} == 1 ]]; then
    external_url="https://donkie.github.io/SpoolmanDB/"
else
    external_url="http://127.0.0.1:$external_port/"
fi

# Spoolman runs alembic as a subprocess, so the venv must be on PATH.
(cd "$home" && PATH="$home/.venv/bin:$PATH" SPOOLMAN_DIR_DATA="$work" SPOOLMAN_DIR_LOGS="$work" \
    SPOOLMAN_DIR_BACKUPS="$work" SPOOLMAN_UPDATE_CHECK=FALSE SPOOLMAN_AUTOMATIC_BACKUP=FALSE EXTERNAL_DB_URL="$external_url" \
    exec .venv/bin/uvicorn spoolman.main:app --host 127.0.0.1 --port "$port" > "$work/spoolman.log" 2>&1) &
pids+=($!)
for _ in $(seq 1 120); do
    curl -fs "http://127.0.0.1:$port/api/v1/health" > /dev/null 2>&1 && break
    sleep 0.25
done
curl -fs "http://127.0.0.1:$port/api/v1/health" > /dev/null || {
    echo "spoolman did not start; log:" >&2; tail -n 40 "$work/spoolman.log" >&2; exit 1; }

# A second server with the external catalog turned off.
mkdir -p "$work/disabled"
(cd "$home" && PATH="$home/.venv/bin:$PATH" SPOOLMAN_DIR_DATA="$work/disabled" SPOOLMAN_DIR_LOGS="$work/disabled" SPOOLMAN_DIR_BACKUPS="$work/disabled" \
    SPOOLMAN_UPDATE_CHECK=FALSE SPOOLMAN_AUTOMATIC_BACKUP=FALSE EXTERNAL_DB_URL= \
    exec .venv/bin/uvicorn spoolman.main:app --host 127.0.0.1 --port "$disabled_port" > "$work/disabled.log" 2>&1) &
pids+=($!)
for _ in $(seq 1 120); do
    curl -fs "http://127.0.0.1:$disabled_port/api/v1/health" > /dev/null 2>&1 && break
    sleep 0.25
done
curl -fs "http://127.0.0.1:$disabled_port/api/v1/health" > /dev/null || {
    echo "Spoolman with the external catalog disabled did not start; log:" >&2
    tail -n 40 "$work/disabled.log" >&2; exit 1; }

user=contract
password=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
api_key=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
# Linux URLSession hangs on a 401 with a Basic challenge; see basic-auth-proxy.py.
challenge=()
[[ $(uname) == Linux ]] && challenge=(--no-challenge)
python3 "$root/scripts/basic-auth-proxy.py" "$proxy_port" "http://127.0.0.1:$port" "$user" "$password" "$api_key" ${challenge[@]+"${challenge[@]}"} &
pids+=($!)
sleep 0.5

version=$(curl -fs "http://127.0.0.1:$port/api/v1/info" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')
echo "spoolman $version up on :$port (proxy :$proxy_port), running contract tests"
cd "$root/SpoolmanKit"
status=0
SPOOLMAN_CONTRACT_URL="http://127.0.0.1:$port" \
SPOOLMAN_CONTRACT_EXTERNAL_DISABLED_URL="http://127.0.0.1:$disabled_port" \
SPOOLMAN_CONTRACT_PROXY_URL="http://127.0.0.1:$proxy_port/spoolman" \
SPOOLMAN_CONTRACT_PROXY_USER="$user" SPOOLMAN_CONTRACT_PROXY_PASSWORD="$password" \
SPOOLMAN_CONTRACT_PROXY_KEY="$api_key" \
    "$swift" test --filter ContractTests "$@" || status=$?
if [[ $status -ne 0 ]]; then
    echo "contract tests failed; last Spoolman log lines:" >&2
    tail -n 30 "$work/spoolman.log" >&2
fi
exit $status
