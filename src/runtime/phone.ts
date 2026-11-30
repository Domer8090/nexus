import { createCipheriv, createDecipheriv, createHash, createHmac, hkdfSync, randomBytes, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import { audit } from "./audit";
import { newId } from "./ids";
import { MqttLink } from "./mqtt";
import { run } from "./proc";
import { getSettings, saveSettings } from "./settings";
import type { PairedPhone } from "@/lib/types";

/**
 * Nexus for iPhone. A second, small HTTP server on this Mac that a paired phone talks to, on the
 * same Wi-Fi or anywhere through Tailscale.
 *
 * - Pairing: the Mac shows a QR code (or a link to copy) that holds a fresh 32-byte key. The key
 *   goes from screen to camera and never over the network. Nexus keeps it in its own settings on
 *   this Mac (~/.nexus, readable by this user only) to check signatures, and never shows it again.
 * - Every phone request is signed: HMAC-SHA256(key, method, path, time, body hash). A request
 *   older than two minutes, or seen before, is refused. Nothing secret is sent after pairing.
 * - Only the routes the phone app needs are passed on: runs, logs, talking to agents, review and
 *   apply, new tasks, limits. Settings, projects on disk, MCP, skills and the help files stay Mac-only.
 * - The gateway forwards to the local engine on 127.0.0.1 as a same-origin request.
 */

export const PHONE_PORT = 43118;

type Route = { method: string; path: RegExp };
const ROUTES: Route[] = [
  { method: "GET", path: /^\/api\/workflows$/ },
  { method: "GET", path: /^\/api\/workflows\/wf_[a-z0-9]+$/i },
  { method: "GET", path: /^\/api\/advanced\/log$/ },
  { method: "GET", path: /^\/api\/talk$/ },
  { method: "POST", path: /^\/api\/talk$/ },
  { method: "POST", path: /^\/api\/advanced\/ask$/ },
  { method: "GET", path: /^\/api\/sessions\/ses_[a-z0-9]+\/diff$/i },
  { method: "POST", path: /^\/api\/sessions\/ses_[a-z0-9]+\/action$/i },
  { method: "POST", path: /^\/api\/sessions\/ses_[a-z0-9]+\/explain$/i },
  { method: "GET", path: /^\/api\/projects$/ },
  { method: "GET", path: /^\/api\/agents$/ },
  { method: "GET", path: /^\/api\/limits\/reset$/ },
  { method: "POST", path: /^\/api\/limits\/reset$/ },
];

/** Exported for tests. */
export const phoneAllowed = (method: string, pathname: string) => ROUTES.some((r) => r.method === method && r.path.test(pathname));

const MAX_SKEW = 120_000;
const seen = new Map<string, number>();

/** What the phone signs. Exported for tests and kept in step with the iPhone app (Signer.swift). */
export function signingText(method: string, pathAndQuery: string, ts: string, body: Buffer | string) {
  return `${method}\n${pathAndQuery}\n${ts}\n${createHash("sha256").update(body).digest("hex")}`;
}
export const sign = (keyHex: string, text: string) => createHmac("sha256", Buffer.from(keyHex, "hex")).update(text).digest("hex");

type Stored = PairedPhone & { key?: string };

/**
 * Bodies both ways are sealed with AES-256-GCM, so nobody else on the Wi-Fi can read diffs, logs or
 * messages. The cipher key is derived from the pairing key (HKDF-SHA256, info "nexus-phone-enc"),
 * kept apart from the signing key. Sealed form: 12-byte nonce, ciphertext, 16-byte tag (CryptoKit's
 * "combined"). Exported for tests and kept in step with Link.swift.
 */
export const encKey = (keyHex: string) => Buffer.from(hkdfSync("sha256", Buffer.from(keyHex, "hex"), Buffer.alloc(0), "nexus-phone-enc", 32));
export function seal(keyHex: string, plain: Buffer): Buffer {
  const nonce = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", encKey(keyHex), nonce);
  const ct = Buffer.concat([c.update(plain), c.final()]);
  return Buffer.concat([nonce, ct, c.getAuthTag()]);
}
export function open(keyHex: string, sealed: Buffer): Buffer {
  if (sealed.length < 28) throw new Error("Sealed body too short.");
  const d = createDecipheriv("aes-256-gcm", encKey(keyHex), sealed.subarray(0, 12));
  d.setAuthTag(sealed.subarray(sealed.length - 16));
  return Buffer.concat([d.update(sealed.subarray(12, sealed.length - 16)), d.final()]);
}

/** Checks one signed request. Returns the phone, or why it was refused. Exported for tests. */
export function verify(phones: Stored[], h: { id?: string; ts?: string; sig?: string }, method: string, pathAndQuery: string, body: Buffer, now = Date.now()): { phone: Stored } | { error: string } {
  const phone = phones.find((p) => p.id === h.id);
  if (!phone?.key) return { error: "This phone isn't paired with this Mac. Pair it again from Nexus on the Mac." };
  const t = Number(h.ts);
  if (!Number.isFinite(t) || Math.abs(now - t) > MAX_SKEW) return { error: "The phone's clock is more than two minutes off, or the request is old." };
  const want = Buffer.from(sign(phone.key, signingText(method, pathAndQuery, h.ts!, body)), "hex");
  const got = Buffer.from(h.sig ?? "", "hex");
  if (got.length !== want.length || !timingSafeEqual(got, want)) return { error: "The request's signature is wrong." };
  for (const [k, at] of seen) if (now - at > MAX_SKEW * 2) seen.delete(k);
  if (seen.has(h.sig!)) return { error: "This request was already used." };
  seen.set(h.sig!, now);
  return { phone };
}

// ---------- pairing ----------

/** The addresses a phone can reach this Mac at: Wi-Fi first, then Tailscale (100.x), when it runs. */
export async function macAddresses(): Promise<{ lan: string[]; tailscale: string[] }> {
  const lan: string[] = [];
  const tailscale: string[] = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const a of list ?? []) {
      if (a.family !== "IPv4" || a.internal) continue;
      if (/^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\./.test(a.address)) tailscale.push(a.address);
      else if (/^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\./.test(a.address)) lan.push(a.address);
    }
  }
  return { lan, tailscale };
}

