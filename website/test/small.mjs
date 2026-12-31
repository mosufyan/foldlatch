// What has to hold on the smallest screen, with a keyboard, and for people who don't want things moving.
// Used by the browser tests here, and by scripts/ci/site-check.mjs when a browser is installed.
export const PAGES = ["/", "/privacy", "/terms", "/support", "/security", "/404.html"];

/** Returns what is wrong, in words. The page is new and has the size and settings it needs. */
export async function sideways(page, url) {
  const wrong = []; await page.setViewportSize({ width: 320, height: 640 });
  for (const p of PAGES) { await page.goto(url + p); const over = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth); if (over > 1) wrong.push(`${p} is ${over} px too wide at 320 px`); }
  return wrong;
}
/** Every link and button must show where the keyboard is. A cut corner hides anything outside the shape, so there the ring must be inside. */
export async function rings(page, url) {
  const wrong = [];
  for (const p of PAGES) {
    await page.goto(url + p); await page.keyboard.press("Tab");
    wrong.push(...(await page.evaluate(() => [...document.querySelectorAll("a[href],button,summary")].flatMap(e => {
      if (!e.getClientRects().length) return []; e.focus({ preventScroll: true }); const s = getComputedStyle(e), name = (e.getAttribute("aria-label") ?? e.textContent).trim().slice(0, 40), width = parseFloat(s.outlineWidth);
      if (s.outlineStyle === "none" || width < 2) return [`“${name}” shows no focus ring`];
      return s.clipPath !== "none" && parseFloat(s.outlineOffset) + width > 0 ? [`the focus ring of “${name}” is cut off`] : [];
    }))).map(w => `${p}: ${w}`));
  }
  return wrong;
}
/** Stopping a film with the keyboard keeps it stopped after scrolling away and back, and it can be started again. */
export async function pausing(page, url) {
  const wrong = [], button = page.locator(".unfold .film"), film = page.locator(".unfold video"), still = () => film.evaluate(v => v.paused), label = () => button.getAttribute("aria-label");
  const until = async want => { for (let n = 0; n < 50; n++) { if (await still() === want && (await label()).startsWith(want ? "Play film: " : "Pause film: ")) return true; await page.waitForTimeout(100); } return false; };
  await page.goto(url + "/"); if (await page.locator("video").count() !== await page.locator("video + .film").count()) wrong.push("a film has no pause button");
  await film.scrollIntoViewIfNeeded(); // on a phone held sideways it starts below the fold
  if (!await until(false)) return [...wrong, "the first film doesn’t play"];
  const box = await button.boundingBox(); if (box.width < 44 || box.height < 44) wrong.push("the pause button is smaller than a fingertip");
  await button.focus(); await page.keyboard.press("Enter"); if (!await until(true)) wrong.push("the pause button doesn’t stop the film, or doesn’t say so");
  await page.evaluate(() => scrollTo({ top: document.body.scrollHeight, behavior: "instant" })); await page.waitForTimeout(400); await film.scrollIntoViewIfNeeded(); await page.waitForTimeout(600);
  if (!await still()) wrong.push("a stopped film starts again after scrolling"); if (await page.evaluate(() => [...document.querySelectorAll("video")].some(v => !v.paused))) wrong.push("another film plays after all were stopped");
  await button.focus(); await page.keyboard.press("Enter"); if (!await until(false)) wrong.push("the play button doesn’t start the film");
  return wrong;
}
/** With less motion asked for, nothing moves by itself, and play still works. */
export async function calm(page, url) {
  const wrong = [], film = page.locator(".unfold video"); await page.emulateMedia({ reducedMotion: "reduce" }); await page.goto(url + "/"); await page.waitForTimeout(800);
  if (await page.evaluate(() => [...document.querySelectorAll("video")].some(v => !v.paused))) wrong.push("a film plays although less motion was asked for");
  await page.locator(".unfold .film").click(); await page.waitForTimeout(800); if (await film.evaluate(v => v.paused)) wrong.push("play does nothing when less motion was asked for");
  return wrong;
}
/** With scripts off every feature is still there to read, and nothing is shown that can't work. */
export async function plain(page, url) {
  const wrong = []; await page.goto(url + "/");
  const [all, seen] = [await page.locator(".page").count(), await page.locator(".page:visible").count()]; if (all < 40 || seen !== all) wrong.push(`with scripts off only ${seen} of ${all} features show`);
  for (const s of [".tabs", "button.theme", ".film"]) if (await page.locator(s + ":visible").count()) wrong.push(`with scripts off ${s} shows but can’t work`);
  return wrong;
}
