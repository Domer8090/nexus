"use client";

import { useState } from "react";
import { Copy, Smartphone, Trash2 } from "lucide-react";
import { Button, Dialog } from "./ui";
import { api, useApi } from "@/lib/client";

type Phone = { id: string; name: string; pairedAt: string; lastSeen: string | null };
type Data = { phones: Phone[]; addresses: { lan: string[]; tailscale: string[] }; tailscale: { installed: boolean; ip: string | null }; gateway: { running: boolean; port: number; error: string | null } };
type Pair = { link: string; svg: string; hosts: string[]; id: string };

const ago = (iso: string | null) => (iso ? new Date(iso).toLocaleString([], { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : null);

/** Pairs Nexus for iPhone with this Mac: a QR code holds the key, so it never goes over the network. */
export function PhonePairing() {
  const { data, reload } = useApi<Data>("/api/phone");
  const [pair, setPair] = useState<Pair | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);

  const start = async () => {
    setBusy(true);
    setMsg(null);
    try {
      setPair(await api<Pair>("/api/phone", { body: { action: "pair", name: "iPhone" } }));
      reload();
    } catch (e) {
      setMsg((e as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const remove = async (id: string) => {
    await api("/api/phone", { body: { action: "unpair", id } }).catch((e: Error) => setMsg(e.message));
    reload();
  };
  const close = () => {
    setPair(null);
    reload();
  };

  return (
    <div className="flex flex-col gap-4">
      <p className="text-[14px] text-ink-2">
        Talk to your agents from your phone: see each run, send a message, review and apply changes, start a task. Your Mac does the work, so leave Nexus open.
      </p>
      <div className="flex flex-col gap-2">
        {data?.phones.map((p) => (
          <div key={p.id} className="flex items-center gap-3 rounded-[var(--radius-control)] border border-line px-3 py-2">
            <Smartphone size={16} className="text-ink-3" aria-hidden />
            <p className="min-w-0 flex-1 text-[14px] text-ink">
              {p.name} <span className="text-ink-3">{p.lastSeen ? `· last seen ${ago(p.lastSeen)}` : "· not connected yet"}</span>
            </p>
            <Button size="sm" variant="ghost" aria-label={`Remove ${p.name}`} onClick={() => remove(p.id)}>
              <Trash2 size={14} aria-hidden /> Remove
            </Button>
          </div>
        ))}
      </div>
      <div className="flex flex-wrap items-center gap-3">
        <Button variant="primary" onClick={start} disabled={busy}>
          <Smartphone size={15} aria-hidden /> Pair a phone
        </Button>
        {data && (
          <p className="text-[13px] text-ink-3">
            {data.tailscale.ip
              ? `Works on this Wi-Fi and anywhere through Tailscale (${data.tailscale.ip}).`
              : data.tailscale.installed
                ? "Works on this Wi-Fi. Sign in to Tailscale on both to use it away from home."
                : "Works on this Wi-Fi. To use it away from home, install Tailscale (free) on this Mac and your phone."}
          </p>
        )}
      </div>
      {data?.gateway.error && <p className="text-[13px] text-danger">{data.gateway.error}</p>}
      {msg && <p role="status" className="text-[13px] text-ink-2">{msg}</p>}
      <Dialog open={!!pair} onClose={close} title="Scan with Nexus on your iPhone">
        {pair && (
          <div className="flex flex-col items-center gap-4">
            <div className="w-64 rounded-xl bg-white p-3" aria-label="Pairing QR code" role="img" dangerouslySetInnerHTML={{ __html: pair.svg }} />
            <ol className="list-decimal self-stretch pl-5 text-[14px] text-ink-2">
              <li>Open Nexus on your iPhone and tap Pair with Mac.</li>
              <li>Point the camera at this code. On a simulator, copy the link and paste it there.</li>
            </ol>
            <p className="self-stretch text-[13px] text-ink-3">The code holds a secret key for this phone only. Don&apos;t share a photo of it, and only copy the link for a simulator on this Mac. Close this window when the phone says it&apos;s connected.</p>
            <div className="flex gap-2 self-stretch">
              <Button onClick={() => navigator.clipboard.writeText(pair.link).then(() => setMsg("Link copied. Paste it in the phone app."))}>
                <Copy size={14} aria-hidden /> Copy link (simulator)
              </Button>
              <Button variant="primary" className="ml-auto" onClick={close}>Done</Button>
            </div>
          </div>
        )}
      </Dialog>
    </div>
  );
}
