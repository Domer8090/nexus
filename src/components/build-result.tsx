"use client";

import { useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { ArrowRight, ExternalLink, FolderOpen, Users } from "lucide-react";
import { ReviewChanges } from "./review-changes";
import { AskFriend } from "./ask-friend";
import { Button, Toast, cx } from "./ui";
import { api, useApi } from "@/lib/client";
import { shortTitle } from "@/lib/title";
import type { Session } from "@/lib/types";

const took = (ms: number) => {
  const m = Math.round(ms / 60_000);
  return m < 1 ? "under a minute" : m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60} min`;
};

/** The end of a build: the page itself, what was made, how long it took, and the one next step. */
export function BuildResult({ name, sessions, onChanged }: { name: string; sessions: Session[]; onChanged: () => void }) {
  const done = sessions.filter((s) => s.permissions.editFiles && s.startedAt && ["completed", "applied"].includes(s.status)).sort((a, b) => a.startedAt!.localeCompare(b.startedAt!));
  const last = done.at(-1);
  const built = done.find((s) => s.title === "Build it") ?? last;
  const view = useApi<{ url: string | null; version: number }>(last ? `/api/view?session=${last.id}` : null).data;
  const diff = useApi<{ files: unknown[] }>(last ? `/api/sessions/${last.id}/diff` : null).data;
  const [review, setReview] = useState(false);
  const [friend, setFriend] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  if (!last) return null;
  const notify = (m: string) => {
    setToast(m);
    window.setTimeout(() => setToast(null), 4000);
  };
  const start = Math.min(...sessions.filter((s) => s.startedAt).map((s) => Date.parse(s.startedAt!)));
  const end = Math.max(...sessions.filter((s) => s.endedAt).map((s) => Date.parse(s.endedAt!)));
  const clean = (built?.summary ?? "").replace(/```[\s\S]*?(```|$)/g, "").replace(/^\s*[-*] \[[ xX?]\].*$/gm, "").replace(/\n{3,}/g, "\n\n").trim();
  // The agent's first sentence is the headline; the rest (usually a short list) sits under it.
  const m = clean.match(/^([^\n]+?[.!?])(\s|$)/);
  const headline = (m?.[1] ?? "").length > 12 && (m?.[1] ?? "").length < 220 ? m![1] : shortTitle(name, 80);
  const rest = m && headline === m[1] ? clean.slice(m[1].length).trim() : clean;
  const steps = sessions.filter((s) => s.status === "completed" || s.status === "applied").length;
  const files = diff?.files?.length;
  const facts = [Number.isFinite(start) && end > start ? `Made in ${took(end - start)}` : null, files != null ? `${files} file${files === 1 ? "" : "s"} changed` : null, `${steps} step${steps === 1 ? "" : "s"}`].filter(Boolean);
  const toApply = !!last.worktreeBranch && last.status !== "applied";
  return (
    <section aria-label="Result" className={cx("unfold grid overflow-hidden rounded-[var(--radius-dock)] border border-line-strong bg-surface", view?.url && "md:grid-cols-[1fr_1.2fr]")}>
      {view?.url && <iframe key={view.version} src={view.url} title="The finished page" tabIndex={-1} className="pointer-events-none h-64 w-full bg-white md:order-2 md:h-full md:min-h-80" />}
      <div className="flex min-w-0 flex-col gap-4 p-5 sm:p-7">
        <p className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[13px] text-ink-3">
          <span className="inline-flex items-center gap-1.5 font-medium text-ok">
            <span className="size-2 rounded-full bg-ok" aria-hidden /> Done
          </span>
          {facts.map((f) => (
            <span key={f}>{f}</span>
          ))}
        </p>
        <h2 className="font-display max-w-[40ch] text-[24px] leading-[1.2] text-ink sm:text-[28px]">{headline}</h2>
        {rest && (
          <div className="prose-nexus max-w-[72ch] !text-[15px] text-ink-2">
            <ReactMarkdown remarkPlugins={[remarkGfm]}>{rest.slice(0, 1400)}</ReactMarkdown>
          </div>
        )}
        <p className="text-[14px] text-ink">{toApply ? "Next: look it over, then copy it into your project. A friend can check it too." : view?.url ? "Next: try it, then ask a friend to look it over." : "Next: ask a friend, classmate or teacher to look it over."}</p>
        <div className="mt-auto flex flex-wrap gap-2">
          {toApply ? (
            <Button variant="primary" size="lg" onClick={() => setReview(true)}>
              Review and apply <ArrowRight size={15} aria-hidden />
            </Button>
          ) : view?.url ? (
            <a href={view.url} target="_blank" rel="noreferrer" className="btn-step inline-flex h-10 items-center gap-2 rounded-[var(--radius-control)] border border-accent bg-accent px-4 text-[14px] font-medium text-accent-ink hover:bg-accent-hover">
              Try it <ExternalLink size={14} aria-hidden />
            </a>
          ) : null}
          <Button variant={!toApply && !view?.url ? "primary" : "secondary"} size="lg" onClick={() => setFriend(true)} title="Make one file a friend can open on any device, even a phone. They leave notes; you choose what the agent acts on.">
            <Users size={15} aria-hidden /> Ask a friend
          </Button>
          {!toApply && (
            <Button size="lg" onClick={() => setReview(true)}>
              See the changes
            </Button>
          )}
          <Button size="lg" variant="ghost" onClick={() => api("/api/reveal", { body: { sessionId: last.id } }).catch((e: Error) => notify(e.message))}>
            <FolderOpen size={15} aria-hidden /> Finder
          </Button>
        </div>
      </div>
      <AskFriend s={last} open={friend} onClose={() => setFriend(false)} onChanged={onChanged} notify={notify} />
      <ReviewChanges s={last} open={review} onClose={() => setReview(false)} onChanged={onChanged} notify={notify} projectName={name} />
      <Toast message={toast} />
    </section>
  );
}
