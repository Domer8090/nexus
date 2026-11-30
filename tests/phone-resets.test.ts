import { describe, expect, it } from "vitest";
import { open, phoneAllowed, relayTopic, seal, sign, signingText, verify } from "@/runtime/phone";
import { mqttPackets, readPackets } from "@/runtime/mqtt";
import { readScreen, screenText } from "@/runtime/agents/claude-resets";
import { parseJson } from "@/runtime/quick";

const key = "ab".repeat(32);
const phone = { id: "phn_1", name: "iPhone", tokenHash: "x", pairedAt: "2026-11-28T00:00:00Z", lastSeen: null, key };
const signed = (method: string, path: string, body: string, ts: number, k = key) => ({ id: "phn_1", ts: String(ts), sig: sign(k, signingText(method, path, String(ts), body)) });

describe("phone gateway", () => {
  it("accepts a correctly signed request once", () => {
    const now = 1_800_000_000_000;
    const h = signed("POST", "/api/talk", '{"text":"hi"}', now);
    expect("phone" in verify([phone], h, "POST", "/api/talk", Buffer.from('{"text":"hi"}'), now)).toBe(true);
    // The same request again is a replay.
    expect(verify([phone], h, "POST", "/api/talk", Buffer.from('{"text":"hi"}'), now)).toEqual({ error: "This request was already used." });
  });

  it("refuses a wrong key, a changed body, an old time and an unknown phone", () => {
    const now = 1_800_000_100_000;
    const body = Buffer.from("{}");
    expect("error" in verify([phone], signed("GET", "/api/workflows", "{}", now, "cd".repeat(32)), "GET", "/api/workflows", body, now)).toBe(true);
    expect("error" in verify([phone], signed("GET", "/api/workflows", "{}", now + 1), "GET", "/api/workflows", Buffer.from('{"x":1}'), now)).toBe(true);
    expect("error" in verify([phone], signed("GET", "/api/workflows", "{}", now - 300_000), "GET", "/api/workflows", body, now)).toBe(true);
    expect("error" in verify([], signed("GET", "/api/workflows", "{}", now + 2), "GET", "/api/workflows", body, now)).toBe(true);
  });

  it("passes on only the routes the phone needs", () => {
    expect(phoneAllowed("GET", "/api/workflows")).toBe(true);
    expect(phoneAllowed("POST", "/api/talk")).toBe(true);
    expect(phoneAllowed("POST", "/api/sessions/ses_abc123/action")).toBe(true);
    expect(phoneAllowed("PATCH", "/api/settings")).toBe(false);
    expect(phoneAllowed("POST", "/api/projects")).toBe(false);
    expect(phoneAllowed("POST", "/api/phone")).toBe(false);
    expect(phoneAllowed("GET", "/api/sessions/ses_abc/../../settings")).toBe(false);
  });
});

describe("phone encryption", () => {
  it("seals and opens a body, and refuses a tampered one", () => {
    const box = seal(key, Buffer.from("secret diff"));
    expect(box.includes(Buffer.from("secret"))).toBe(false);
    expect(open(key, box).toString()).toBe("secret diff");
    box[20] ^= 1;
    expect(() => open(key, box)).toThrow();
    expect(() => open("cd".repeat(32), seal(key, Buffer.from("x")))).toThrow();
  });
});

describe("relay", () => {
  it("gives each key its own unguessable topic", () => {
    expect(relayTopic(key)).toMatch(/^nexus\/[0-9a-f]{32}$/);
    expect(relayTopic(key)).toBe(relayTopic(key));
    expect(relayTopic("cd".repeat(32))).not.toBe(relayTopic(key));
    expect(relayTopic(key)).not.toContain(key.slice(0, 8));
  });

  it("frames and reads MQTT packets, split across chunks", () => {
    const big = new Uint8Array(300).fill(7);
    const p = mqttPackets.publish("nexus/t/up", big);
    expect(p[0]).toBe(0x30);
    const half = readPackets(p.slice(0, 100));
    expect(half.packets).toHaveLength(0);
    const whole = readPackets(p);
    expect(whole.packets).toHaveLength(1);
    expect(whole.packets[0].type).toBe(3);
    expect(whole.packets[0].body.length).toBe(2 + "nexus/t/up".length + 300);
    expect(readPackets(new Uint8Array([0x20, 2, 0, 0, 0xd0, 0])).packets.map((x) => x.type)).toEqual([2, 13]);
  });
});

describe("Claude reset screen", () => {
  it("reads Claude Code's screens", () => {
    expect(readScreen(screenText("\x1b[6B⏺\x1b[3GUnknown command:\x1b[20G/limit-reset")).state).toBe("none");
    expect(readScreen("Use a 5-hour reset? ❯ Yes, use my 5-hour reset No, keep it").state).toBe("offer");
    expect(readScreen("Your reset only works at a usage limit, and you're not at one now · nothing was used").state).toBe("none");
    expect(readScreen("Reset used · 2 resets left").state).toBe("done");
    expect(readScreen("Couldn't reset your limits · nothing was used").state).toBe("failed");
    expect(readScreen("❯ No, exit Yes, I trust this folder").state).toBe("trust");
    expect(readScreen("Claude Code v2.1 loading").state).toBe("wait");
  });
});

describe("quick model answers", () => {
  it("finds the JSON object in a reply", () => {
    expect(parseJson('Sure: {"a":1} done')).toEqual({ a: 1 });
    expect(() => parseJson("no json")).toThrow();
  });
});
