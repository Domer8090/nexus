import { claudeReset } from "./agents/claude-resets";
import { codexResets, spendCodexReset } from "./agents/codex-resets";
import { audit } from "./audit";
import { getSettings } from "./settings";

/**
 * "Use free resets automatically": when a step hits a usage limit and the person turned this on in
 * Settings, Nexus spends one free reset for that agent and the step keeps going on the same agent.
 * At most one try per agent every 15 minutes, so a limit that comes straight back can't drain them.
 */

const TRY_EVERY = 15 * 60_000;
const g = globalThis as unknown as { __nexusResetTries?: Map<string, number> };
const lastTry = (g.__nexusResetTries ??= new Map<string, number>());

export const autoResetsOn = () => getSettings().autoResets === true;

export async function spendFreeReset(agentId: string, cwd: string): Promise<{ ok: boolean; text: string }> {
  if (!autoResetsOn()) return { ok: false, text: "Automatic resets are off." };
  const at = lastTry.get(agentId) ?? 0;
  if (Date.now() - at < TRY_EVERY) return { ok: false, text: "Nexus already tried a free reset for this agent in the last 15 minutes." };
  lastTry.set(agentId, Date.now());
  try {
    if (agentId === "codex") {
      const r = await codexResets(true);
      if (!r.available) return { ok: false, text: "Codex has no free resets left." };
      if (r.allowed !== false && (r.usedPercent ?? 0) < 100) return { ok: false, text: "Codex still has room, so no reset was spent." };
      const outcome = await spendCodexReset();
      audit("limits.reset", `codex auto ${outcome}`);
      return outcome === "reset" ? { ok: true, text: `Used one free Codex reset (${r.available - 1} left).` } : { ok: false, text: `Codex said ${outcome}.` };
    }
    if (agentId === "claude-code") {
      const r = await claudeReset(cwd, true);
      audit("limits.reset", `claude-code auto ${r.outcome}`);
      return { ok: r.outcome === "reset", text: r.text };
    }
    return { ok: false, text: "This agent has no free resets Nexus can use." };
  } catch (e) {
    return { ok: false, text: (e as Error).message };
  }
}
