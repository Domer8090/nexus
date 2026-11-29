import { connection } from "next/server";
import QRCode from "qrcode";
import { z } from "zod";
import { bad, body } from "@/lib/api";
import { ensureGateway, gatewayState, macAddresses, startPairing, tailscaleStatus, unpair } from "@/runtime/phone";
import { getSettings } from "@/runtime/settings";

/** Nexus for iPhone, from the Mac's side: paired phones, where they can reach this Mac, pairing. */
export async function GET(req: Request) {
  await connection();
  ensureGateway(Number(new URL(req.url).port) || undefined);
  const phones = (getSettings().phones ?? []).map((p) => ({ id: p.id, name: p.name, pairedAt: p.pairedAt, lastSeen: p.lastSeen }));
  return Response.json({ phones, addresses: await macAddresses(), tailscale: await tailscaleStatus(), gateway: gatewayState() });
}

const schema = z.discriminatedUnion("action", [z.object({ action: z.literal("pair"), name: z.string().trim().max(60).default("iPhone") }), z.object({ action: z.literal("unpair"), id: z.string().regex(/^phn_[a-z0-9]+$/i) })]);

export async function POST(req: Request) {
  const p = schema.safeParse(await body(req));
  if (!p.success) return bad("Bad request.");
  try {
    if (p.data.action === "unpair") {
      unpair(p.data.id);
      return Response.json({ ok: true });
    }
    ensureGateway(Number(new URL(req.url).port) || undefined);
    const r = await startPairing(p.data.name);
    // The QR code is drawn here, so the key never leaves this Mac except to the phone's camera.
    const svg = await QRCode.toString(r.link, { type: "svg", margin: 1, errorCorrectionLevel: "M" });
    return Response.json({ ...r, svg });
  } catch (e) {
    return bad((e as Error).message);
  }
}
