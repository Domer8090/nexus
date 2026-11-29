"use client";

import Link from "next/link";
import { ArrowRight, X } from "lucide-react";
import { useApi, usePref } from "@/lib/client";
import { nextStep } from "@/lib/next-step";
import type { Session, Workflow } from "@/lib/types";

/** The newest run that still needs something, with the step it needs. */
export function ContinueCard() {
  const { data } = useApi<{ workflows: (Workflow & { sessions: Session[] })[] }>("/api/workflows", { interval: 8000 });
  const [hidden, setHidden] = usePref<string[]>("continueHidden", []);
  if (!data) return null;
  const w = data.workflows.slice(0, 20).map((w) => ({ w, step: nextStep(w.sessions) })).find((x) => x.step && !hidden.includes(`${x.w.id}:${x.step.kind}`));
  if (!w?.step) return null;
  const { done, total, text } = w.step;
  return (
    <section aria-label="Continue" className="panel flex flex-wrap items-center gap-4 p-5">
      <div className="min-w-0 flex-1 basis-64">
        <p className="text-[14px] text-ink-2">
          Continue, {done} of {total} steps done
        </p>
        <h2 className="mt-1 truncate text-[18px] text-ink">{w.w.name}</h2>
        <div className="mt-3 h-1 overflow-hidden rounded-full bg-line" aria-hidden>
          <div className="h-full bg-accent" style={{ width: `${(done / total) * 100}%` }} />
        </div>
      </div>
      <Link href={`/runs/${w.w.id}`} className="btn-step inline-flex h-10 items-center gap-2 rounded-[var(--radius-control)] border border-line-strong px-4 text-[14px] text-ink hover:bg-surface-2">
        {text} <ArrowRight size={15} aria-hidden />
      </Link>
      <button type="button" aria-label="Hide this" className="text-ink-3 hover:text-ink" onClick={() => setHidden([...hidden, `${w.w.id}:${w.step!.kind}`].slice(-40))}>
        <X size={16} />
      </button>
    </section>
  );
}
