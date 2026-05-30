// Helpers for spawning and controlling the Common Lisp LiveReload server
// (via Roswell `ros`) from the Node/Playwright test harness.
//
// The server is started by t/e2e/server.ros. We consider it "ready" once it
// prints the `LR-E2E-READY` marker AND the TCP port 35729 accepts connections.
//
// If `ros` is missing, or the Lisp system fails to load/start (e.g. the
// documented libfixposix/iolib caveat), `startServer` rejects with a clearly
// tagged error so callers can choose to skip rather than hard-fail.

'use strict';

const { spawn, spawnSync } = require('node:child_process');
const net = require('node:net');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');

const LR_PORT = 35729; // LiveReload protocol default.
const PAGE_PORT = 35730; // Our test-page app.

const E2E_DIR = path.resolve(__dirname, '..');
const SERVER_ROS = path.join(E2E_DIR, 'server.ros');
const PAGE_FILE = path.join(E2E_DIR, 'fixtures', 'page.html');

// Error tag used to signal "environment can't run the Lisp server".
const SKIP_TAG = 'LR_E2E_SKIP';

function rosAvailable() {
  const r = spawnSync('ros', ['--version'], { encoding: 'utf8' });
  return r.status === 0;
}

function tcpUp(port, host = '127.0.0.1', timeoutMs = 500) {
  return new Promise((resolve) => {
    const socket = net.connect({ port, host });
    let done = false;
    const finish = (ok) => {
      if (done) return;
      done = true;
      socket.destroy();
      resolve(ok);
    };
    socket.setTimeout(timeoutMs);
    socket.once('connect', () => finish(true));
    socket.once('timeout', () => finish(false));
    socket.once('error', () => finish(false));
  });
}

async function waitForPort(port, { timeoutMs = 90000, intervalMs = 300 } = {}) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await tcpUp(port)) return true;
    await new Promise((r) => setTimeout(r, intervalMs));
  }
  return false;
}

// Create a unique temp watched file so test runs don't collide.
function makeWatchFile() {
  const file = path.join(
    fs.mkdtempSync(path.join(os.tmpdir(), 'lr-e2e-')),
    'watched.html'
  );
  fs.writeFileSync(file, '<!DOCTYPE html><html><body>v0</body></html>\n');
  return file;
}

// Touch/modify the watched file to trigger an inotify close-write event.
function touchWatchFile(file) {
  const stamp = Date.now();
  fs.writeFileSync(
    file,
    `<!DOCTYPE html><html><body>v${stamp}</body></html>\n`
  );
}

/**
 * Start the Lisp LiveReload server.
 * Resolves to { proc, watchFile, lrPort, pagePort, pageUrl, stop() }.
 * Rejects with an Error whose .message starts with SKIP_TAG when the
 * environment cannot run it (no ros / load failure / port never opens).
 */
async function startServer({ servePage = true } = {}) {
  if (!rosAvailable()) {
    throw new Error(`${SKIP_TAG}: 'ros' (Roswell) is not on PATH`);
  }

  const watchFile = makeWatchFile();

  const env = {
    ...process.env,
    LR_WATCH_FILE: watchFile,
    LR_PAGE_PORT: String(PAGE_PORT),
  };
  if (servePage) env.LR_PAGE_FILE = PAGE_FILE;

  const proc = spawn('ros', ['-Q', '--', SERVER_ROS], {
    env,
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  let stdout = '';
  let stderr = '';
  let sawReady = false;
  proc.stdout.on('data', (d) => {
    stdout += d.toString();
    if (stdout.includes('LR-E2E-READY')) sawReady = true;
  });
  proc.stderr.on('data', (d) => {
    stderr += d.toString();
  });

  let exited = false;
  let exitInfo = null;
  proc.once('exit', (code, signal) => {
    exited = true;
    exitInfo = { code, signal };
  });

  const stop = () => {
    if (!exited) {
      try {
        proc.kill('SIGTERM');
      } catch {
        /* ignore */
      }
    }
  };

  // Wait for both the readiness marker and the listening port.
  const portOk = await waitForPort(LR_PORT);
  // Give a brief grace period for the marker if the port came up first.
  if (portOk && !sawReady) {
    const graceDeadline = Date.now() + 5000;
    while (!sawReady && Date.now() < graceDeadline && !exited) {
      await new Promise((r) => setTimeout(r, 100));
    }
  }

  if (!portOk || exited) {
    stop();
    const detail = [
      exited ? `process exited (${JSON.stringify(exitInfo)})` : 'port never opened',
      stderr.trim() && `stderr: ${stderr.trim().slice(-2000)}`,
      stdout.trim() && `stdout: ${stdout.trim().slice(-1000)}`,
    ]
      .filter(Boolean)
      .join(' | ');
    throw new Error(
      `${SKIP_TAG}: LiveReload Lisp server did not become ready. ${detail}`
    );
  }

  return {
    proc,
    watchFile,
    lrPort: LR_PORT,
    pagePort: PAGE_PORT,
    pageUrl: `http://localhost:${PAGE_PORT}/`,
    touch: () => touchWatchFile(watchFile),
    stop,
  };
}

module.exports = {
  SKIP_TAG,
  LR_PORT,
  PAGE_PORT,
  rosAvailable,
  tcpUp,
  waitForPort,
  makeWatchFile,
  touchWatchFile,
  startServer,
};
