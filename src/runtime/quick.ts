import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { canLaunch, detectAll } from "./agents/registry";
import { backboardChat, backboardReady } from "./backboard";
import { localJson, localModels, pickLight } from "./intake";
import { run } from "./proc";

/**
 * One quick JSON answer from the fastest model the person already has, for small jobs such as
 * explaining a change. No local model is needed. In order:
 *   1. Backboard, when its key is set (the hackathon's free credits).
 *   2. Claude Code on its smallest model, with no tools, MCP servers, skills or saved session.
 *   3. Codex on its smallest model, read-only, with no saved session.
 *   4. Ollama, when it runs and has a model.
 * The prompt goes in on stdin, never on the command line.
 */

export type QuickEngine = "backboard" | "claude-code" | "codex" | "ollama";
export type QuickAnswer<T> = { value: T; engine: QuickEngine; label: string };

const ORDER: QuickEngine[] = ["backboard", "claude-code", "codex", "ollama"];

export function parseJson(text: string): unknown {
  const a = text.indexOf("{");
  const b = text.lastIndexOf("}");
  if (a < 0 || b <= a) throw new Error("The model's answer wasn't readable. Try again.");
  return JSON.parse(text.slice(a, b + 1));
}

async function viaClaude(system: string, prompt: string, schema: object, timeoutMs: number) {
  const r = await run(
    "claude",
    ["-p", "--model", "haiku", "--output-format", "json", "--tools", "", "--strict-mcp-config", "--disable-slash-commands", "--setting-sources", "", "--no-session-persistence", "--system-prompt", system, "--json-schema", JSON.stringify(schema)],
    { cwd: os.tmpdir(), timeoutMs, input: prompt },
  );
  if (r.timedOut) throw new Error("Claude Code took too long.");
  let j: { structured_output?: unknown; result?: string; is_error?: boolean };
  try {
    j = JSON.parse(r.stdout);
  } catch {
    throw new Error(r.stderr.trim().slice(0, 200) || `Claude Code exited with code ${r.code}.`);
  }
  if (j.is_error) throw new Error(String(j.result ?? "Claude Code returned an error.").slice(0, 200));
  return j.structured_output ?? parseJson(j.result ?? "");
}

async function viaCodex(system: string, prompt: string, schema: object, timeoutMs: number) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "nexus-quick-"));
  try {
    const schemaFile = path.join(dir, "schema.json");
    const out = path.join(dir, "out.json");
    // Codex's structured output wants every object closed.
    fs.writeFileSync(schemaFile, JSON.stringify(closeSchema(schema)));
    const r = await run(
      "codex",
      ["exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only", "-c", 'model_reasoning_effort="low"', "--output-schema", schemaFile, "-o", out, "-"],
      { cwd: dir, timeoutMs, input: `${system}\n\n${prompt}` },
    );
    if (r.timedOut) throw new Error("Codex took too long.");
    if (!fs.existsSync(out)) throw new Error(r.stderr.trim().split("\n").pop()?.slice(0, 200) || `Codex exited with code ${r.code}.`);
    return parseJson(fs.readFileSync(out, "utf8"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function closeSchema(s: unknown): unknown {
  if (Array.isArray(s)) return s.map(closeSchema);
  if (!s || typeof s !== "object") return s;
  const o = Object.fromEntries(Object.entries(s).map(([k, v]) => [k, closeSchema(v)])) as Record<string, unknown>;
  if (o.type === "object") {
    o.additionalProperties = false;
    if (o.properties) o.required = Object.keys(o.properties as object);
  }
  return o;
}

/** Which quick engines this computer has now, in the order they are tried. */
export async function quickEngines(): Promise<QuickEngine[]> {
  const agents = await detectAll();
  const ready = (id: string) => {
    const a = agents.find((x) => x.id === id);
    return !!a && canLaunch(a);
  };
  const out: QuickEngine[] = [];
  if (backboardReady()) out.push("backboard");
  if (ready("claude-code")) out.push("claude-code");
  if (ready("codex")) out.push("codex");
  if (ready("ollama")) out.push("ollama");
  return ORDER.filter((e) => out.includes(e));
}

const LABEL: Record<QuickEngine, string> = { backboard: "Backboard", "claude-code": "Claude Haiku through Claude Code", codex: "Codex", ollama: "Ollama on this computer" };

/**
 * Asks the first engine that works. `prefer` moves one engine to the front (for example the person
 * chose "on this computer only"). Errors from every engine are joined, so the person sees why.
 */
export async function quickJson<T>(system: string, prompt: string, schema: object, opts: { timeoutMs?: number; only?: QuickEngine[] } = {}): Promise<QuickAnswer<T>> {
  const timeoutMs = opts.timeoutMs ?? 90_000;
  let engines = await quickEngines();
  if (opts.only) engines = engines.filter((e) => opts.only!.includes(e));
  if (!engines.length) throw new Error("No model is ready. Sign in to Claude Code or Codex in Agents, add a Backboard key, or start Ollama.");
  const errors: string[] = [];
  for (const e of engines) {
    try {
      if (e === "backboard") {
        const r = await backboardChat(`${system}\nReply with one JSON object only.`, prompt);
        return { value: parseJson(r.text) as T, engine: e, label: `${r.model} through Backboard` };
      }
      if (e === "claude-code") return { value: (await viaClaude(system, prompt, schema, timeoutMs)) as T, engine: e, label: LABEL[e] };
      if (e === "codex") return { value: (await viaCodex(system, prompt, schema, timeoutMs)) as T, engine: e, label: LABEL[e] };
      const models = (await localModels())?.filter((m) => !/embed/i.test(m.name));
      const m = models?.length ? pickLight(models) : null;
      if (!m) throw new Error("Ollama has no model pulled.");
      return { value: await localJson<T>(m, system, prompt, schema, timeoutMs), engine: e, label: `${m} on this computer` };
    } catch (err) {
      errors.push(`${LABEL[e]}: ${(err as Error).message}`);
    }
  }
  throw new Error(`No model could answer. ${errors.join(" ")}`);
}
