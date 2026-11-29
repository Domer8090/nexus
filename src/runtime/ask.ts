import fs from "node:fs";
import path from "node:path";
import { bestModel } from "@/lib/model-pick";
import { canLaunch, detectAll } from "./agents/registry";
import { newId } from "./ids";
import { describe, limitsFor } from "./limits";
import { nexusHome } from "./paths";
import type { AgentStatus, SessionRole } from "@/lib/types";

/**
 * "Ask the agents": one request plus optional images. Plain rules pick the first ready agent with
 * room in its limits and size the model from the request. No model call, so it answers at once.
 */

export type Pick = { agentId: string; agentName: string; model: string | null; role: SessionRole; why: string; by: "ollama" | "rules" };

const IMAGE = /^data:image\/(png|jpeg|webp|gif);base64,([A-Za-z0-9+/=]+)$/;
const MAX_IMAGE = 8 * 1024 * 1024;

/** Saves pasted or uploaded images under ~/.nexus/attachments/<id>/, never inside the project. */
export function saveImages(images: string[]): string[] {
  if (!images.length) return [];
  const dir = path.join(nexusHome(), "attachments", newId("att"));
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  return images.map((d, i) => {
    const m = d.match(IMAGE);
    if (!m) throw new Error("Only PNG, JPEG, WebP or GIF images can be attached.");
    const buf = Buffer.from(m[2], "base64");
    if (buf.length > MAX_IMAGE) throw new Error("Each image must be under 8 MB.");
    const file = path.join(dir, `image-${i + 1}.${m[1] === "jpeg" ? "jpg" : m[1]}`);
    fs.writeFileSync(file, buf, { mode: 0o600 });
    return file;
  });
}

function fitsRequest(a: AgentStatus, hasImages: boolean) {
  if (!canLaunch(a) || !a.nexusCapabilities.includes("edits-project")) return false;
  // Ollama gets no image input from Nexus, so image requests go to an account agent.
  return !hasImages || a.kind !== "local-runtime";
}

export async function pickAgent(request: string, hasImages: boolean, set: { claudeModel?: string | null; codexModel?: string | null }, choose?: { agentId: string; model?: string | null }): Promise<Pick> {
  if (choose) {
    // The person picked the agent: no routing, only checks that it can do the job.
    const a = (await detectAll()).find((x) => x.id === choose.agentId);
    if (!a || !fitsRequest(a, hasImages)) throw new Error(a ? `${a.displayName} can't take this${hasImages ? " (it can't read images here)" : ""}. Pick another agent or Auto.` : "That agent isn't installed.");
    const lim = limitsFor(a.id);
    const model = choose.model || bestModel(a, "build", set);
    return { agentId: a.id, agentName: a.displayName, model, role: "solo", why: `You picked ${a.displayName}.${lim && lim.level !== "ok" ? ` ${describe(lim)}` : ""}`, by: "rules" };
  }
  const all = (await detectAll()).filter((a) => fitsRequest(a, hasImages));
  // Skip agents that already reported a full usage limit, unless nothing else is ready.
  const open = all.filter((a) => limitsFor(a.id)?.level !== "out");
  const ready = open.length ? open : all;
  if (!ready.length) throw new Error(hasImages ? "No signed-in agent that can read images and edit files. Sign in to Claude Code or Codex in Agents." : "No agent is ready to edit files. Check Agents.");
  const result = (a: AgentStatus, size: "small" | "large", why: string, by: Pick["by"]): Pick => {
    let model = bestModel(a, "build", set);
    if (a.id === "claude-code" && !set.claudeModel) model = size === "large" ? "opus" : "sonnet";
    const lim = limitsFor(a.id);
    const warn = lim && lim.level !== "ok" ? ` ${describe(lim)}` : "";
    return { agentId: a.id, agentName: a.displayName, model, role: "solo", why: `${why}${warn}`, by };
  };
  // Rules only: instant. A model call here made every message wait several seconds.
  const a = ready.find((x) => x.kind !== "local-runtime") ?? ready[0];
  const large = hasImages || request.length > 400 || /\b(feature|screen|page|refactor|build|app)\b/i.test(request);
  return result(a, large ? "large" : "small", `${a.displayName} is the first signed-in agent with room in its limits${large ? ", on its strongest model for a bigger job" : ""}.`, "rules");
}
