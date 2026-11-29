import { connection } from "next/server";
import { processTrees, resumeCommand } from "@/runtime/advanced";
import { listSessions, runningPids } from "@/runtime/sessions";
import { clashes } from "@/runtime/clashes";

/** Sessions for the Advanced workspace with their pid, process tree and resume command, plus files two live sessions both changed. */
export async function GET() {
  await connection();
  const sessions = listSessions({ limit: 80 });
  const pids = runningPids();
  const [trees, clash] = await Promise.all([processTrees(), clashes(sessions).catch(() => [])]);
  return Response.json({
    clashes: clash,
    sessions: sessions.map((s) => ({ ...s, pid: pids[s.id] ?? null, procs: trees[s.id] ?? [], resume: resumeCommand(s) })),
  });
}
