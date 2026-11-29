import { describe, expect, it } from "vitest";
import { nextStep } from "@/lib/next-step";
import type { Session } from "@/lib/types";

const s = (status: Session["status"], x: Partial<Session> = {}) => ({ status, permissions: { editFiles: true }, ...x }) as Session;

describe("continue card", () => {
  it("names the one thing a run needs, most urgent first", () => {
    expect(nextStep([s("completed"), s("failed"), s("running")])).toMatchObject({ kind: "fix", done: 1, total: 3 });
    expect(nextStep([s("running")])?.kind).toBe("watch");
    expect(nextStep([s("cancelled")])?.kind).toBe("resume");
    expect(nextStep([s("completed", { worktreeBranch: "b" })])?.kind).toBe("apply");
  });
  it("is quiet when nothing is needed", () => {
    expect(nextStep([s("completed")])).toBeNull();
    expect(nextStep([s("applied", { worktreeBranch: "b" }), s("failed", { optional: true })])).toBeNull();
    expect(nextStep([])).toBeNull();
  });
});
