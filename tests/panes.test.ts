import { describe, expect, it } from "vitest";
import { closePane, openPane, replacePane, resizePanes } from "@/lib/panes";

describe("Advanced panes", () => {
  it("splits in two when another session is clicked, then reuses the focused pane", () => {
    const one = { ids: ["a"], focus: 0 };
    const two = openPane(one, "b", 1);
    expect(two).toEqual({ ids: ["a", "b"], focus: 1 });
    expect(openPane(two, "c", 2)).toEqual({ ids: ["a", "c"], focus: 1 });
    expect(openPane(two, "a", 2)).toEqual({ ids: ["a", "b"], focus: 0 });
    expect(openPane(two, "c", 4).ids).toEqual(["a", "b", "c"]);
  });
  it("collapses on close and keeps focus on the same session", () => {
    expect(closePane({ ids: ["a", "b"], focus: 1 }, 0)).toEqual({ ids: ["b"], focus: 0 });
    expect(closePane({ ids: ["a"], focus: 0 }, 0)).toEqual({ ids: [], focus: 0 });
    expect(replacePane({ ids: ["a", "b"], focus: 0 }, 0, "b")).toEqual({ ids: ["a", "b"], focus: 1 });
  });
  it("resizes around the focused pane", () => {
    expect(resizePanes({ ids: ["a", "b", "c", "d"], focus: 2 }, 1, [])).toEqual({ ids: ["c"], focus: 0 });
    expect(resizePanes({ ids: ["a"], focus: 0 }, 4, ["a", "b", "c"]).ids).toEqual(["a", "b", "c"]);
  });
});
