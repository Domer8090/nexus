import { connection } from "next/server";
import { z } from "zod";
import { claudeReset, claudeTrusts } from "@/runtime/agents/claude-resets";
import { codexResets, spendCodexReset } from "@/runtime/agents/codex-resets";
import { getSettings } from "@/runtime/settings";
import { listProjects } from "@/runtime/workspace";
import { resumeAfterReset } from "@/runtime/sessions";
import { audit } from "@/runtime/audit";
import { bad } from "@/lib/api";

const CLAUDE_USAGE_URL = "https://claude.ai/settings/usage";

/** A project folder Claude Code already trusts, where its reset screen can open. */
const claudeDir = () => listProjects().find((p) => claudeTrusts(p.path))?.path ?? null;

/** Free limit resets. Codex's come from the Codex app server; Claude's from Claude Code's reset screen. */
export async function GET() {
  await connection();
  const codex = await codexResets(true).then(
    (r) => ({ ok: true as const, ...r }),
    (e: Error) => ({ ok: false as const, error: e.message }),
  );
  return Response.json({ codex, claude: { url: CLAUDE_USAGE_URL, canUse: !!claudeDir() }, auto: getSettings().autoResets === true });
}

const Body = z.discriminatedUnion("agent", [
  z.object({ agent: z.literal("codex"), creditId: z.string().max(200).optional(), key: z.string().uuid() }),
  z.object({ agent: z.literal("claude-code"), use: z.boolean().default(false) }),
]);

/**
 * Codex: spends one reset (the person pressed the button and confirmed), then runs waiting steps.
 * Claude Code: with `use`, Nexus presses "Yes" on Claude Code's own reset screen (the person
 * pressed the button and confirmed). Without it, the person reset it on claude.ai and Nexus only
 * runs the waiting steps.
 */
export async function POST(req: Request) {
  await connection();
  const parsed = Body.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return bad("Bad request.");
  const b = parsed.data;
  try {
    if (b.agent === "codex") {
      const outcome = await spendCodexReset(b.creditId, b.key);
      audit("limits.reset", `codex ${outcome}`);
      const started = outcome === "reset" || outcome === "alreadyRedeemed" ? resumeAfterReset("codex") : 0;
      return Response.json({ outcome, started });
    }
    if (b.use) {
      const dir = claudeDir();
      if (!dir) return bad("Open Claude Code once in one of your Nexus projects and trust the folder. Then Nexus can use Claude's resets.", 409);
      const r = await claudeReset(dir, true);
      audit("limits.reset", `claude-code ${r.outcome}`);
      return Response.json({ outcome: r.outcome, text: r.text, started: r.outcome === "reset" ? resumeAfterReset("claude-code") : 0 });
    }
    audit("limits.reset", "claude-code resumed after a reset on claude.ai");
    return Response.json({ outcome: "reset", started: resumeAfterReset("claude-code") });
  } catch (e) {
    return bad((e as Error).message, 502, "agent");
  }
}
