// Playwright config for the LiveReload E2E suite.
//
// Each spec starts/stops its own Lisp server (see lib/server.js), so there is
// no global webServer here. We keep workers serialized to 1 because every spec
// binds the fixed LiveReload protocol port (35729).

'use strict';

const { defineConfig, devices } = require('@playwright/test');

module.exports = defineConfig({
  testDir: __dirname,
  testMatch: '**/*.spec.js',
  fullyParallel: false,
  workers: 1, // port 35729 is a singleton resource
  forbidOnly: !!process.env.CI,
  retries: 0,
  reporter: [['list']],
  timeout: 120000, // generous: includes ros/quicklisp startup
  expect: { timeout: 20000 },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
});