/** Makes a new phone entry and the link its QR code holds. The key is shown once, on this Mac. */
export async function startPairing(name: string): Promise<{ link: string; id: string; hosts: string[]; port: number }> {
  const key = randomBytes(32).toString("hex");
  const id = newId("phn");
  const { lan, tailscale } = await macAddresses();
  const hosts = [...lan, ...tailscale];
  // No local address is fine: the phone then uses the relay only.
  // A code nobody scanned within 10 minutes is dropped, so stray keys don't pile up.
  const phones = ((getSettings().phones ?? []) as Stored[]).filter((p) => p.lastSeen || Date.now() - Date.parse(p.pairedAt) < 10 * 60_000);
  const entry: Stored = { id, name: name.slice(0, 60) || "iPhone", tokenHash: createHash("sha256").update(key).digest("hex"), pairedAt: new Date().toISOString(), lastSeen: null, key };
  saveSettings({ phones: [...phones, entry] as PairedPhone[] });
  ensureGateway();
  const mac = os.hostname().replace(/\.(local|lan|home|localdomain)$/i, "");
  const link = `nexus://pair?id=${id}&key=${key}&port=${PHONE_PORT}&hosts=${hosts.join(",")}&mac=${encodeURIComponent(mac)}&relay=1`;
  audit("phone.pair.start", id);
  return { link, id, hosts, port: PHONE_PORT };
}

export function unpair(id: string) {
  const left = (getSettings().phones ?? []).filter((p) => p.id !== id);
  saveSettings({ phones: left });
  if (!left.length && gate.server) {
    gate.server.close();
    gate.server = null;
  }
  audit("phone.unpair", id);
}

/** Tailscale's own name for this Mac, when it is installed and signed in. */
export async function tailscaleStatus(): Promise<{ installed: boolean; ip: string | null }> {
  const { tailscale } = await macAddresses();
  const app = "/Applications/Tailscale.app";
  let installed = tailscale.length > 0;
  if (!installed) installed = fs.existsSync(app) || (await run("open", ["-Ra", "Tailscale"], { timeoutMs: 4000 })).code === 0;
  return { installed, ip: tailscale[0] ?? null };
}

// ---------- gateway ----------

