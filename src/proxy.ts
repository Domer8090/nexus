import { NextResponse, type NextRequest } from "next/server";

/**
 * Local-only guard. Nexus controls processes on this machine, so:
 * - only loopback Host headers are accepted (blocks DNS-rebinding),
 * - state-changing requests must come from the Nexus page itself (blocks cross-site requests).
 * The server also binds to 127.0.0.1 (see package.json scripts).
 */
const LOOPBACK = /^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/;

/** The Mac app's own window: it sends the per-launch secret that only it received from boot.cjs. */
function nativeApp(req: NextRequest) {
  const want = process.env.NEXUS_NATIVE_TOKEN ?? "";
  const got = req.headers.get("x-nexus-native") ?? "";
  if (want.length < 32 || got.length !== want.length) return false;
  let diff = 0;
  for (let i = 0; i < want.length; i++) diff |= want.charCodeAt(i) ^ got.charCodeAt(i);
  return diff === 0;
}

export function proxy(req: NextRequest) {
  const host = req.headers.get("host") ?? "";
  if (!LOOPBACK.test(host)) return new NextResponse("Nexus only accepts local requests.", { status: 403 });
  if (nativeApp(req)) return NextResponse.next();
  if (req.method !== "GET" && req.method !== "HEAD") {
    const origin = req.headers.get("origin");
    const site = req.headers.get("sec-fetch-site");
    let originHost = "";
    try {
      originHost = origin ? new URL(origin).host : "";
    } catch {}
    // "Origin: null" (file:// pages, sandboxed frames) never counts as Nexus itself.
    const sameOrigin = origin ? originHost === host : site === "same-origin";
    if (!sameOrigin) return NextResponse.json({ error: { code: "cross_origin", message: "Request blocked: it did not come from the Nexus page." } }, { status: 403 });
  }
  return NextResponse.next();
}

export const config = {
  matcher: ["/((?!_next/static|_next/image|favicon.ico).*)"],
};
