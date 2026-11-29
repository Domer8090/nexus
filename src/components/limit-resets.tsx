"use client";

import { useState } from "react";
import { ExternalLink, RotateCcw } from "lucide-react";
import { Button, ConfirmDialog, cx } from "./ui";
import { api, useApi } from "@/lib/client";

type Codex = { ok: true; available: number; credits: { id: string; title: string | null; expiresAt: string | null }[]; allowed: boolean | null; usedPercent: number | null; resetsAt: string | null } | { ok: false; error: string };
type Data = { codex: Codex; claude: { url: string; canUse: boolean }; auto: boolean };

const day = (iso: string | null) => (iso ? new Date(iso).toLocaleDateString([], { month: "short", day: "numeric" }) : "no end date");

/**
 * Free usage-limit resets. Codex: Nexus asks the Codex CLI to spend one, after the person
 * confirms. Claude: resets are used on claude.ai; Nexus opens that page and then continues
 * the steps that were waiting. `only` shows one agent; `compact` drops the explanation.
 */
export function LimitResets({ only, compact, className }: { only?: "codex" | "claude-code"; compact?: boolean; className?: string }) {
  const { data, reload } = useApi<Data>("/api/limits/reset");
  const [ask, setAsk] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [opened, setOpened] = useState(false);
  const [askClaude, setAskClaude] = useState(false);

  const setAuto = async (on: boolean) => {
    try {
      await api("/api/settings", { method: "PATCH", body: { autoResets: on } });
      setMsg(on ? "Nexus now uses a free reset by itself when a step hits a limit." : "Automatic resets are off. Nexus asks you first.");
      reload();
    } catch (e) {
      setMsg((e as Error).message);
    }
  };

  const spendClaude = async () => {
    setAskClaude(false);
    setBusy("claude");
    setMsg(null);
    try {
      const r = await api<{ outcome: string; text: string; started: number }>("/api/limits/reset", { body: { agent: "claude-code", use: true } });
      setMsg(`${r.text}${r.started ? ` ${r.started} waiting step${r.started === 1 ? "" : "s"} started.` : ""}`);
    } catch (e) {
      setMsg((e as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const spendCodex = async () => {
    setAsk(false);
    setBusy("codex");
    setMsg(null);
    try {
      const r = await api<{ outcome: string; started: number }>("/api/limits/reset", { body: { agent: "codex", key: crypto.randomUUID() } });
      setMsg(
        r.outcome === "reset"
          ? `Codex is reset.${r.started ? ` ${r.started} waiting step${r.started === 1 ? "" : "s"} started.` : ""}`
          : r.outcome === "nothingToReset"
            ? "Codex has room left, so nothing was spent."
            : r.outcome === "noCredit"
              ? "No free resets are left on this Codex account."
              : "That reset was already used.",
      );
      reload();
    } catch (e) {
      setMsg((e as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const continueClaude = async () => {
    setBusy("claude");
    try {
      const r = await api<{ started: number }>("/api/limits/reset", { body: { agent: "claude-code" } });
      setMsg(r.started ? `${r.started} waiting Claude step${r.started === 1 ? "" : "s"} started.` : "No Claude steps were waiting.");
    } catch (e) {
      setMsg((e as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const codex = data?.codex;
  const showCodex = only !== "claude-code";
  const showClaude = only !== "codex";
  const soonest = codex?.ok ? codex.credits[0] : undefined;

  return (
    <div className={cx("flex flex-col gap-3", className)}>
      {!compact && <p className="text-[14px] text-ink-2">Plans can include free resets that empty a usage limit early. Nexus never buys usage.</p>}
      {showCodex && (
        <div className="flex flex-wrap items-center gap-3">
          <RotateCcw size={15} className="shrink-0 text-ink-3" aria-hidden />
          <p className="min-w-0 flex-1 text-[14px] text-ink">
            <span className="font-medium">Codex</span>{" "}
            <span className="text-ink-2">
              {!codex
                ? "checking…"
                : !codex.ok
                  ? codex.error
                  : codex.available
                    ? `${codex.available} free reset${codex.available === 1 ? "" : "s"}${soonest ? `, next ends ${day(soonest.expiresAt)}` : ""}${codex.usedPercent != null ? `. Limit ${codex.usedPercent}% used` : ""}.`
                    : `No free resets${codex.usedPercent != null ? `. Limit ${codex.usedPercent}% used` : ""}.`}
            </span>
          </p>
          {codex?.ok && codex.available > 0 && (
            <Button size="sm" onClick={() => setAsk(true)} disabled={busy === "codex"}>
              {busy === "codex" ? "Resetting…" : "Use a reset"}
            </Button>
          )}
        </div>
      )}
      {showClaude && (
        <div className="flex flex-wrap items-center gap-3">
          <RotateCcw size={15} className="shrink-0 text-ink-3" aria-hidden />
          <p className="min-w-0 flex-1 text-[14px] text-ink">
            <span className="font-medium">Claude</span> <span className="text-ink-2">{opened ? "Press Reset for free there, then continue here." : data?.claude.canUse ? "Nexus can open Claude Code's reset screen and use one for you." : "Resets are used on your Claude usage page."}</span>
          </p>
          {data?.claude.canUse && !opened && (
            <Button size="sm" onClick={() => setAskClaude(true)} disabled={busy === "claude"}>
              {busy === "claude" ? "Checking…" : "Use a reset"}
            </Button>
          )}
          {opened ? (
            <Button size="sm" onClick={continueClaude} disabled={busy === "claude"}>
              {busy === "claude" ? "Starting…" : "I reset it, continue"}
            </Button>
          ) : (
            <a
              href={data?.claude.url ?? "https://claude.ai/settings/usage"}
              target="_blank"
              rel="noreferrer"
              onClick={() => setOpened(true)}
              className="inline-flex h-8 items-center gap-1.5 rounded-[var(--radius-control)] border border-line-strong px-3 text-[13px] font-medium text-ink hover:bg-surface-2"
            >
              Usage page <ExternalLink size={13} aria-hidden />
            </a>
          )}
        </div>
      )}
      {!compact && data && (
        <label className="flex items-start gap-2.5 text-[14px] text-ink">
          <input type="checkbox" className="mt-1 size-4 accent-[var(--color-accent)]" checked={data.auto} onChange={(e) => setAuto(e.target.checked)} />
          <span>
            <span className="font-medium">Use free resets automatically</span>
            <span className="block text-[13px] text-ink-2">When a step hits a limit, Nexus spends one free reset for that agent and keeps going. At most one try per agent every 15 minutes. Otherwise it moves the step to another agent or waits.</span>
          </span>
        </label>
      )}
      {msg && (
        <p role="status" className="text-[13px] text-ink-2">
          {msg}
        </p>
      )}
      <ConfirmDialog
        open={ask}
        onCancel={() => setAsk(false)}
        onConfirm={spendCodex}
        title="Use one free Codex reset?"
        body={
          <p className="text-[14px] text-ink-2">
            This spends one of your {codex?.ok ? codex.available : ""} free resets{soonest ? ` (the one that ends ${day(soonest.expiresAt)})` : ""} and empties Codex&apos;s usage limit now. It can&apos;t be undone. It costs nothing. Steps waiting on Codex start right after.
          </p>
        }
        confirmLabel="Use reset"
      />
      <ConfirmDialog
        open={askClaude}
        onCancel={() => setAskClaude(false)}
        onConfirm={spendClaude}
        title="Use one free Claude reset?"
        body={<p className="text-[14px] text-ink-2">Nexus opens Claude Code&apos;s own reset screen and presses Yes. If Claude has no reset on offer, or you aren&apos;t at a limit, nothing is used. A used reset can&apos;t be undone. It costs nothing.</p>}
        confirmLabel="Use reset"
      />
    </div>
  );
}
