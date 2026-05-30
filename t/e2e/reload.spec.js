// Full end-to-end browser test (Chromium headless).
//
//   1. Navigate to the test page served by the Lisp harness. The page
//      includes <script src="http://localhost:35729/livereload.js">.
//   2. Wait for the official LiveReload client to connect (it logs
//      "LiveReload is connected" and exposes window.LiveReload).
//   3. Modify the watched file on disk (inotify close-write).
//   4. Assert the browser performs a full-page reload within a timeout.
//
// Each spec manages its own Lisp server so it can skip gracefully when the
// environment cannot run it, and fail loudly when the server is up but no
// reload happens.

'use strict';

const { test, expect } = require('@playwright/test');
const { startServer, SKIP_TAG } = require('./lib/server');

test.describe('LiveReload browser reload', () => {
  let server;

  test.beforeAll(async () => {
    try {
      server = await startServer({ servePage: true });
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

  test('changing the watched file reloads the page', async ({ page }) => {
    test.skip(!server, 'Lisp server unavailable');

    // Collect console output so we can detect the connection log.
    const consoleLines = [];
    page.on('console', (msg) => consoleLines.push(msg.text()));

    await page.goto(server.pageUrl, { waitUntil: 'load' });
    await expect(page.locator('#marker')).toHaveText(/LiveReload E2E Test Page/);

    // Wait for the LiveReload client to actually connect. The official client
    // both logs "LiveReload is connected" and assigns window.LiveReload. We
    // wait on whichever signal appears first.
    await expect
      .poll(
        async () => {
          const connectedLog = consoleLines.some((l) =>
            /LiveReload is connected/i.test(l)
          );
          const hasGlobal = await page.evaluate(
            () => typeof window.LiveReload !== 'undefined'
          );
          return connectedLog || hasGlobal;
        },
        { timeout: 20000, message: 'LiveReload client never connected' }
      )
      .toBe(true);

    // Set up a reload detector: the next full-page load event.
    const reloaded = page.waitForEvent('load', { timeout: 20000 });

    // Trigger the change. Give the socket a beat to be fully live first.
    await page.waitForTimeout(500);
    server.touch();

    // Assert the page reloaded.
    await reloaded;

    // After reload the marker should still be present (sanity that we landed
    // back on the same served page rather than an error).
    await expect(page.locator('#marker')).toHaveText(/LiveReload E2E Test Page/);
  });
});
