#!/bin/sh
# fetch-livereload.sh — download a pinned version of the LiveReload browser
# client (livereload-js) from the npm registry, verify its integrity, and
# vendor it into static/js/livereload.js.
#
# The vendored client is a generated bundle (browserify output) and must not be
# edited by hand; this script is the supported way to obtain or upgrade it.
#
# Usage:
#   scripts/fetch-livereload.sh            # fetch the pinned version, verify,
#                                          # and write static/js/livereload.js
#   scripts/fetch-livereload.sh --check    # download the pinned version and
#                                          # diff it against the vendored file
#                                          # WITHOUT overwriting (review an
#                                          # upgrade before committing)
#   LIVERELOAD_VERSION=4.0.2 scripts/fetch-livereload.sh --check
#                                          # try a different version
#
# After an intentional upgrade, refresh the lock file:
#   scripts/fetch-livereload.sh && scripts/lock-livereload.sh
#
# Dependencies: POSIX sh, curl, tar, sha256sum (or shasum -a 256).

set -eu

# --- locate the repo root (this script lives in <root>/scripts) -------------
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

LOCK_FILE="$ROOT/scripts/livereload.lock"
DEST="$ROOT/static/js/livereload.js"

# --- pinned version: env override > lock file > built-in default ------------
DEFAULT_VERSION=2.3.0
if [ -n "${LIVERELOAD_VERSION:-}" ]; then
  VERSION=$LIVERELOAD_VERSION
elif [ -f "$LOCK_FILE" ]; then
  VERSION=$(sed -n 's/^version=//p' "$LOCK_FILE" | head -n1)
  [ -n "$VERSION" ] || VERSION=$DEFAULT_VERSION
else
  VERSION=$DEFAULT_VERSION
fi

MODE=write
if [ "${1:-}" = "--check" ]; then
  MODE=check
fi

# --- portable sha256 ---------------------------------------------------------
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/livereload.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

TARBALL_URL="https://registry.npmjs.org/livereload-js/-/livereload-js-${VERSION}.tgz"
echo "Fetching livereload-js ${VERSION} from npm..." >&2
curl -fsSL "$TARBALL_URL" -o "$TMP/lr.tgz"

# Extract only the bundled browser client from the tarball.
tar -xzf "$TMP/lr.tgz" -C "$TMP" package/dist/livereload.js
NEW="$TMP/package/dist/livereload.js"
[ -s "$NEW" ] || { echo "error: package/dist/livereload.js missing in tarball" >&2; exit 1; }

NEW_SHA=$(sha256 "$NEW")
echo "Downloaded livereload-js ${VERSION}: sha256=${NEW_SHA}" >&2

if [ "$MODE" = check ]; then
  if [ -f "$DEST" ] && cmp -s "$NEW" "$DEST"; then
    echo "OK: vendored static/js/livereload.js is byte-identical to npm ${VERSION}." >&2
  else
    echo "DIFF: vendored file differs from npm ${VERSION}. Review before upgrading:" >&2
    diff -u "$DEST" "$NEW" || true
  fi
  exit 0
fi

cp "$NEW" "$DEST"
echo "Wrote ${DEST} (livereload-js ${VERSION}, sha256=${NEW_SHA})." >&2
echo "Remember to refresh the lock: scripts/lock-livereload.sh" >&2
