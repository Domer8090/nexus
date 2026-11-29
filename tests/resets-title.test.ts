import { describe, expect, it } from "vitest";
import { shortTitle } from "@/lib/title";
import { shapeResets } from "@/runtime/agents/codex-resets";
import { candidates } from "@/runtime/clashes";
import type { Session } from "@/lib/types";

describe("shortTitle", () => {
  it("keeps the first sentence", () => {
    expect(shortTitle("The usage-limit warning fires at 80% of a window. Change that to 85%.", 80)).toBe("The usage-limit warning fires at 80% of a window");
  });
  it("never cuts mid-word", () => {
    const t = shortTitle("The usage-limit warning fires when an agent has used eighty percent of a window and more words", 40);
    expect(t.endsWith("…")).toBe(true);
    expect(t).toBe("The usage-limit warning fires when an…");
  });
  it("uses the first non-empty line", () => {
    expect(shortTitle("\n\nAdd dark mode\nmore")).toBe("Add dark mode");
  });
});

describe("shapeResets", () => {
  it("keeps available credits, soonest first, and the fullest window", () => {
    const r = shapeResets({
      ordinaryUsageAllowed: true,
      rateLimits: { primary: { usedPercent: 38, resetsAt: 1797562693 }, secondary: { usedPercent: 90, resetsAt: 1797000000 } },
      rateLimitResetCredits: {
        availableCount: "3",
        credits: [
          { id: "b", status: "available", title: "Full reset", expiresAt: 1797100856 },
          { id: "a", status: "available", title: "Full reset", expiresAt: 1796153244 },
          { id: "c", status: "redeemed", title: "Full reset", expiresAt: 1790000000 },
        ],
      },
    });
    expect(r.available).toBe(3);
    expect(r.credits.map((c) => c.id)).toEqual(["a", "b"]);
    expect(r.usedPercent).toBe(90);
  });
  it("handles accounts without reset data", () => {
    expect(shapeResets({ ordinaryUsageAllowed: null, rateLimitResetCredits: null })).toMatchObject({ available: 0, credits: [], usedPercent: null });
  });
});

describe("clash candidates", () => {
  const base = { permissions: { editFiles: true, runShell: false, network: false, isolate: true }, worktreeBranch: "nexus/x", baseRef: "abc", projectId: "p", createdAt: new Date().toISOString() } as unknown as Session;
  it("keeps live and recent editing sessions, one per folder", () => {
    const now = Date.now();
    const list = candidates(
      [
        { ...base, id: "1", cwd: "/a", status: "running" },
        { ...base, id: "2", cwd: "/a", status: "running" },
        { ...base, id: "3", cwd: "/b", status: "completed", endedAt: new Date(now - 1000).toISOString() },
        { ...base, id: "4", cwd: "/c", status: "completed", endedAt: new Date(now - 2 * 86400000).toISOString() },
        { ...base, id: "5", cwd: "/d", status: "applied" },
        { ...base, id: "6", cwd: "/e", status: "running", worktreeBranch: null },
      ] as Session[],
      now,
    );
    expect(list.map((s) => s.id)).toEqual(["1", "3"]);
  });
});
