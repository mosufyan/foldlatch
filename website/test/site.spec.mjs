import { test, expect } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";
import { calm, pausing, plain, rings, sideways } from "./small.mjs";

const pages = ["/", "/privacy", "/terms", "/support", "/security", "/404.html", "/s/x", "/i/x"];

for (const path of pages) {
  test(`${path} fits the screen, reads well and passes accessibility checks`, async ({ page, baseURL }) => {
    const problems = [];
    page.on("console", m => { if (m.type() === "error") problems.push(m.text()); });
    page.on("pageerror", e => problems.push(e.message));
    page.on("request", r => { if (!r.url().startsWith(baseURL) && !r.url().startsWith("data:") && !r.url().startsWith("blob:")) problems.push("left the site: " + r.url()); });
    const res = await page.goto(path, { waitUntil: "networkidle" });
    expect(res.status()).toBe(200);
    // Nothing wider than the screen.
    const over = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    expect(over, "the page scrolls sideways").toBeLessThanOrEqual(1);
    // Body text big enough to read, headings not so big they swamp a phone.
    const sizes = await page.evaluate(() => {
      const px = e => e ? parseFloat(getComputedStyle(e).fontSize) : 0;
      return { body: px(document.querySelector("main p, p")), h1: px(document.querySelector("h1")), width: innerWidth };
    });
    expect(sizes.body).toBeGreaterThanOrEqual(14);
    if (sizes.h1) expect(sizes.h1, "the main heading is too large for the screen").toBeLessThanOrEqual(Math.max(44, sizes.width * 0.12));
    const axe = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"]).analyze();
    const bad = axe.violations.filter(v => v.impact === "serious" || v.impact === "critical").map(v => `${v.id}: ${v.nodes.length} × ${v.help}`);
    expect(bad, bad.join("\n")).toEqual([]);
    expect(problems, problems.join("\n")).toEqual([]);
  });
}

test("the feature tabs work with the keyboard and show a film", async ({ page }) => {
  await page.goto("/");
  const first = page.getByRole("tablist").first().getByRole("tab").first();
  await first.focus(); await page.keyboard.press("ArrowRight");
  const second = page.getByRole("tablist").first().getByRole("tab").nth(1);
  await expect(second).toHaveAttribute("aria-selected", "true");
  await expect(second).toBeFocused();
  const film = page.locator(`[data-p="${await second.getAttribute("data-f")}"] video`);
  await expect(film).toBeVisible();
  await expect(film).toHaveAttribute("poster", /media\/.+\.jpg/);
});

test("every film and poster on the home page exists", async ({ page, request }) => {
  await page.goto("/");
  const files = await page.$$eval("video", vs => vs.flatMap(v => [v.dataset.src, v.dataset.src.replace(/mp4$/, "jpg"), v.dataset.dark && v.dataset.dark + ".mp4", v.dataset.dark && v.dataset.dark + ".jpg"]).filter(Boolean));
  expect(files.length).toBeGreaterThan(30);
  for (const f of new Set(files)) expect((await request.head("/" + f)).status(), f).toBe(200);
});

test("films follow the appearance: dark recordings in dark mode, light ones in light", async ({ page }) => {
  await page.emulateMedia({ colorScheme: "dark" }); await page.goto("/");
  const film = page.locator("video[data-dark]").first();
  if (!(await film.count())) test.skip(true, "no dark films yet");
  await expect(film).toHaveAttribute("poster", /media\/dark\/.+-dark\.jpg$/);
  // Choosing Light on the page wins over the device.
  await page.evaluate(() => { document.documentElement.dataset.theme = "light"; });
  await expect(film).toHaveAttribute("poster", /media\/[a-z]+\.jpg$/);
  await page.evaluate(() => { document.documentElement.dataset.theme = "dark"; });
  await expect(film).toHaveAttribute("poster", /-dark\.jpg$/);
  // A film with no dark recording keeps its light one, and never points at a missing file.
  const plain = page.locator("video:not([data-dark])").first();
  if (await plain.count()) await expect(plain).toHaveAttribute("poster", /media\/[a-z]+\.jpg$/);
});

test("nothing is wider than a 320 px screen", async ({ page, baseURL }) => { expect(await sideways(page, baseURL)).toEqual([]); });
test("the keyboard’s place is always visible", async ({ page, baseURL }) => { expect(await rings(page, baseURL)).toEqual([]); });
test("a film can be stopped, stays stopped, and starts again", async ({ page, baseURL }) => { expect(await pausing(page, baseURL)).toEqual([]); });
test("films stay still for people who asked for less motion", async ({ page, baseURL }) => { expect(await calm(page, baseURL)).toEqual([]); });
test("every feature can be read with scripts off", async ({ browser, baseURL }) => { const c = await browser.newContext({ javaScriptEnabled: false }); expect(await plain(await c.newPage(), baseURL)).toEqual([]); await c.close(); });
