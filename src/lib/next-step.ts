import type { Session } from "./types";

export type NextStep = { kind: "watch" | "fix" | "resume" | "apply"; text: string; done: number; total: number };

/** What an unfinished run still needs from the person, or null when it needs nothing. */
export function nextStep(sessions: Session[]): NextStep | null {
  const real = sessions.filter((s) => s.status !== "discarded");
  if (!real.length) return null;
  const done = real.filter((s) => s.status === "completed" || s.status === "applied").length;
  const of = (kind: NextStep["kind"], text: string) => ({ kind, text, done, total: real.length });
  if (real.some((s) => s.status === "failed" && !s.optional)) return of("fix", "Fix what stopped");
  if (real.some((s) => ["running", "starting", "queued"].includes(s.status))) return of("watch", "See it build");
  if (real.some((s) => s.status === "cancelled" && !s.optional)) return of("resume", "Pick it up again");
  if (real.some((s) => s.worktreeBranch && s.permissions.editFiles && s.status === "completed")) return of("apply", "Review and apply");
  return null;
}
