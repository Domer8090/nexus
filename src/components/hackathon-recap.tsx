"use client";

import { Check, Circle } from "lucide-react";
import { useWorkspace } from "./workspace-context";
import { Button, Dialog } from "./ui";
import { api, useApi } from "@/lib/client";
import type { ReadyItem } from "@/lib/ready";
import type { Session } from "@/lib/types";

/** Shown once when a hackathon ends: what got made, and what is still open. */
export function HackathonRecap() {
  const { settings, reloadSettings } = useWorkspace();
  const h = settings?.hackathon;
  const open = !!h?.endedAt && !h.recapSeen && !!h.workflowId;
  const wf = useApi<{ sessions: Session[] }>(open ? `/api/workflows/${h!.workflowId}` : null).data;
  const ready = useApi<{ items: ReadyItem[] }>(open ? "/api/hackathon/ready" : null).data?.items;
  if (!open) return null;
  const close = async () => {
    await api("/api/hackathon", { body: { action: "recap" } }).catch(() => {});
    await reloadSettings();
  };
  const steps = wf?.sessions.filter((s) => s.role !== "revise") ?? [];
  const done = steps.filter((s) => ["completed", "applied"].includes(s.status));
  const left = ready?.filter((i) => !i.ok) ?? [];
  return (
    <Dialog
      open
      wide
      onClose={close}
      title={`${h!.name} is over`}
      footer={
        <>
          {h!.projectId && <Button onClick={() => api("/api/reveal", { body: { projectId: h!.projectId } }).catch(() => {})}>Open the folder</Button>}
          <Button variant="primary" onClick={close}>
            Done
          </Button>
        </>
      }
    >
      <p className="font-display line-clamp-3 text-[24px] leading-tight text-ink">{h!.idea}</p>
      {steps.length > 0 && (
        <p className="mt-3 text-[15px]">
          {done.length} of {steps.length} steps finished{ready ? `, ${ready.length - left.length} of ${ready.length} submission checks passed` : ""}.
        </p>
      )}
      <ul className="mt-4 grid gap-2 sm:grid-cols-2">
        {steps.map((s) => (
          <li key={s.id} className="flex items-center gap-2 text-[14px] text-ink">
            {done.includes(s) ? <Check size={16} className="text-ok" aria-label="Finished" /> : <Circle size={16} className="text-ink-3" aria-label="Not finished" />} {s.title}
          </li>
        ))}
      </ul>
      {left.length > 0 && <p className="mt-5 text-[14px]">Still open: {left.map((i) => i.label.toLowerCase()).slice(0, 4).join("; ")}.</p>}
    </Dialog>
  );
}
