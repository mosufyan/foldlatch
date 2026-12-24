// What is free and what is in Plus. The app only accepts a plan signed here, and only for the features in PERKS.
export const PERKS = {
  items: { name: "Unlimited items", where: "Library", why: "Grows with use, so it keeps being worth paying for." },
  autoBackup: { name: "Automatic backup", where: "Settings", why: "Saves effort every day. Backing up by hand stays free." },
  spaceSaver: { name: "Space saver", where: "Settings", why: "Helps people who keep a lot." },
  links: { name: "Share by link", where: "Sharing", why: "Costs you storage and email for every link." },
  sharedVaults: { name: "Start a shared vault", where: "Records", why: "Joining and reading one stays free." },
  collage: { name: "Collages", where: "Tools", why: "Fun to try once, so a free period helps people find it." },
  clip: { name: "Clips and GIFs", where: "Tools", why: "The most work saved of any tool." },
  pdf: { name: "PDF tools", where: "Tools", why: "People pay other apps for this." },
  video: { name: "Trim and shrink videos", where: "Tools", why: "Goes with clips and PDFs." },
  smaller: { name: "Smaller copies", where: "Tools", why: "Goes with clips and PDFs." },
};
/** Shown in the console. The app has no switch for any of these, so no plan can take them away. */
export const ALWAYS_FREE = ["Opening, viewing, exporting and deleting what you keep", "Encryption, Face ID, PIN and recovery key", "Decoy vault, disguise, quick cover and break-in log", "Passwords, passkeys, cards and two-factor codes", "Photo editing, hiding details and marking ID copies", "Link, QR code, message and caller checks", "Private browser and private sharing", "Backup by hand and restore", "Help with threats"];
export const NOTICE_DAYS = 30, DAY = 86400e3;
export class Bad extends Error { constructor(status, message) { super(message); this.status = status; } }
export const START = { live: false, freeItems: 250, perks: Object.fromEntries(Object.keys(PERKS).map(k => [k, { plan: "free" }])) };
const date = s => { if (typeof s !== "string" || !/^20\d\d-\d\d-\d\d$/.test(s)) return NaN; const t = Date.parse(s + "T00:00:00Z"); return Number.isFinite(t) && new Date(t).toISOString().slice(0, 10) === s ? t : NaN; };
/** Is it in Plus for someone who installs the app at this moment? */
export const paid = (p, k, at) => p.live && p.perks[k].plan === "plus" && date(p.perks[k].from) <= at;

/** Checks a plan and returns a clean copy. `old` is the plan people have now, and `launched` whether Plus was ever on sale. */
export function check(p, old, launched, now) {
  if (!p || typeof p !== "object" || typeof p.live !== "boolean" || !p.perks || typeof p.perks !== "object") throw new Bad(400, "That plan isn't complete.");
  if (!Number.isInteger(p.freeItems) || p.freeItems < 50 || p.freeItems > 100000) throw new Bad(400, "Free items must be between 50 and 100,000.");
  if (launched && p.freeItems < old.freeItems) throw new Bad(409, `People already have ${old.freeItems} free items. That number can only go up.`);
  if (Object.keys(p.perks).some(k => !Object.hasOwn(PERKS, k))) throw new Bad(400, "That plan names a feature that can't be sold.");
  const perks = {};
  for (const k of Object.keys(PERKS)) {
    const x = p.perks[k], name = PERKS[k].name;
    if (x?.plan === "free") { perks[k] = { plan: "free" }; continue; }
    if (x?.plan !== "plus" || typeof x.keep !== "boolean" || !(date(x.from) > 0)) throw new Bad(400, `${name} needs a date.`);
    perks[k] = { plan: "plus", from: x.from, keep: x.keep };
    if (!launched) continue;
    const was = old.perks[k], soonest = now + NOTICE_DAYS * DAY - DAY, same = was.plan === "plus" && date(x.from) >= date(was.from);
    if (!same && !paid(old, k, now) && date(x.from) < soonest) throw new Bad(409, `${name} is free today. Give people at least ${NOTICE_DAYS} days before it moves to Plus.`);
    if (was.plan === "plus" && was.keep && !x.keep) throw new Bad(409, `You promised early users they'd keep ${name}. That can't be taken back.`);
  }
  return { live: p.live, freeItems: p.freeItems, perks };
}

const enc = new TextEncoder(), b64 = b => btoa(String.fromCharCode(...new Uint8Array(b)));
export const unb64 = s => Uint8Array.from(atob(s.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
/** key: PKCS#8 in base64, kept as a server secret. */
export async function sign(entry, key) {
  const body = enc.encode(JSON.stringify({ v: 1, seq: entry.seq, at: entry.at, ...entry.plan }));
  const k = await crypto.subtle.importKey("pkcs8", unb64(key), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = enc.encode("foldlatch/1/plan\n"), m = new Uint8Array(head.length + body.length); m.set(head); m.set(body, head.length);
  return JSON.stringify({ plan: b64(body), sig: b64(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, k, m)) });
}