// One gateway per process. Next can load this module once per route bundle (and again on hot
// reload), so the server lives on globalThis, not in a module variable.
type Gate = { server: http.Server | null; enginePort: number; error: string | null; relay: MqttLink | null; seen: Map<string, number> };
const g = globalThis as unknown as { __nexusPhone?: Gate };
const gate = (g.__nexusPhone ??= { server: null, enginePort: Number(process.env.PORT) || 3000, error: null, relay: null, seen: new Map() });
gate.seen ??= new Map();

export const gatewayState = () => ({ running: !!gate.server?.listening, port: PHONE_PORT, error: gate.error, relay: { connected: !!gate.relay?.connected, error: gate.relay?.lastError ?? null } });

/**
 * The relay: for a phone that can't reach this Mac directly (cellular, another Wi-Fi), both sides
 * meet on a public MQTT broker. Each phone has its own topic, derived from its pairing key, so it
 * can't be guessed; every message is sealed with AES-256-GCM, so the broker sees only ciphertext.
 * Exported for tests and kept in step with Relay.swift.
 */
export const relayTopic = (keyHex: string) => `nexus/${Buffer.from(hkdfSync("sha256", Buffer.from(keyHex, "hex"), Buffer.alloc(0), "nexus-relay-topic", 16)).toString("hex")}`;

function ensureRelay() {
  if (gate.relay) return gate.relay.resubscribe();
  const link = new MqttLink(
    () => ((getSettings().phones ?? []) as Stored[]).filter((p) => p.key).map((p) => `${relayTopic(p.key!)}/up`),
    (m) => void onRelay(m.topic, m.payload).catch(() => {}),
  );
  gate.relay = link;
  link.start();
}

/** One request from a phone through the relay. Old, repeated or unreadable messages are dropped. */
async function onRelay(topic: string, payload: Uint8Array) {
  const phones = (getSettings().phones ?? []) as Stored[];
  const phone = phones.find((p) => p.key && `${relayTopic(p.key)}/up` === topic);
  if (!phone?.key) return;
  let req: { id: string; ts: number; method: string; path: string; body?: string };
  try {
    req = JSON.parse(open(phone.key, Buffer.from(payload)).toString("utf8"));
  } catch {
    return;
  }
  const now = Date.now();
  if (typeof req.id !== "string" || Math.abs(now - req.ts) > MAX_SKEW || gate.seen.has(req.id)) return;
  for (const [k, at] of gate.seen) if (now - at > MAX_SKEW * 2) gate.seen.delete(k);
  gate.seen.set(req.id, now);
  const r = await dispatch(phones, phone, req.method, req.path, Buffer.from(req.body ?? "", "utf8"));
  const out = seal(phone.key, Buffer.from(JSON.stringify({ id: req.id, status: r.status, body: r.body.toString("utf8") })));
  gate.relay?.publish(`${relayTopic(phone.key)}/dn`, out);
}

/** Starts the phone gateway once, if any phone is paired. `port` is the engine's own port. */
export function ensureGateway(port?: number) {
  if (port) gate.enginePort = port;
  if (!(getSettings().phones ?? []).length) return;
  ensureRelay();
  if (gate.server) return;
  // Requests go through `route`, so a hot-reloaded handler is picked up without a restart.
  const s = http.createServer((req, res) => route(req, res));
  s.on("error", (e: NodeJS.ErrnoException) => {
    gate.error = e.code === "EADDRINUSE" ? `Port ${PHONE_PORT} is taken by another app, so phones can't connect.` : e.message;
    gate.server = null;
  });
  s.listen(PHONE_PORT, "0.0.0.0", () => (gate.error = null));
  gate.server = s;
}

const route = (req: http.IncomingMessage, res: http.ServerResponse) => handle(req, res).catch(() => send(res, 500, { error: { message: "Something went wrong on the Mac." } }));

const send = (res: http.ServerResponse, code: number, body: unknown) => {
  res.writeHead(code, { "content-type": "application/json", "cache-control": "no-store" });
  res.end(JSON.stringify(body));
};

const fails = new Map<string, { n: number; at: number }>();

const MAX_BODY = 12 * 1024 * 1024;

