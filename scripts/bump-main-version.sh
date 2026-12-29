#!/bin/bash
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# On main, raise the minor version and the build number when this commit did not
# already change them. With BUMP_AND_PUSH=1, commit that change and push it.
# The commit message includes [skip ci] so the bump does not start another run.
set -euo pipefail
cd "$(dirname "$0")/.."
file=Config/Spoolman.xcconfig

if ! git rev-parse --verify HEAD^ >/dev/null 2>&1; then
  echo "no parent commit; leaving the version alone"
  exit 0
fi
parent=$(git rev-parse HEAD^1)

read_pair() {
  local rev=$1
  git show "$rev:$file" | awk '
    /^MARKETING_VERSION = / { marketing = $3 }
    /^CURRENT_PROJECT_VERSION = / { build = $3 }
    END { print marketing, build }
  '
}

read -r old_marketing old_build <<< "$(read_pair "$parent")"
read -r new_marketing new_build <<< "$(read_pair HEAD)"
if [[ $old_marketing != "$new_marketing" || $old_build != "$new_build" ]]; then
  echo "version already changed in this commit ($old_marketing ($old_build) -> $new_marketing ($new_build))"
  exit 0
fi

major=${new_marketing%%.*}
minor=${new_marketing#*.}
minor=${minor%%.*}
minor=$((minor + 1))
bumped_marketing="${major}.${minor}"
bumped_build=$((new_build + 1))

python3 - "$file" "$bumped_marketing" "$bumped_build" << 'PY'
import pathlib, sys
path, marketing, build = sys.argv[1:]
file = pathlib.Path(path)
text = file.read_text()
def replace(line_key, value, source):
    lines = []
    found = False
    for line in source.splitlines(keepends=True):
        if line.startswith(line_key + " = "):
            lines.append(f"{line_key} = {value}\n")
            found = True
        else:
            lines.append(line)
    if not found:
        raise SystemExit(f"missing {line_key}")
    return "".join(lines)
text = replace("MARKETING_VERSION", marketing, text)
text = replace("CURRENT_PROJECT_VERSION", build, text)
file.write_text(text)
PY

echo "version ${new_marketing} (${new_build}) -> ${bumped_marketing} (${bumped_build})"
if [[ ${BUMP_AND_PUSH:-} != 1 ]]; then
  exit 0
fi

git config user.name shikkie
git config user.email shikkie@users.noreply.github.com
git add "$file"
git commit -m "Bump version to ${bumped_marketing} (${bumped_build}) [skip ci]"
git push origin HEAD:main
