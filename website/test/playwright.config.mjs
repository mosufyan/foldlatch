import { defineConfig, devices } from "@playwright/test";

// The site is served exactly as the live one is: through the worker, with its real headers.
const sizes = {
  phone: { ...devices["iPhone 15"], defaultBrowserType: "chromium" },
  "phone-landscape": { ...devices["iPhone 15 landscape"], defaultBrowserType: "chromium" },
  tablet: { ...devices["iPad (gen 7)"], defaultBrowserType: "chromium" },
  "tablet-landscape": { ...devices["iPad (gen 7) landscape"], defaultBrowserType: "chromium" },
  laptop: { viewport: { width: 1440, height: 900 } },
  "tv-4k": { viewport: { width: 3840, height: 2160 } },
};
export default defineConfig({
  testDir: ".", testMatch: "*.spec.mjs", fullyParallel: true, retries: process.env.CI ? 1 : 0, reporter: process.env.CI ? "github" : "list",
  use: { baseURL: "http://127.0.0.1:8792", trace: "retain-on-failure" },
  projects: Object.entries(sizes).map(([name, use]) => ({ name, use })),
  webServer: { command: "node ../../scripts/ci/serve-site.mjs", url: "http://127.0.0.1:8792/", reuseExistingServer: !process.env.CI, env: { PORT: "8792" } },
});
