# Third-party code

## livereload.js (browser client)

`static/js/livereload.js` is the **LiveReload browser client**, third-party code
that this project vendors (checks in) and serves at `GET /livereload.js`.

- **Project:** livereload-js — https://github.com/livereload/livereload-js
- **npm package:** [`livereload-js`](https://www.npmjs.com/package/livereload-js)
- **License:** MIT (© Andrey Tarantsov and contributors)
- **Pinned version:** `2.3.0` (see `scripts/livereload.lock`)
- **Reported `Version` string in the bundle:** `2.2.2` (stale upstream string;
  the file is the published `livereload-js@2.3.0` `dist/livereload.js`,
  byte-identical to npm)

It is a generated/bundled artifact (browserify output compiled from
CoffeeScript), so it is **not edited by hand**. To change or upgrade it, use
`scripts/fetch-livereload.sh` (see below) rather than editing the file.

### Note

The vendored bundle is byte-for-byte the published `livereload-js@2.3.0`
`dist/livereload.js` — `scripts/fetch-livereload.sh --check` round-trips it
exactly. (The internal `Version` string still reads `2.2.2`, which is just a
stale constant in that upstream release.) The client supports a configurable
websocket `path` option via `window.LiveReloadOptions`; this project does not
set it and serves the websocket at the client default `/livereload`.

### Integrity

`scripts/livereload.lock` records the pinned upstream version and the SHA-256 of
the checked-in `static/js/livereload.js`. `scripts/verify-livereload.sh` checks
the checked-in file against that hash (offline; run in CI to detect accidental
or unexpected modification). `scripts/fetch-livereload.sh` re-downloads a pinned
version from npm, verifies it, and (optionally) updates the vendored file and
lock.

The MIT license text from the upstream project applies to
`static/js/livereload.js`.
