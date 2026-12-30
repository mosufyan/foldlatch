import { LOGO } from "./brand.js"; import { FREE, STOP, WARN, report, resume } from "./usage.js";

// Every email has the same parts: the night-blue band with the folded corner, a card, why it came, the links and how to tell it's really us.
// Nothing in an email is fetched from anywhere and links aren't tracked. Emails that carry a code or ask for a decision have no
// button: people are sent back to their page or the app, so a copy of the email can't lead them somewhere else.
const SITE = "https://vault.mohammedsufyan.com";
const esc = s => String(s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const sans = "-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif", serif = "ui-serif,'New York',Georgia,'Times New Roman',serif", mono = "ui-monospace,'SF Mono',Menlo,Consolas,monospace";
const T = `role="presentation" cellpadding="0" cellspacing="0" border="0"`;
const title = t => `<h1 class="ink" style="margin:0 0 12px;font:600 30px/1.15 ${serif};color:#1b1d3a">${t}</h1>`;
const say = t => `<p class="soft" style="margin:0 0 24px;font:17px/1.55 ${sans};color:#565877">${t}</p>`;
const bold = t => `<strong class="ink" style="color:#1b1d3a">${t}</strong>`;
const note = t => `<table ${T} width="100%"><tr><td class="note" style="background:#f7f2ea;border-radius:14px;padding:16px 18px;font:15px/1.55 ${sans};color:#565877"><span class="soft">${t}</span></td></tr></table>`;
const row = (mark, name, line) => `<tr><td valign="top" width="42" style="padding:0 0 18px"><div class="num" aria-hidden="true" style="width:28px;height:28px;border-radius:14px;background:#ffe7e0;color:#bf3e36;font:700 15px/28px ${sans};text-align:center">${mark}</div></td><td valign="top" class="soft" style="padding:2px 0 18px;font:16px/1.5 ${sans};color:#565877">${bold(name)}<br>${line}</td></tr>`;
const rows = all => `<table ${T} width="100%">${all.join("")}</table>`;
const link = ([path, name]) => `<a class="link" href="${SITE}${path}" style="display:inline-block;padding:8px 11px 8px 0;color:#bf3e36;text-decoration:underline">${name}</a>`;
const LINKS = [["/security", "Security"], ["/privacy", "Privacy"], ["/support", "Support"]];
/** The address alone, from `Name <address>`: what people compare with the sender they see. */
const address = from => /<([^<>]+)>\s*$/.exec(from)?.[1] ?? from;
/** One whole email. `preview` shows in the inbox and on a locked phone, so it never says anything private. `body` is HTML, `plain` its words. */
const mail = ({ from, to, subject, preview, body, plain, why, links = [] }) => {
  const all = [...links, ...LINKS], html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><title>${subject}</title>
<style>
  :root { color-scheme:light dark }
  @media (prefers-color-scheme: dark) {
    .page { background:#11122a !important } .card { background:#1e2044 !important } .band { background:#2a2c58 !important } .fold { border-top-color:#11122a !important }
    .ink { color:#f5f0e8 !important } .soft { color:#b9bad4 !important } .digit { background:#2a2c58 !important; color:#f5f0e8 !important } .note, .track { background:#2a2c58 !important }
    .num { background:#3a2430 !important; color:#ff8a70 !important } .link { color:#ff8a70 !important }
  }
  @media (max-width: 480px) { .digit { width:30px !important; height:46px !important; font-size:23px !important; line-height:46px !important } .pad { padding:28px 22px 26px !important } .lead { padding-left:22px !important } }
</style></head>
<body class="page" style="margin:0;padding:0;background:#f7f2ea">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${preview}</div>
<table ${T} width="100%" class="page" style="background:#f7f2ea"><tr><td align="center" style="padding:28px 14px 36px">
<table ${T} width="100%" style="max-width:540px">
  <tr><td><table ${T} width="100%"><tr>
    <td class="band lead" style="background:#191a35;border-radius:22px 0 0 0;padding:20px 0 20px 34px"><table ${T}><tr>
      <td><a href="${SITE}"><img src="cid:foldlatch-logo" width="48" height="48" alt="Foldlatch website" style="display:block;border:0;border-radius:12px;color:#f5f0e8;font:12px/1.2 ${sans}"></a></td>
      <td style="padding-left:14px"><a href="${SITE}" style="display:block;font:600 23px/1.15 ${serif};color:#f5f0e8;text-decoration:none">Foldlatch</a><span style="display:block;padding-top:3px;font:14px/1.3 ${sans};color:#c9c4ff">What’s yours stays folded.</span></td>
    </tr></table></td>
    <td class="band" width="56" valign="top" style="width:56px;background:#191a35;padding:0"><div class="fold" style="width:0;height:0;font-size:0;line-height:0;border-top:56px solid #f7f2ea;border-left:56px solid #ff9b80"></div></td>
  </tr></table></td></tr>
  <tr><td class="card pad" style="background:#ffffff;border-radius:0 0 22px 22px;padding:34px 34px 32px">${body}</td></tr>
  <tr><td class="soft" style="padding:22px 8px 0;font:14px/1.55 ${sans};color:#565877">${why}
    <div style="padding:10px 0 8px;font:600 15px/1.4 ${sans}">${all.map(link).join("")}</div>
    ${bold("Is this really us?")} Emails like this one come only from ${esc(address(from))}, and never ask for your PIN, recovery key or codes. Not sure? Don’t tap anything. Type ${SITE.slice(8)} into your browser.
  </td></tr>
</table></td></tr></table></body></html>`;
  return {
    from, to: [to], subject, html,
    text: `${plain}\n\n${why}\n\n${all.map(([path, name]) => `${name}: ${SITE}${path}`).join("\n")}\n\nIs this really us? Emails like this one come only from ${address(from)}, and never ask for your PIN, recovery key or codes. Not sure? Don’t tap anything. Type ${SITE.slice(8)} into your browser.\n`,
    attachments: [{ filename: "foldlatch.png", content: LOGO, content_type: "image/png", content_id: "foldlatch-logo" }],
  };
};

/**
 * The email that carries a share's code. It names no sender and no file: we don't know them, and the code alone opens nothing.
 * The code isn't in the subject or preview, so it never shows on a locked phone.
 */
export const message = (from, to, code) => {
  const shown = `${code.slice(0, 4)} ${code.slice(4)}`;
  const digits = [...shown].map(d => d === " " ? `<td width="12" style="width:12px"></td>` : `<td class="digit" align="center" style="width:42px;height:56px;background:#f7f2ea;border-radius:10px;font:600 30px/56px ${mono};color:#1b1d3a">${esc(d)}</td><td width="5" style="width:5px"></td>`).join("");
  return mail({
    from, to, subject: "Your Foldlatch code", preview: "Someone shared something with you privately. Your code works for 10 minutes.", links: [["/#link", "How it works"]],
    // The boxes are for the eye. The line below them is what gets copied and read aloud.
    body: title("Here’s your code") + say("Someone shared something with you privately using Foldlatch. Type this code on the page you opened.") + `<table ${T} aria-hidden="true" style="margin:0 0 12px"><tr>${digits}</tr></table>`
      + say(`It works for 10 minutes: <span class="ink" style="color:#1b1d3a;font-weight:600;white-space:nowrap">${esc(shown)}</span>.`)
      + rows([row(1, "Go back to the page you opened", "It’s the link the sender gave you."), row(2, "Type the code", "If it has run out, ask for a new one on the same page."), row(3, "Type the password, if there is one", "The sender gives you that another way. It’s never in this email.")])
      + note(`${bold("Keep this code to yourself.")} If you didn’t ask for it, ignore this email: nothing opens without it.`),
    plain: `Your code is ${shown}\n\nSomeone shared something with you privately using Foldlatch.\n\n1. Go back to the page you opened. It’s the link the sender gave you.\n2. Type the code. It works for 10 minutes. If it has run out, ask for a new one on the same page.\n3. Type the password, if there is one. The sender gives you that another way.\n\nKeep this code to yourself. If you didn’t ask for it, ignore this email: nothing opens without it.`,
    why: "Everything is unlocked on your own device, so Foldlatch can’t see what was shared.",
  });
};

/**
 * Tells the owner that the person they trust asked for emergency access. It names no one: the server doesn't know who.
 * The subject is plain, so a locked phone shows only that something needs a look.
 */
export const trustMessage = (from, to, days) => {
  const when = days === 1 ? "1 day" : `${days} days`, asked = t => `The person you chose as your trusted contact has asked for access to your vault. Unless you refuse, they’ll get your recovery key in ${t}.`;
  const button = "There’s no button here on purpose. You can refuse only inside the app, so nobody can do it, or trick you, by email.", refuse = "Open Foldlatch on your iPhone, go to Settings, Trusted contact, and tap Refuse.";
  return mail({
    from, to, subject: "Someone asked for emergency access", preview: `Open Foldlatch to check. Nothing is released for ${esc(when)}.`, links: [["/#trusted", "How it works"]],
    body: title("Someone asked for emergency access") + say(asked(esc(when))) + rows([row("✓", "If this is fine", "Do nothing."), row("✕", "If it isn’t", refuse)]) + note(button),
    plain: `Someone asked for emergency access\n\n${asked(when)}\n\nIf this is fine, do nothing.\nIf it isn’t: ${refuse}\n\n${button}`,
    why: "You get this email because you added this address when you chose a trusted contact. It was sealed so the server could read it only when they asked.",
  });
};

/** How much of one allowance is used: the numbers in words, and a bar for the eye. */
const bar = (name, used, of, share) => {
  const pc = Math.min(100, Math.max(1, Math.round(share * 100)));
  return `<tr><td style="padding:0 0 16px"><table ${T} width="100%"><tr><td class="ink" style="font:600 15px/1.4 ${sans};color:#1b1d3a">${name}</td><td align="right" class="soft" style="font:15px/1.4 ${sans};color:#565877">${used} of ${of}</td></tr></table>
  <table ${T} width="100%" aria-hidden="true" class="track" style="margin-top:6px;background:#f7f2ea;border-radius:5px"><tr><td width="${pc}%" height="10" style="background:${share >= STOP ? "#bf3e36" : share >= WARN ? "#db9a34" : "#5d9b78"};border-radius:5px;font-size:0;line-height:0">&nbsp;</td>${pc < 100 ? `<td style="font-size:0;line-height:0">&nbsp;</td>` : ""}</tr></table></td></tr>`;
};
/**
 * Tells the owner that storage is filling up, or that uploads have stopped (`stopped` names what is full). Only the owner ever gets it.
 * `u` is this month's use: stored, writes and reads.
 */
export const alertMessage = (from, to, u, stopped = []) => {
  const paused = stopped.length > 0, n = x => x.toLocaleString("en"), head = paused ? "New uploads are paused" : "File storage is near the free limit";
  const line = paused ? "Storage use has passed 95% of the free limit, so people can’t send new files in shares and chats for now. Files already stored still open." : "Nothing has stopped yet. Uploads stop on their own at 95%, before anything is charged.";
  return mail({
    from, to, subject: paused ? "Foldlatch: new uploads are paused" : "Foldlatch: file storage is near the free limit", preview: paused ? "Storage use has passed 95% of the free limit. See when uploads start again." : "Nothing has stopped yet. Have a look when you can.",
    body: title(head) + say(line) + rows([bar("Stored", `${(u.stored / 1e9).toFixed(2)} GB`, `${FREE.stored / 1e9} GB`, u.stored / FREE.stored), bar("Uploads", n(u.writes), n(FREE.writes), u.writes / FREE.writes), bar("Downloads", n(u.reads), n(FREE.reads), u.reads / FREE.reads)])
      + (paused ? note(`${bold(resume(stopped))} Nothing beyond the free allowance is charged. To pay for more instead, raise the limits in server/src/usage.js.`) : ""),
    plain: `${head}\n\n${line}\n\n${report(u, stopped)}`,
    why: "Only you get this email. One comes when a limit is close, and another if uploads stop.",
  });
};
