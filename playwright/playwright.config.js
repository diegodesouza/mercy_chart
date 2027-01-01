const { defineConfig, devices } = require('@playwright/test');

module.exports = defineConfig({
  testDir: './mercy_chart.spec.js',
  testMatch: /(?!(.*\.js\.map)/,
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 2 : 0,
  workers: 1,
  timeout: 120 * 1000,
  use: {
    ...devices['Desktop Chrome'],
    trace: 'on-first-retry',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
  webServer: {
    command: 'cd build/web && python3 -m http.server 8080',
    url: 'http://127.0.0.1:8080',
    reuseExistingServer: true,
    timeout: 120 * 1000,
    readinessTimeout: 10000,
  },
});
