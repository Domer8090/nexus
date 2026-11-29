import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { agentEnv, which } from "../proc";

/**
 * Codex's free "full reset" credits, through the installed Codex CLI's own app server
 * (`codex app-server`, JSON-RPC over stdio). Nexus never reads Codex's token: the CLI makes the
 * call with its own sign-in. Reading is free. Using one spends a single earned credit and only
 * happens when the person presses the button. It never buys anything.
 */

export type CodexReset = { id: string; title: string | null; expiresAt: string | null };
export type CodexResets = { available: number; credits: CodexReset[]; allowed: boolean | null; usedPercent: number | null; resetsAt: string | null };
export type ResetOutcome = "reset" | "nothingToReset" | "noCredit" | "alreadyRedeemed";

type Rpc = { id?: number; result?: unknown; error?: { message?: string } };

/** Sends one request after the initialize handshake and returns its result. */
function call<T>(method: string, params?: unknown, timeoutMs = 20_000): Promise<T> {
  const bin = which("codex");
  if (!bin) return Promise.reject(new Error("Codex is not installed."));
  return new Promise((resolve, reject) => {
    const p = spawn(bin, ["app-server"], { env: agentEnv(), stdio: ["pipe", "pipe", "ignore"] });
    let buf = "";
    let done = false;
    const finish = (err: Error | null, value?: T) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      p.kill();
      if (err) reject(err);
      else resolve(value as T);
    };
    const timer = setTimeout(() => finish(new Error("Codex did not answer in time.")), timeoutMs);
    p.on("error", (e) => finish(e));
    p.on("exit", () => finish(new Error("Codex stopped before it answered.")));
    p.stdout.on("data", (d: Buffer) => {
      buf += d.toString();
      let i;
      while ((i = buf.indexOf("\n")) >= 0) {
        const line = buf.slice(0, i).trim();
        buf = buf.slice(i + 1);
        if (!line) continue;
        let m: Rpc;
        try {
          m = JSON.parse(line) as Rpc;
        } catch {
          continue;
        }
        if (m.id !== 2) continue;
        if (m.error) finish(new Error(m.error.message || "Codex refused the request."));
        else finish(null, m.result as T);
      }
    });
    p.stdin.on("error", (e) => finish(e));
    const send = (o: object) => p.stdin.write(`${JSON.stringify(o)}\n`);
    send({ id: 1, method: "initialize", params: { clientInfo: { name: "nexus", title: "Nexus", version: "1" }, capabilities: null } });
    send({ method: "initialized" });
    send({ id: 2, method, ...(params === undefined ? {} : { params }) });
  });
}

type Window = { usedPercent: number; resetsAt: number | null } | null;
type ReadResult = {
  ordinaryUsageAllowed: boolean | null;
  rateLimits?: { primary: Window; secondary: Window };
  rateLimitResetCredits: { availableCount: number | string; credits: { id: string; status: string; title: string | null; expiresAt: number | null }[] | null } | null;
};

const iso = (sec: number | null | undefined) => (sec ? new Date(sec * 1000).toISOString() : null);

/** Shapes the app server's answer. Exported for tests. */
export function shapeResets(r: ReadResult): CodexResets {
  const credits = (r.rateLimitResetCredits?.credits ?? [])
    .filter((c) => c.status === "available")
    .map((c) => ({ id: c.id, title: c.title, expiresAt: iso(c.expiresAt) }))
    .sort((a, b) => (a.expiresAt ?? "9").localeCompare(b.expiresAt ?? "9"));
  const wins = [r.rateLimits?.primary, r.rateLimits?.secondary].filter((w): w is NonNullable<Window> => !!w);
  const top = [...wins].sort((a, b) => b.usedPercent - a.usedPercent)[0];
  return {
    available: Number(r.rateLimitResetCredits?.availableCount ?? credits.length) || 0,
    credits,
    allowed: r.ordinaryUsageAllowed,
    usedPercent: top ? top.usedPercent : null,
    resetsAt: iso(top?.resetsAt),
  };
}

let cache: { at: number; value: CodexResets } | null = null;

export async function codexResets(fresh = false): Promise<CodexResets> {
  if (!fresh && cache && Date.now() - cache.at < 60_000) return cache.value;
  const value = shapeResets(await call<ReadResult>("account/rateLimits/read"));
  cache = { at: Date.now(), value };
  return value;
}

/** Spends one reset: the soonest to expire unless one is named. One key per press, so a retry can't spend two. */
export async function spendCodexReset(creditId?: string, key: string = randomUUID()): Promise<ResetOutcome> {
  const r = await call<{ outcome: ResetOutcome }>("account/rateLimitResetCredit/consume", { idempotencyKey: key, creditId: creditId ?? null }, 30_000);
  cache = null;
  return r.outcome;
}
