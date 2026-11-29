import { z } from "zod";
import { shortTitle } from "@/lib/title";
import { bad, body } from "@/lib/api";
import { audit } from "@/runtime/audit";
import { pickAgent, saveImages } from "@/runtime/ask";
import { createWorkflow } from "@/runtime/sessions";
import { getSettings } from "@/runtime/settings";
import { getProject } from "@/runtime/workspace";

const schema = z.object({
  projectId: z.string().min(1),
  request: z.string().trim().min(1, "Say what you want the agents to add.").max(8000),
  images: z.array(z.string().max(12_000_000)).max(6).default([]),
  /** Empty means Auto: the local model picks. */
  agentId: z.string().max(60).optional(),
  model: z.string().max(80).nullable().optional(),
  /** Plan: reads and plans only, never edits. Build: edits in its own worktree. */
  mode: z.enum(["build", "plan"]).default("build"),
});

const PLAN_ONLY = "Plan only. Do not edit, create or delete any file and do not run commands that change anything. Read the code you need, then reply with a short numbered plan: the files to change, what to change in each, and the risks.";

/** One request from the Advanced workspace: the local model picks the agent, Nexus starts it. */
export async function POST(req: Request) {
  const p = schema.safeParse(await body(req));
  if (!p.success) return bad(p.error.issues[0]?.message ?? "Invalid request.");
  const project = getProject(p.data.projectId);
  if (!project) return bad("Pick a project first.");
  let files: string[];
  try {
    files = saveImages(p.data.images);
  } catch (e) {
    return bad((e as Error).message);
  }
  const st = getSettings();
  let pick;
  try {
    pick = await pickAgent(p.data.request, files.length > 0, st, p.data.agentId ? { agentId: p.data.agentId, model: p.data.model } : undefined);
  } catch (e) {
    return bad((e as Error).message);
  }
  const plan = p.data.mode === "plan";
  const brief = [plan ? PLAN_ONLY : "", p.data.request, files.length ? `Screenshots attached (${files.length}). Look at them before you change anything:\n${files.map((f) => `- ${f}`).join("\n")}` : ""].filter(Boolean).join("\n\n");
  const { sessions } = await createWorkflow({
    projectId: project.id,
    preset: "solo",
    goal: p.data.request,
    brief,
    tasks: [{ role: plan ? "plan" : pick.role, agentId: pick.agentId, title: `${plan ? "Plan: " : ""}${shortTitle(p.data.request)}`, brief, model: pick.model }],
    skills: [],
    concise: st.defaultConcise,
    permissions: plan ? { ...st.defaultPermissions, editFiles: false, isolate: false } : st.defaultPermissions,
    attachments: files,
  });
  audit("advanced.ask", `${sessions[0].id} agent=${pick.agentId} by=${pick.by} mode=${p.data.mode} images=${files.length}`);
  return Response.json({ session: sessions[0], pick });
}
