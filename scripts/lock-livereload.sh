#!/bin/sh
# lock-livereload.sh — (re)generate scripts/livereload.lock from the currently
# vendored static/js/livereload.js.
#
# Records the pinned upstream version and the SHA-256 of the vendored bundle.
# Run this after intentionally changing the vendored client (e.g. after
# scripts/fetch-livereload.sh), then commit the updated lock file.
#
# Usage:
#   scripts/lock-livereload.sh                 # keep existing/default version
#   LIVERELOAD_VERSION=4.0.2 scripts/lock-livereload.sh   # set the version

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

LOCK_FILE="$ROOT/scripts/livereload.lock"
FILE="$ROOT/static/js/livereload.js"

[ -f "$FILE" ] || { echo "error: missing $FILE" >&2; exit 1; }

# Version: env override > existing lock > built-in default.
DEFAULT_VERSION=2.3.0
if [ -n "${LIVERELOAD_VERSION:-}" ]; then
  VERSION=$LIVERELOAD_VERSION
elif [ -f "$LOCK_FILE" ]; then
  VERSION=$(sed -n 's/^version=//p' "$LOCK_FILE" | head -n1)
  [ -n "$VERSION" ] || VERSION=$DEFAULT_VERSION
else
  VERSION=$DEFAULT_VERSION
fi

if command -v sha256sum >/dev/null 2>&1; then
  SHA=$(sha256sum "$FILE" | cut -d' ' -f1)
else
  SHA=$(shasum -a 256 "$FILE" | cut -d' ' -f1)
fi

cat > "$LOCK_FILE" <<EOF
# livereload.js pin — managed by scripts/lock-livereload.sh
# upstream: https://github.com/livereload/livereload-js (MIT)
version=$VERSION
sha256=$SHA
EOF

echo "Wrote $LOCK_FILE (version=$VERSION sha256=$SHA)" >&2