async function handle(req: http.IncomingMessage, res: http.ServerResponse) {
  const ip = req.socket.remoteAddress ?? "?";
  const f = fails.get(ip);
  const bad = (code: number, message: string) => {
    fails.set(ip, { n: (f?.n ?? 0) + 1, at: Date.now() });
    return send(res, code, { error: { code: "phone_auth", message } });
  };
  if (f && f.n >= 20 && Date.now() - f.at < 10 * 60_000) return send(res, 429, { error: { message: "Too many bad requests from this device. Wait 10 minutes." } });
  // Cheap checks before reading any body: a known phone, a fresh time, a declared size.
  const phones = (getSettings().phones ?? []) as Stored[];
  const id = req.headers["x-nexus-phone"] as string | undefined;
  const ts = Number(req.headers["x-nexus-ts"]);
  if (!phones.some((p) => p.id === id && p.key)) return bad(401, "This phone isn't paired with this Mac. Pair it again from Nexus on the Mac.");
  if (!Number.isFinite(ts) || Math.abs(Date.now() - ts) > MAX_SKEW) return bad(401, "The phone's clock is more than two minutes off, or the request is old.");
  if (Number(req.headers["content-length"] ?? 0) > MAX_BODY) return send(res, 413, { error: { message: "Too big." } });
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const c of req) {
    size += (c as Buffer).length;
    if (size > MAX_BODY) return send(res, 413, { error: { message: "Too big." } });
    chunks.push(c as Buffer);
  }
  const raw = Buffer.concat(chunks);
  const url = new URL(req.url ?? "/", "http://phone");
  const method = req.method ?? "GET";
  const pathAndQuery = url.pathname + url.search;
  const v = verify(phones, { id, ts: req.headers["x-nexus-ts"] as string, sig: req.headers["x-nexus-sig"] as string }, method, pathAndQuery, raw);
  if ("error" in v) return bad(401, v.error);
  fails.delete(ip);
  const key = v.phone.key!;
  let body: Buffer;
  try {
    body = raw.length ? open(key, raw) : raw;
  } catch {
    return bad(400, "The request couldn't be read.");
  }
  // Answers go back sealed too.
  const reply = (code: number, data: Buffer) => {
    res.writeHead(code, { "content-type": "application/octet-stream", "x-nexus-sealed": "1", "cache-control": "no-store" });
    res.end(seal(key, data));
  };
  const r = await dispatch(phones, v.phone, method, pathAndQuery, body);
  reply(r.status, r.body);
}

/** What both the direct link and the relay do with a checked request from a phone. */
async function dispatch(phones: Stored[], phone: Stored, method: string, pathAndQuery: string, body: Buffer): Promise<{ status: number; body: Buffer }> {
  const json = (status: number, o: unknown) => ({ status, body: Buffer.from(JSON.stringify(o)) });
  const first = !phone.lastSeen;
  if (!phone.lastSeen || Date.now() - Date.parse(phone.lastSeen) > 60_000) {
    saveSettings({ phones: phones.map((p) => (p.id === phone.id ? { ...p, lastSeen: new Date().toISOString() } : p)) as PairedPhone[] });
    if (first) audit("phone.pair.done", phone.id);
  }
  const url = new URL(pathAndQuery, "http://phone");
  if (url.pathname === "/phone/hello") {
    // Current addresses too: the Mac's Wi-Fi address can change, and the phone learns it here.
    const { lan, tailscale } = await macAddresses();
    return json(200, { mac: os.hostname().replace(/\.(local|lan|home|localdomain)$/i, ""), phone: phone.name, hosts: [...lan, ...tailscale] });
  }
  if (!phoneAllowed(method, url.pathname)) return json(403, { error: { code: "phone_route", message: "The phone can't do that. Use Nexus on the Mac." } });
  const origin = `http://127.0.0.1:${gate.enginePort}`;
  const r = await fetch(origin + url.pathname + url.search, {
    method,
    headers: { "content-type": "application/json", origin, "x-nexus-via": "phone" },
    body: method === "GET" || method === "HEAD" ? undefined : new Uint8Array(body),
    redirect: "manual",
  }).catch(() => null);
  if (!r) return json(502, { error: { message: "The Nexus engine on the Mac didn't answer." } });
  return { status: r.status, body: Buffer.from(await r.arrayBuffer()) };
}
