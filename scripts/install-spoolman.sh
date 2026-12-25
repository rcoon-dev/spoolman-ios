#!/usr/bin/env bash
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# Installs an unmodified Spoolman release into a directory you own, for contract tests:
#
#   scripts/install-spoolman.sh ~/opt/spoolman-0.27.1
#
# Downloads the official release zip (which includes the built web client), checks its SHA-256,
# and creates a Python venv inside it with `pip install -r requirements.txt`. Nothing system-wide.
set -euo pipefail
version=${SPOOLMAN_VERSION:-0.27.1}
sha256=${SPOOLMAN_SHA256:-77ba10fa505a42cef606eabec1a7c9a5b93c51dc40067456a29a7d9480ef27d6}
dest=${1:?usage: install-spoolman.sh DEST_DIR}
python=${PYTHON:-python3}

mkdir -p "$dest"
cd "$dest"
if [[ ! -f spoolman/main.py ]]; then
    curl -fsSL -o spoolman.zip "https://github.com/Donkie/Spoolman/releases/download/v$version/spoolman.zip"
    if command -v sha256sum > /dev/null; then
        echo "$sha256  spoolman.zip" | sha256sum -c -
    else
        echo "$sha256  spoolman.zip" | shasum -a 256 -c -
    fi
    unzip -q spoolman.zip
    rm spoolman.zip
fi
if [[ ! -x .venv/bin/uvicorn ]]; then
    if command -v uv > /dev/null; then
        uv venv -q -p "$python" .venv
        VIRTUAL_ENV=$PWD/.venv uv pip install -q -r requirements.txt
    else
        "$python" -m venv .venv
        .venv/bin/pip install -q -r requirements.txt
    fi
fi
echo "Spoolman $version ready in $dest"
