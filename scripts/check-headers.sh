#!/bin/bash
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# Fails when a Swift, shell, or Python source file does not carry the license header.
cd "$(dirname "$0")/.." || exit 1
missing=0
while IFS= read -r file; do
  [ -f "$file" ] || continue
  if ! head -n 5 "$file" | grep -q "See LICENSE."; then
    echo "missing license header: $file"
    missing=1
  fi
done < <(git ls-files --cached --others --exclude-standard '*.swift' '*.sh' '*.py')
exit $missing
