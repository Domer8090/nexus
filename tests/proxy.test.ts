import { afterEach, describe, expect, it } from "vitest";
import { NextRequest } from "next/server";
import { proxy } from "@/proxy";

const TOKEN = "a".repeat(64);
const post = (headers: Record<string, string>) => proxy(new NextRequest("http://127.0.0.1:43117/api/talk", { method: "POST", headers: { host: "127.0.0.1:43117", ...headers } }));

describe("local-only guard", () => {
  afterEach(() => {
    delete process.env.NEXUS_NATIVE_TOKEN;
  });
  it("lets the native app in with this launch's secret", () => {
    process.env.NEXUS_NATIVE_TOKEN = TOKEN;
    expect(post({ "x-nexus-native": TOKEN }).status).toBe(200);
  });
  it("blocks a wrong or missing secret", () => {
    process.env.NEXUS_NATIVE_TOKEN = TOKEN;
    expect(post({ "x-nexus-native": "b".repeat(64) }).status).toBe(403);
    expect(post({}).status).toBe(403);
  });
  it("never trusts the header when the engine has no secret", () => {
    expect(post({ "x-nexus-native": "" }).status).toBe(403);
  });
  it("rejects Origin: null instead of crashing", () => {
    expect(post({ origin: "null" }).status).toBe(403);
  });
  it("accepts the page itself", () => {
    expect(post({ origin: "http://127.0.0.1:43117" }).status).toBe(200);
  });
});
