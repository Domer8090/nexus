import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { agentEnv, which } from "../proc";

/**
 * Claude's free limit resets. Claude Code offers them only in its terminal screen, through the
 * hidden `/limit-reset` command, and only while the account has a reset on offer. Nexus starts
 * `claude /limit-reset` in a pseudo-terminal (macOS `script`), reads the screen, and presses
 * "Yes" only when told to. It never answers the folder-trust question: the folder must already be
 * trusted in Claude Code.
 */

export type ClaudeResetOutcome = "reset" | "offered" | "none" | "needs-trust" | "unavailable";
export type ClaudeReset = { outcome: ClaudeResetOutcome; text: string };

/** Strips terminal codes and squeezes the screen into one line. Exported for tests. */
export const screenText = (raw: string) =>
  raw
    .replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, "")
    .replace(/\x1b\[[0-9;?<>=]*[ -/]*[@-~]/g, " ")
    .replace(/\x1b[()][A-Z0-9]|\x1b[=>78DEHMc]/g, "")
    .replace(/[^\S\n]+/g, " ")
    .replace(/\s+/g, " ");

/** What the screen says, in Nexus's terms. Exported for tests. */
export function readScreen(t: string): { state: "trust" | "none" | "offer" | "done" | "failed" | "wait"; text: string } {
  if (/Yes, I trust this folder/.test(t)) return { state: "trust", text: "Claude Code hasn't been told to trust this folder yet." };
  if (/Unknown command:? ?\/limit-reset/.test(t)) return { state: "none", text: "Claude has no free reset on offer for this account right now." };
  const none = t.match(/(No reset to use|Your reset only works at a usage limit[^·]*|Your limits are clear|Your limit had already reset on its own|you're not at a usage limit right now)/);
  if (none) return { state: "none", text: `${none[1].trim()}. Nothing was used.` };
  const failed = t.match(/(Couldn't reset your (?:5-hour )?limits?[^·]*|Couldn't check for a reset right now|Your reset can't be used right now|This reset isn't available any more|Resets can't be used while[^·]*)/);
  if (failed) return { state: "failed", text: `${failed[1].trim()}.` };
  const done = t.match(/(Reset used[^·]*|5-hour limit reset[^·]*|Weekly reset used[^·]*|limits are already being reset)/);
  if (done) return { state: "done", text: `Claude is reset. ${done[1].trim()}.` };
  if (/Yes, use my/.test(t)) return { state: "offer", text: "Claude has a free reset ready." };
  return { state: "wait", text: "" };
}

/** True when Claude Code trusts this folder or one above it (its own ~/.claude.json). */
export function claudeTrusts(dir: string): boolean {
  try {
    const j = JSON.parse(fs.readFileSync(path.join(os.homedir(), ".claude.json"), "utf8")) as { projects?: Record<string, { hasTrustDialogAccepted?: boolean }> };
    const trusted = Object.entries(j.projects ?? {}).filter(([, v]) => v.hasTrustDialogAccepted).map(([k]) => path.resolve(k));
    let d = path.resolve(dir);
    for (;;) {
      if (trusted.includes(d)) return true;
      const up = path.dirname(d);
      if (up === d) return false;
      d = up;
    }
  } catch {
    return false;
  }
}

// One reset screen at a time across the process (Next may load this module more than once).
const g = globalThis as unknown as { __nexusClaudeReset?: { busy: boolean } };
const lock = (g.__nexusClaudeReset ??= { busy: false });

/**
 * Opens Claude Code's reset screen in `cwd`. With `use`, presses "Yes, use my reset" when Claude
 * offers one; without it, only reports what is on offer and backs out with Esc.
 */
export async function claudeReset(cwd: string, use: boolean, timeoutMs = 45_000): Promise<ClaudeReset> {
  if (!which("claude")) return { outcome: "unavailable", text: "Claude Code isn't installed." };
  if (!claudeTrusts(cwd)) return { outcome: "needs-trust", text: `Open Claude Code once in ${cwd.replace(os.homedir(), "~")} and trust the folder, then Nexus can use Claude's resets there.` };
  if (lock.busy) return { outcome: "unavailable", text: "A Claude reset is already being checked. Try again in a moment." };
  lock.busy = true;
  try {
    return await new Promise<ClaudeReset>((resolve) => {
      const env: NodeJS.ProcessEnv = { ...agentEnv(), TERM: "xterm-256color", COLUMNS: "120", LINES: "40" };
      for (const k of Object.keys(env)) if (k.startsWith("CLAUDE_CODE_") || k === "CLAUDECODE") delete env[k];
      const child = spawn("/usr/bin/script", ["-q", "/dev/null", which("claude")!, "/limit-reset"], { cwd, env, stdio: ["pipe", "pipe", "pipe"] });
      let raw = "";
      let pressed = false;
      let mark = 0;
      let finished = false;
      const end = (r: ClaudeReset) => {
        if (finished) return;
        finished = true;
        clearTimeout(timer);
        try {
          child.stdin.write("\x03\x03");
        } catch {}
        setTimeout(() => child.kill("SIGKILL"), 600);
        resolve(r);
      };
      const timer = setTimeout(
        () => end(pressed ? { outcome: "unavailable", text: "Claude didn't confirm the reset in time. Check claude.ai/settings/usage." } : { outcome: "unavailable", text: "Claude Code didn't show its reset screen in time." }),
        timeoutMs,
      );
      child.on("error", () => end({ outcome: "unavailable", text: "Couldn't open Claude Code." }));
      child.on("close", () => end({ outcome: "unavailable", text: "Claude Code closed before it answered." }));
      child.stdin.on("error", () => {});
      child.stdout.on("data", (d: Buffer) => {
        raw = (raw + d.toString()).slice(-60_000);
        // After "Yes" only the new part of the screen counts, so old lines can't be misread.
        const s = readScreen(screenText(pressed ? raw.slice(mark) : raw));
        if (s.state === "trust") return end({ outcome: "needs-trust", text: `${s.text} Open Claude Code once in that folder and trust it.` });
        if (s.state === "none") return end({ outcome: "none", text: s.text });
        if (s.state === "failed") return end({ outcome: "unavailable", text: s.text });
        if (s.state === "done" && pressed) return end({ outcome: "reset", text: s.text });
        if (s.state === "offer" && !pressed && !mark) {
          if (!use) {
            child.stdin.write("\x1b");
            return end({ outcome: "offered", text: s.text });
          }
          // "Yes, use my reset" is the first choice and selected by default.
          // From here on only new screen text counts, so the offer's own words can't read as "done".
          pressed = true;
          mark = raw.length;
          setTimeout(() => {
            mark = raw.length;
            child.stdin.write("\r");
          }, 400);
        }
      });
    });
  } finally {
    lock.busy = false;
  }
}
