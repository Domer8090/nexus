import fs from "node:fs";
import { z } from "zod";
import { bad, body } from "@/lib/api";
import { resumeCommand } from "@/runtime/advanced";
import { audit } from "@/runtime/audit";
import { run } from "@/runtime/proc";
import { getSession } from "@/runtime/sessions";

const schema = z.object({ sessionId: z.string().min(1).max(64) });

const q = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

// The command goes in as an argument, never pasted into the script, so no quoting can break out of it.
const TERMINAL = ["-e", "on run argv", "-e", 'tell application "Terminal"', "-e", "do script (item 1 of argv)", "-e", "activate", "-e", "end tell", "-e", "end run"];

/**
 * Opens macOS Terminal on a session's own agent chat (`claude --resume` / `codex resume`), so you
 * can carry on by hand exactly where the agent is. A step still working opens on its folder only,
 * because a second copy of a live chat would fork it.
 */
export async function POST(req: Request) {
  const p = schema.safeParse(await body(req));
  if (!p.success) return bad("Invalid request.");
  const s = getSession(p.data.sessionId);
  if (!s) return bad("Session not found.", 404);
  if (process.platform !== "darwin") return bad(`Open a terminal yourself in ${s.cwd}`);
  if (!fs.existsSync(s.cwd)) return bad("This session's folder is gone (its changes were applied or discarded).");
  const live = ["queued", "starting", "running"].includes(s.status);
  const resume = live ? null : resumeCommand(s);
  // The first time, macOS asks whether Nexus may control Terminal, so give the person time to answer.
  const r = await run("osascript", [...TERMINAL, resume ?? `cd ${q(s.cwd)}`], { timeoutMs: 60_000 });
  if (r.code !== 0) {
    // No permission to control Terminal: at least open the folder, and bring it forward.
    const o = await run("open", ["-a", "Terminal", s.cwd], { timeoutMs: 5000 });
    if (o.code !== 0) return bad("Could not open Terminal.");
    await run("osascript", ["-e", 'tell application "Terminal" to activate'], { timeoutMs: 5000 });
    audit("advanced.terminal", s.cwd);
    return Response.json({ ok: true, resumed: false, note: "Opened the folder. To open the chat too, allow Nexus to control Terminal in System Settings, Privacy & Security, Automation." });
  }
  audit("advanced.terminal", resume ? `resume ${s.id}` : s.cwd);
  return Response.json({ ok: true, resumed: !!resume, note: resume ? "Opened this chat in Terminal." : live ? "Opened its folder. The chat opens here once the step finishes." : "Opened its folder. This agent has no chat to reopen." });
}
