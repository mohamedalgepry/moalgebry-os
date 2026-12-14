#!/usr/bin/env bash
# Run the pinned upstream cleanup suite against the source produced by our .deb.
set -euo pipefail
if [[ $# != 1 ]]; then echo 'Usage: test-cleanup.sh MOALGEBRY.deb' >&2; exit 2; fi
src=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
dpkg-deb -x "$1" "$tmp/root"
cp -a "$src/upstream/tests" "$tmp/tests"
# Adjust the expected package list, and exercise the purge path with the new
# name in place of the upstream installer in the normal offline Btrfs test.
python3 - "$tmp/tests/test_live_cleanup.py" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
a='    "anduinos-installer-beta",\n    "anduinos-live-settings",'
b='    "anduinos-installer-beta",\n    "moalgebry-installer",\n    "anduinos-live-settings",'
assert s.count(a)==1
s=s.replace(a,b)
a='("anduinos-live-layers", "anduinos-installer-beta")'
assert s.count(a)==2
s=s.replace(a,'("anduinos-live-layers", "moalgebry-installer")')
p.write_text(s)
PY
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$tmp/root/usr/lib/anduinos-installer-beta:$tmp/tests${PYTHONPATH:+:$PYTHONPATH}" python3 -m unittest discover -s "$tmp/tests" -p test_live_cleanup.py -v
