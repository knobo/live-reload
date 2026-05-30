#!/bin/sh
# verify-livereload.sh — verify the vendored LiveReload client against the
# pinned SHA-256 in scripts/livereload.lock. Offline; no network access.
#
# Exits non-zero (and prints the mismatch) if static/js/livereload.js does not
# match the recorded hash, so it can gate CI against accidental or unexpected
# modification of the vendored bundle.
#
# Usage: scripts/verify-livereload.sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

LOCK_FILE="$ROOT/scripts/livereload.lock"
FILE="$ROOT/static/js/livereload.js"

[ -f "$LOCK_FILE" ] || { echo "error: missing $LOCK_FILE (run scripts/lock-livereload.sh)" >&2; exit 1; }
[ -f "$FILE" ]      || { echo "error: missing $FILE" >&2; exit 1; }

EXPECTED=$(sed -n 's/^sha256=//p' "$LOCK_FILE" | head -n1)
VERSION=$(sed -n 's/^version=//p' "$LOCK_FILE" | head -n1)
[ -n "$EXPECTED" ] || { echo "error: no sha256= in $LOCK_FILE" >&2; exit 1; }

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

ACTUAL=$(sha256 "$FILE")

if [ "$ACTUAL" = "$EXPECTED" ]; then
  echo "OK: static/js/livereload.js matches pinned livereload-js ${VERSION:-?} (sha256=$ACTUAL)."
  exit 0
fi

echo "MISMATCH: static/js/livereload.js does not match scripts/livereload.lock" >&2
echo "  expected (${VERSION:-?}): $EXPECTED" >&2
echo "  actual:                   $ACTUAL" >&2
echo "If this change is intentional, refresh the lock with scripts/lock-livereload.sh." >&2
exit 1
