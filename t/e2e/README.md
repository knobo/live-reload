# LiveReload end-to-end tests

Automated E2E tests for the Common Lisp LiveReload server, driven from Node
with [Playwright](https://playwright.dev/) (Chromium headless) and the
[`ws`](https://www.npmjs.com/package/ws) client.

## What is tested

| Spec | What it verifies | Browser? |
| --- | --- | --- |
| `ws.spec.js` | LiveReload protocol v7 handshake (client hello -> server hello), then a watched-file change triggers a `{"command":"reload",...}` broadcast. Fast and deterministic. | no |
| `reload.spec.js` | A real Chromium page that includes `livereload.js` connects, and a watched-file change causes a full browser reload. | yes |

Both specs spin up and tear down their own Lisp server (`server.ros`).

## How it works

`server.ros` (a Roswell script modeled on `t/t/test-simple.ros`):

1. `(ql:quickload :live-reload)` (loading the worktree's `live-reload.asd`).
2. `(live-reload-ws:start-live-reload)` — listens on the protocol default
   port **35729**: `ws /livereload`, `GET /livereload.js`, `GET /`.
3. Creates + registers a temp watched file with `(live-reload:add ...)`
   (inotify `close-write`).
4. Optionally serves the test page (`fixtures/page.html`) on port **35730**;
   that page pulls in `http://localhost:35729/livereload.js`.
5. Prints `LR-E2E-READY ...` and idles until the Node harness kills it.

`lib/server.js` spawns that script via `ros`, waits for both the readiness
marker and TCP port 35729, then exposes `touch()` (rewrite the watched file to
fire inotify) and `stop()` (SIGTERM the child).

## Prerequisites

- **Roswell** (`ros`) with an SBCL and Quicklisp; the `live-reload` system
  and its dependencies must be loadable.
- **libfixposix** dev headers/lib may be required by the inotify/iolib stack
  on some machines (Debian/Ubuntu: `sudo apt-get install libfixposix-dev`).
  If the Lisp server cannot load/start, both specs **skip** with a clear
  message rather than failing.
- **Node** (v18+; tested on v24).
- **Chromium for Playwright** (browser spec only):

  ```sh
  npx playwright install chromium
  ```

## Running

From the repository root:

```sh
npm install
npx playwright install chromium   # once, for the browser spec

npm test                # both specs
npm run test:ws         # protocol smoke test only (no browser needed)
npm run test:browser    # browser reload test only
```

## Skip vs. fail semantics

- If `ros` is missing, or the Lisp server fails to load/start, or port 35729
  never opens, the affected spec **skips** (non-fatal) with the reason logged.
- If the server **does** start but the expected handshake / reload does not
  occur, the test **fails loudly** — that is a real regression.
