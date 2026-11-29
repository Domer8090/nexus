import { connection } from "next/server";
import { z } from "zod";
import { codexResets, spendCodexReset } from "@/runtime/agents/codex-resets";
import { resumeAfterReset } from "@/runtime/sessions";
import { audit } from "@/runtime/audit";
import { bad } from "@/lib/api";

const CLAUDE_USAGE_URL = "https://claude.ai/settings/usage";

/** Free limit resets: Codex's come from the Codex CLI; Claude's are used on Claude's own page. */
export async function GET() {
  await connection();
  const codex = await codexResets(true).then(
    (r) => ({ ok: true as const, ...r }),
    (e: Error) => ({ ok: false as const, error: e.message }),
  );
  return Response.json({ codex, claude: { url: CLAUDE_USAGE_URL } });
}

const Body = z.discriminatedUnion("agent", [
  z.object({ agent: z.literal("codex"), creditId: z.string().max(200).optional(), key: z.string().uuid() }),
  z.object({ agent: z.literal("claude-code") }),
]);

/**
 * Codex: spends one reset (the person pressed the button and confirmed), then runs waiting steps.
 * Claude Code: the person reset it on claude.ai; Nexus only runs the waiting steps.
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
    audit("limits.reset", "claude-code resumed after a reset on claude.ai");
    return Response.json({ outcome: "reset", started: resumeAfterReset("claude-code") });
  } catch (e) {
    return bad((e as Error).message, 502, "agent");
  }
}
