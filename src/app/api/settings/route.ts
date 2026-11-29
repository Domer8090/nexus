import { connection } from "next/server";
import { z } from "zod";
import { bad, body } from "@/lib/api";
import { audit } from "@/runtime/audit";
import { getSettings, saveSettings } from "@/runtime/settings";
import { DETAILS, GOALS, LEVELS, UI_MODES } from "@/lib/modes";
import { CONCISE_MODES, PREFERENCES, type Settings } from "@/lib/types";

/** Settings as the screen sees them: phones without their token hashes. */
const shown = (s: Settings) => ({ ...s, phones: (s.phones ?? []).map((p) => ({ id: p.id, name: p.name, pairedAt: p.pairedAt, lastSeen: p.lastSeen })) });

export async function GET() {
  await connection();
  return Response.json({ settings: shown(getSettings()) });
}

const schema = z
  .object({
    concurrency: z.number().int().min(1).max(8),
    defaultConcise: z.enum(CONCISE_MODES),
    defaultPreference: z.enum(PREFERENCES),
    defaultPermissions: z.object({ editFiles: z.boolean(), runShell: z.boolean(), network: z.boolean(), isolate: z.boolean() }),
    ollamaModel: z.string().max(80).nullable(),
    claudeModel: z.string().max(80).nullable(),
    codexModel: z.string().max(80).nullable(),
    projectMap: z.boolean(),
    leanContext: z.boolean(),
    keepAwake: z.boolean(),
    autoResets: z.boolean(),
    mode: z.enum(UI_MODES),
    onboarded: z.boolean(),
    profile: z.object({ level: z.enum(LEVELS), goal: z.enum(GOALS), detail: z.enum(DETAILS) }),
    toured: z.array(z.enum(UI_MODES)).max(3),
    backupNetwork: z
      .string()
      .trim()
      .max(64)
      .regex(/^[^\u0000-\u001f]*$/)
      .nullable()
      .transform((v) => v || null),
  })
  .partial();

export async function PATCH(req: Request) {
  const p = schema.safeParse(await body(req));
  if (!p.success) return bad("Invalid settings.");
  const s = saveSettings(p.data);
  audit("settings.update", Object.keys(p.data).join(","));
  return Response.json({ settings: shown(s) });
}
