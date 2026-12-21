#!/bin/sh
# Prints line coverage of MemoryKit's own sources, without the tests.
# Run it in MemoryKit after `swift test --enable-code-coverage`.
set -eu
python3 - "$(swift test --show-codecov-path)" <<'PY'
import json, sys

files = [f for f in json.load(open(sys.argv[1]))["data"][0]["files"] if "/MemoryKit/Sources/" in f["filename"]]
covered = total = 0
for f in sorted(files, key=lambda f: f["filename"]):
    lines = f["summary"]["lines"]
    covered += lines["covered"]
    total += lines["count"]
    print(f'{lines["percent"]:6.1f}%  {f["filename"].split("/Sources/")[1]}')
print(f"{100 * covered / total:6.1f}%  MemoryKit, line coverage ({covered} of {total} lines)")
PY
