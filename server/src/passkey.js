// Checks a passkey sign-in (WebAuthn, ES256). There is no password anywhere, so there is nothing to phish or leak.
import { Bad, unb64 } from "./plan.js";
const sha = async b => new Uint8Array(await crypto.subtle.digest("SHA-256", b));
export const same = (a, b) => { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i]; return d === 0; };
export const url64 = b => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const no = () => new Bad(403, "That passkey didn't work.");

/** WebAuthn sends signatures as DER. WebCrypto wants the two numbers side by side. */
export function raw(der) {
  const read = at => { if (der[at] !== 2) throw no(); const n = der[at + 1]; if (n > 33 || at + 2 + n > der.length) throw no(); let v = der.subarray(at + 2, at + 2 + n); while (v.length > 32 && v[0] === 0) v = v.subarray(1); if (v.length > 32) throw no(); const o = new Uint8Array(32); o.set(v, 32 - v.length); return [o, at + 2 + n]; };
  if (der[0] !== 0x30 || der[1] !== der.length - 2) throw no();
  const [r, next] = read(2), [s, end] = read(next); if (end !== der.length) throw no();
  const o = new Uint8Array(64); o.set(r); o.set(s, 32); return o;
}
async function common(a, type, challenge, site) {
  const client = unb64(a.client), c = JSON.parse(new TextDecoder().decode(client)), data = unb64(a.auth);
  if (c.type !== type || c.challenge !== challenge || c.origin !== site.origin || c.crossOrigin === true) throw no();
  if (data.length < 37 || !same(data.subarray(0, 32), await sha(new TextEncoder().encode(site.host)))) throw no();
  if ((data[32] & 5) !== 5) throw no(); // someone was there, and proved it with a face, finger or passcode
  return { client, data, count: new DataView(data.buffer, data.byteOffset).getUint32(33) };
}
const guarded = async f => { try { return await f(); } catch (e) { throw e instanceof Bad ? e : no(); } };
export const made = (a, challenge, site) => guarded(async () => {
  const { count } = await common(a, "webauthn.create", challenge, site); if (typeof a.id !== "string" || a.id.length > 1400) throw no();
  await crypto.subtle.importKey("spki", unb64(a.key), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  return { id: a.id, key: a.key, count };
});
export const used = (a, challenge, site, key) => guarded(async () => {
  const { client, data, count } = await common(a, "webauthn.get", challenge, site), h = await sha(client), m = new Uint8Array(data.length + 32); m.set(data); m.set(h, data.length);
  const k = await crypto.subtle.importKey("spki", unb64(key.key), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  if (!await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, k, raw(unb64(a.sig)), m)) throw no();
  if ((count || key.count) && count <= key.count) throw no(); // a copied key would fall behind
  return count;
});
