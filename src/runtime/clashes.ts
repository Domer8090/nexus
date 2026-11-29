import { diff, overlaps } from "./workspace";
import type { Session } from "@/lib/types";

/**
 * Like jcode's swarm notices: when two sessions in the same project change the same file in
 * separate worktrees, both should know before either is applied. Diffs are cached briefly so
 * the Advanced poll doesn't run git every few seconds.
 */

const cache = new Map<string, { at: number; files: string[] }>();
const TTL = 15_000;
const DAY = 24 * 60 * 60 * 1000;

async function filesOf(s: Session): Promise<string[]> {
  const hit = cache.get(s.id);
  const live = s.status === "running" || s.status === "starting";
  if (hit && (!live || Date.now() - hit.at < TTL) && (live || hit.at > Date.parse(s.endedAt ?? "0"))) return hit.files;
  const d = await diff(s.cwd, s.baseRef);
  const files = "error" in d ? [] : d.files.map((f) => f.path);
  cache.set(s.id, { at: Date.now(), files });
  return files;
}

/** Sessions that may still be applied: editing, in their own worktree, live or ended in the last day. */
export function candidates(sessions: Session[], now = Date.now()): Session[] {
  const seen = new Set<string>();
  return sessions
    .filter((s) => s.permissions.editFiles && s.worktreeBranch && s.baseRef)
    .filter((s) => ["running", "starting", "completed", "failed", "cancelled"].includes(s.status))
    .filter((s) => s.status === "running" || s.status === "starting" || now - Date.parse(s.endedAt ?? s.createdAt) < DAY)
    .filter((s) => (seen.has(s.cwd) ? false : (seen.add(s.cwd), true)))
    .slice(0, 8);
}

export async function clashes(sessions: Session[]): Promise<{ file: string; sessions: string[] }[]> {
  const list = candidates(sessions);
  const byProject = new Map<string, Session[]>();
  for (const s of list) byProject.set(s.projectId, [...(byProject.get(s.projectId) ?? []), s]);
  const out: { file: string; sessions: string[] }[] = [];
  for (const group of byProject.values()) {
    if (group.length < 2 || !group.some((s) => s.status === "running" || s.status === "starting")) continue;
    const changed = await Promise.all(group.map(async (s) => ({ sessionId: s.id, files: await filesOf(s).catch(() => []) })));
    out.push(...overlaps(changed));
  }
  return out;
}
