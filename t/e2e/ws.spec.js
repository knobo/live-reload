// Lightweight, browser-free protocol smoke test for the LiveReload server.
//
// Speaks the official LiveReload protocol v7 directly over a raw WebSocket:
//   1. connect to ws://localhost:35729/livereload
//   2. send the client hello
//   3. assert the server hello arrives
//   4. modify the watched file on disk (inotify close-write)
//   5. assert a {"command":"reload", ...} message is broadcast
//
// This spec spins up and tears down its own Lisp server so it is fully
// self-contained and deterministic.

'use strict';

const { test, expect } = require('@playwright/test');
const WebSocket = require('ws');
const { startServer, SKIP_TAG } = require('./lib/server');

const CLIENT_HELLO = JSON.stringify({
  command: 'hello',
  protocols: [
    'http://livereload.com/protocols/official-7',
    'http://livereload.com/protocols/official-8',
    'http://livereload.com/protocols/2.x-origin-version-negotiation',
  ],
  ver: '2.0.0',
});

// Read one message off the socket that satisfies `predicate`, or time out.
function waitForMessage(ws, predicate, timeoutMs) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error(`timed out after ${timeoutMs}ms waiting for message`));
    }, timeoutMs);
    function onMessage(data) {
      const text = data.toString();
      let parsed;
      try {
        parsed = JSON.parse(text);
      } catch {
        return; // ignore non-JSON frames
      }
      if (predicate(parsed)) {
        clearTimeout(timer);
        ws.off('message', onMessage);
        resolve(parsed);
      }
    }
    ws.on('message', onMessage);
  });
}

test.describe('LiveReload WebSocket protocol', () => {
  let server;

  test.beforeAll(async () => {
    try {
      server = await startServer({ servePage: false });
    } catch (err) {
      if (String(err.message).startsWith(SKIP_TAG)) {
        test.skip(true, err.message);
        return;
      }
      throw err;
    }
  });

  test.afterAll(async () => {
    if (server) server.stop();
  });

  test('handshake + file-change broadcasts a reload', async () => {
    test.skip(!server, 'Lisp server unavailable');

    const ws = new WebSocket(`ws://localhost:${server.lrPort}/livereload`);

    await new Promise((resolve, reject) => {
      ws.once('open', resolve);
      ws.once('error', reject);
    });

    // 1. Server should reply to our hello with its own hello.
    const helloPromise = waitForMessage(
      ws,
      (m) => m.command === 'hello',
      10000
    );
    ws.send(CLIENT_HELLO);
    const hello = await helloPromise;

    expect(hello.command).toBe('hello');
    expect(hello.serverName).toBe('LiveReload 2');
    expect(Array.isArray(hello.protocols)).toBe(true);
    expect(hello.protocols).toContain(
      'http://livereload.com/protocols/official-7'
    );

    // 2. Touch the watched file -> expect a reload broadcast.
    const reloadPromise = waitForMessage(
      ws,
      (m) => m.command === 'reload',
      15000
    );
    // Small delay so the watch is fully registered before we write.
    await new Promise((r) => setTimeout(r, 300));
    server.touch();

    const reload = await reloadPromise;
    expect(reload.command).toBe('reload');
    expect(typeof reload.path).toBe('string');
    expect(reload.path.length).toBeGreaterThan(0);

    ws.close();
  });
});
