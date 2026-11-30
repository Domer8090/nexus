#!/usr/bin/env node
/* eslint-disable @typescript-eslint/no-unused-expressions -- key handlers use short comma expressions */
// Nexus in the terminal: every agent's live output side by side, the way each agent's own CLI shows it.
// No dependencies. Talks to the Nexus engine on this Mac (the Mac app, or `npm run dev`).
//
//   nexus                 live split view of the agents (up to four panes)
//   nexus ls              list runs and steps
//   nexus tail <step>     stream one step's output (pipe-friendly)
//   nexus say <step> ...  send a message to a step while it works
//   nexus stop <step>     stop a step
//
// <step> is a number from `nexus ls`, or a session id (ses_...).

import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const argv = process.argv.slice(2);
const cmd = argv[0] === "-h" || argv[0] === "--help" ? "help" : argv[0] && !argv[0].startsWith("-") ? argv[0] : "watch";
const C = process.stdout.isTTY && !process.env.NO_COLOR;
const esc = (code) => (s) => (C ? `\x1b[${code}m${s}\x1b[0m` : String(s));
const dim = esc("2"), bold = esc("1"), red = esc("31"), green = esc("32"), yellow = esc("33"), blue = esc("38;5;75"), grey = esc("38;5;245"), italic = esc("3");

const AGENT = { "claude-code": "Claude Code", codex: "Codex", ollama: "Ollama", gemini: "Gemini CLI", opencode: "OpenCode", aider: "Aider", jcode: "Jcode" };
const agentName = (id) => AGENT[id] ?? id;
const LIVE = new Set(["queued", "starting", "running"]);

// ---------- engine ----------

let BASE = "";
async function probe(url) {
  try {
    const r = await fetch(`${url}/api/settings`, { signal: AbortSignal.timeout(900) });
    return r.ok;
  } catch {
    return false;
  }
}
async function engine() {
  let app = "";
  try {
    // The Mac app writes the port it got here at every launch.
    const home = process.env.NEXUS_HOME?.trim() || join(homedir(), ".nexus");
    app = `http://127.0.0.1:${Number(JSON.parse(readFileSync(join(home, "engine.json"), "utf8")).port)}`;
  } catch {}
  const tries = process.env.NEXUS_URL ? [process.env.NEXUS_URL.replace(/\/$/, "")] : [...new Set([app, "http://127.0.0.1:43117", "http://127.0.0.1:3000"].filter(Boolean))];
  for (const u of tries) if (await probe(u)) return (BASE = u);
  die(`Nexus isn't running on this Mac. Open the Nexus app (or run \`npm run dev\` in the Nexus folder), then try again.${process.env.NEXUS_URL ? "" : "\nIf it runs on another port, set NEXUS_URL=http://127.0.0.1:<port>."}`);
}
async function get(path) {
  const r = await fetch(BASE + path);
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j?.error?.message ?? `HTTP ${r.status}`);
  return j;
}
async function post(path, body) {
  // The engine only takes changes from its own origin; this CLI runs on the same Mac.
  const r = await fetch(BASE + path, { method: "POST", headers: { "content-type": "application/json", origin: BASE }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j?.error?.message ?? `HTTP ${r.status}`);
  return j;
}
/** Server-sent events from the engine, one callback per event, reconnecting until stopped. */
function listen(path, on) {
  let stop = false;
  let ctl;
  (async () => {
    while (!stop) {
      try {
        ctl = new AbortController();
        const r = await fetch(BASE + path, { signal: ctl.signal });
        const dec = new TextDecoder();
        let buf = "";
        for await (const chunk of r.body) {
          buf += dec.decode(chunk, { stream: true });
          let i;
          while ((i = buf.indexOf("\n\n")) >= 0) {
            const block = buf.slice(0, i);
            buf = buf.slice(i + 2);
            let ev = "message", data = "";
            for (const l of block.split("\n")) {
              if (l.startsWith("event: ")) ev = l.slice(7);
              else if (l.startsWith("data: ")) data += l.slice(6);
            }
            try {
              on(ev, JSON.parse(data));
            } catch {}
          }
        }
      } catch {}
      if (!stop) await new Promise((r) => setTimeout(r, 1500));
    }
  })();
  return () => {
    stop = true;
    ctl?.abort();
  };
}

async function sessions() {
  const j = await get("/api/advanced");
  const all = j.sessions ?? [];
  // Working steps first, then newest.
  return all.sort((a, b) => Number(LIVE.has(b.status)) - Number(LIVE.has(a.status)) || String(b.createdAt).localeCompare(String(a.createdAt)));
}
async function resolve(ref) {
  if (!ref) die("Say which step: a number from `nexus ls`, or a session id.");
  const all = await sessions();
  const s = /^\d+$/.test(ref) ? all[Number(ref) - 1] : all.find((x) => x.id === ref || x.id.endsWith(ref));
  if (!s) die(`No step "${ref}". Run \`nexus ls\` to see them.`);
  return s;
}

// ---------- how each agent's own terminal shows things ----------

const strip = (s) => String(s ?? "").replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, "").replace(/[\x00-\x08\x0b-\x1f\x7f]/g, "");

/** One event as lines, in the style of the agent's own CLI. */
function rel(t, cwd) {
  t = t.replace(/(?:\/[^\s/()]+)*\/worktrees\/[^\s/()]+\//g, "");
  return cwd ? t.split(`${cwd}/`).join("") : t;
}

function styled(agentId, e, cwd) {
  // Paths inside the step's folder read better relative, as the agent's own CLI shows them.
  const t = rel(strip(e.text), cwd);
  const codex = agentId === "codex";
  const dot = codex ? "•" : agentId === "claude-code" ? "⏺" : "›";
  const sub = codex ? "└" : "⎿";
  switch (e.kind) {
    case "text":
      return [{ mark: dot, text: t, paint: (s) => s }];
    case "thinking":
      return [{ mark: "✻", text: t, paint: (s) => grey(italic(s)) }];
    case "tool": {
      // The full target (file, command) without the long folder path the step runs in.
      const target = typeof e.data?.target === "string" ? rel(strip(e.data.target), cwd) : "";
      if (target && !codex) return [{ mark: green(dot), text: `${e.data.tool}(${target})`, paint: bold }];
      return [{ mark: green(dot), text: codex ? t.replace(/^Shell: /, "Ran ") : t.replace(/^(\w+): /, "$1("), close: !codex && /^\w+: /.test(t), paint: bold }];
    }
    case "tool-result":
      return [{ mark: `  ${sub}`, text: t, paint: e.data?.error ? red : grey }];
    case "file":
      return [{ mark: `  ${sub}`, text: `Changed ${t}`, paint: yellow }];
    case "error":
      return [{ mark: red("✗"), text: t, paint: red }];
    case "stderr":
      return [{ mark: " ", text: t, paint: (s) => red(dim(s)) }];
    case "usage":
      return [{ mark: " ", text: t, paint: dim }];
    default:
      return [{ mark: dim("·"), text: t, paint: dim }];
  }
}

const width = (s) => [...strip(s)].length;
function wrap(text, w) {
  const out = [];
  for (const para of String(text).split("\n")) {
    let line = "";
    for (const word of para.split(" ")) {
      if (width(line) + width(word) + (line ? 1 : 0) > w) {
        if (line) out.push(line);
        line = word;
        while (width(line) > w) {
          out.push([...line].slice(0, w).join(""));
          line = [...line].slice(w).join("");
        }
      } else line = line ? `${line} ${word}` : word;
    }
    out.push(line);
  }
  return out;
}
/** Event lines for a pane of width w: marker column, wrapped text. */
function render(agentId, events, w, cwd) {
  const out = [];
  let para = null; // the text paragraph being streamed: { start, text, mark }
  for (const e of events) {
    for (const p of styled(agentId, e, cwd)) {
      if (e.kind === "text" && para) {
        // Agents stream text in pieces: join them and lay the paragraph out again.
        para.text += p.text;
        out.length = para.start;
      } else {
        if (out.length && (e.kind === "text" || e.kind === "tool")) out.push("");
        para = e.kind === "text" ? { start: out.length, text: p.text } : null;
      }
      const body = para ? para.text.replace(/\s+$/, "") : p.close ? `${p.text})` : p.text;
      const pad = " ".repeat(width(p.mark));
      wrap(body, w - width(p.mark) - 1).forEach((l, i) => out.push(`${i === 0 ? p.mark : pad} ${p.paint(l)}`));
    }
  }
  return out;
}

// ---------- commands ----------

const STATUS = { running: blue("● working"), starting: blue("● starting"), queued: yellow("◌ waiting"), completed: green("✓ done"), applied: green("✓ applied"), failed: red("✗ failed"), cancelled: yellow("■ stopped"), discarded: dim("discarded") };

async function ls() {
  await engine();
  const all = await sessions();
  if (argv.includes("--json")) return console.log(JSON.stringify(all, null, 2));
  if (!all.length) return console.log("No runs yet. Start one in Nexus.");
  all.slice(0, 30).forEach((s, i) => {
    console.log(`${String(i + 1).padStart(3)}  ${(STATUS[s.status] ?? s.status).padEnd(C ? 22 : 11)} ${agentName(s.agentId).padEnd(12)} ${s.title}  ${dim(s.id)}`);
  });
}

async function tail() {
  await engine();
  const s = await resolve(argv[1]);
  const raw = argv.includes("--raw");
  const w = Math.max(40, (process.stdout.columns ?? 100) - 1);
  console.log(`${bold(agentName(s.agentId))} · ${STATUS[s.status] ?? s.status} · ${s.title}\n`);
  const back = await get(`/api/advanced/log?id=${s.id}`);
  let lastId = 0, lastRaw = 0;
  let inText = false;
  const print = (e) => {
    if (e.id <= lastId) return;
    lastId = e.id;
    if (e.kind === "text") {
      // Streamed text arrives in pieces: write them as they come, like the agent's own CLI.
      const t = strip(e.text);
      process.stdout.write(inText ? t : `\n${styled(s.agentId, e, s.cwd)[0].mark} ${t.replace(/^\s+/, "")}`);
      inText = true;
      return;
    }
    if (inText) process.stdout.write("\n");
    inText = false;
    for (const l of render(s.agentId, [e], w, s.cwd)) console.log(l);
  };
  if (raw) for (const r of back.raw) (lastRaw = r.n), console.log(r.stream === "err" ? red(r.line) : r.line);
  else back.events.forEach(print);
  if (!LIVE.has(back.session.status)) return;
  const stop = listen("/api/advanced/stream", (ev, d) => {
    if (ev === "agent" && d.sessionId === s.id && !raw) print(d);
    if (ev === "raw" && d.sessionId === s.id && raw && d.n > lastRaw) (lastRaw = d.n), console.log(d.stream === "err" ? red(d.line) : d.line);
    if (ev === "session" && d.id === s.id && !LIVE.has(d.status)) {
      console.log(`\n${STATUS[d.status] ?? d.status}`);
      stop();
      process.exit(0);
    }
  });
}

async function say() {
  await engine();
  const s = await resolve(argv[1]);
  const text = argv.slice(2).join(" ").trim();
  if (!text) die("Write the message after the step, e.g. nexus say 1 use the blue button instead");
  await post("/api/talk", { session: s.id, text });
  console.log(LIVE.has(s.status) ? `Sent to ${agentName(s.agentId)}. It reads it at its next step.` : `Sent. ${agentName(s.agentId)} picks the step up again with your message.`);
}

async function stopCmd() {
  await engine();
  const s = await resolve(argv[1]);
  if (!LIVE.has(s.status)) return console.log("That step isn't running.");
  await post(`/api/sessions/${s.id}/action`, { action: "cancel" });
  console.log(`Stopped ${agentName(s.agentId)}: ${s.title}`);
}

// ---------- live split view ----------

async function watch() {
  if (!process.stdout.isTTY || !process.stdin.isTTY) die("The split view needs a terminal. Use `nexus tail <step>` to pipe output.");
  await engine();
  const st = { all: [], logs: new Map(), focus: 0, page: 0, raw: false, input: null, confirm: null, flash: "", flashAt: 0, scroll: new Map() };
  const out = process.stdout;
  out.write("\x1b[?1049h\x1b[?25l");
  const quit = (code = 0) => {
    out.write("\x1b[?25h\x1b[?1049l");
    process.exit(code);
  };
  process.on("SIGINT", () => quit());

  const log = (id) => {
    let l = st.logs.get(id);
    if (!l) {
      l = { events: [], raw: [], lastId: 0, lastRaw: 0, loaded: false };
      st.logs.set(id, l);
      get(`/api/advanced/log?id=${id}`)
        .then((d) => {
          const seen = new Set(l.events.map((e) => e.id));
          l.events = [...d.events.filter((e) => !seen.has(e.id)), ...l.events].sort((a, b) => a.id - b.id);
          const rs = new Set(l.raw.map((r) => r.n));
          l.raw = [...d.raw.filter((r) => !rs.has(r.n)), ...l.raw].sort((a, b) => a.n - b.n);
          l.loaded = true;
          draw();
        })
        .catch(() => {});
    }
    return l;
  };
  const shown = () => {
    const n = Math.min(4, st.all.length);
    return st.all.slice(st.page * 4, st.page * 4 + n);
  };
  const refresh = async () => {
    try {
      st.all = await sessions();
      if (st.page * 4 >= st.all.length) st.page = 0;
      draw();
    } catch {}
  };
  const flash = (m) => {
    st.flash = m;
    st.flashAt = Date.now();
    draw();
  };

  listen("/api/advanced/stream", (ev, d) => {
    if (ev === "agent") {
      const l = st.logs.get(d.sessionId);
      if (l && !l.events.some((e) => e.id === d.id)) l.events.push(d), l.events.length > 3000 && l.events.splice(0, 1000);
    } else if (ev === "raw") {
      const l = st.logs.get(d.sessionId);
      if (l) l.raw.push(d), l.raw.length > 3000 && l.raw.splice(0, 1000);
    } else if (ev === "session") {
      const i = st.all.findIndex((s) => s.id === d.id);
      if (i >= 0) st.all[i] = { ...st.all[i], ...d };
      else refresh();
    } else return;
    schedule();
  });

  let pending = false;
  const schedule = () => {
    if (pending) return;
    pending = true;
    setTimeout(() => ((pending = false), draw()), 60);
  };

  function draw() {
    const W = out.columns ?? 100, H = out.rows ?? 30;
    const panes = shown();
    const lines = [];
    const working = st.all.filter((s) => s.status === "running" || s.status === "starting").length;
    const waiting = st.all.filter((s) => s.status === "queued").length;
    const top = ` ${bold("NEXUS")}  ${blue(`● ${working} working`)}  ${yellow(`◌ ${waiting} waiting`)}  ${dim(`${st.all.length} steps · ${st.raw ? "raw output" : "agent view"} · ${BASE.replace("http://", "")}`)}`;
    lines.push(top);
    const bodyH = H - 3;
    if (!panes.length) {
      for (let i = 0; i < bodyH; i++) lines.push(i === Math.floor(bodyH / 2) ? center("No runs yet. Start a task in Nexus and it shows up here.", W) : "");
    } else {
      const cols = panes.length === 1 ? 1 : 2;
      const rows = panes.length <= 2 ? 1 : 2;
      const pw = Math.floor(W / cols), ph = Math.floor(bodyH / rows);
      const grid = Array.from({ length: bodyH }, () => "");
      panes.forEach((s, i) => {
        const c = i % cols, r = Math.floor(i / cols);
        const w = c === cols - 1 ? W - pw * (cols - 1) : pw;
        const h = r === rows - 1 ? bodyH - ph * (rows - 1) : ph;
        const box = pane(s, i, w, h, i === st.focus);
        box.forEach((l, k) => (grid[r * ph + k] += l));
      });
      lines.push(...grid);
    }
    lines.push(footer(W));
    lines.push("");
    out.write("\x1b[H" + lines.slice(0, H).map((l) => l + "\x1b[K").join("\n"));
  }

  function center(s, W) {
    return " ".repeat(Math.max(0, Math.floor((W - width(s)) / 2))) + dim(s);
  }

  function pane(s, i, w, h, focused) {
    const edge = focused ? blue : (x) => grey(x);
    const inner = w - 4;
    const l = log(s.id);
    const title = ` ${i + 1 + st.page * 4} ${agentName(s.agentId)} ${STATUS[s.status] ?? s.status} ${dim(s.title)}`;
    const head = [...strip(title)].length > w - 4 ? cut(title, w - 4) : title;
    const lines = [edge("╭─") + head + edge("─".repeat(Math.max(0, w - 3 - width(head))) + "╮")];
    let body;
    if (st.raw) body = l.raw.map((r) => (r.stream === "err" ? red : dim)(cut(strip(r.line), inner)));
    else body = render(s.agentId, l.events.filter((e) => e.kind !== "usage"), inner, s.cwd);
    if (!body.length) body = [dim(l.loaded ? (st.raw ? "No raw output in memory." : LIVE.has(s.status) ? "Starting…" : "No output.") : "Loading…")];
    const room = h - 2;
    const back = st.scroll.get(s.id) ?? 0;
    const end = Math.max(0, body.length - back);
    const view = body.slice(Math.max(0, end - room), end);
    while (view.length < room) view.push("");
    for (const v of view) lines.push(edge("│ ") + v + " ".repeat(Math.max(0, inner - width(v))) + edge(" │"));
    const more = back ? ` ↑${back} ` : "";
    lines.push(edge("╰" + "─".repeat(Math.max(0, w - 2 - more.length)) + more + "╯"));
    return lines;
  }

  function cut(s, n) {
    const plain = [...strip(s)];
    return plain.length > n ? plain.slice(0, Math.max(0, n - 1)).join("") + "…" : s;
  }

  function footer(W) {
    const s = shown()[st.focus];
    if (st.input !== null) return ` ${blue("›")} ${dim(`to ${s ? agentName(s.agentId) : "?"}:`)} ${st.input}${blue("▏")}`;
    if (st.confirm) return ` ${yellow(st.confirm.text)} ${dim("y / n")}`;
    if (st.flash && Date.now() - st.flashAt < 4000) return ` ${st.flash}`;
    const keys = "tab focus · enter message · x stop · r raw · ↑↓ scroll · [ ] more · o open app · q quit";
    return " " + dim(cut(keys, W - 2));
  }

  process.stdin.setRawMode(true);
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", async (k) => {
    const s = shown()[st.focus];
    if (st.input !== null) {
      if (k === "\r") {
        const text = st.input.trim();
        st.input = null;
        if (text && s) {
          try {
            await post("/api/talk", { session: s.id, text });
            flash(green(`Sent to ${agentName(s.agentId)}.`));
          } catch (e) {
            flash(red(e.message));
          }
        } else draw();
      } else if (k === "\x1b") (st.input = null), draw();
      else if (k === "\x7f") (st.input = st.input.slice(0, -1)), draw();
      else if (k === "\x03") quit();
      else if (!k.startsWith("\x1b")) (st.input += k.replace(/[\r\n]/g, " ")), draw();
      return;
    }
    if (st.confirm) {
      const c = st.confirm;
      st.confirm = null;
      if (k === "y" || k === "Y") await c.run();
      else draw();
      return;
    }
    if (k === "q" || k === "\x03") quit();
    else if (k === "\t") (st.focus = (st.focus + 1) % Math.max(1, shown().length)), draw();
    else if (k === "\x1b[Z") (st.focus = (st.focus - 1 + shown().length) % Math.max(1, shown().length)), draw();
    else if (/^[1-4]$/.test(k) && Number(k) <= shown().length) (st.focus = Number(k) - 1), draw();
    else if (k === "r") (st.raw = !st.raw), draw();
    else if (k === "]" && (st.page + 1) * 4 < st.all.length) st.page++, (st.focus = 0), draw();
    else if (k === "[" && st.page > 0) st.page--, (st.focus = 0), draw();
    else if (k === "\x1b[A" && s) st.scroll.set(s.id, (st.scroll.get(s.id) ?? 0) + 3), draw();
    else if (k === "\x1b[B" && s) st.scroll.set(s.id, Math.max(0, (st.scroll.get(s.id) ?? 0) - 3)), draw();
    else if ((k === "\r" || k === "i") && s) (st.input = ""), draw();
    else if (k === "x" && s) {
      if (!LIVE.has(s.status)) return flash(dim("That step isn't running."));
      st.confirm = {
        text: `Stop ${agentName(s.agentId)} on "${cut(s.title, 40)}"?`,
        run: async () => {
          try {
            await post(`/api/sessions/${s.id}/action`, { action: "cancel" });
            flash(yellow("Stopped."));
          } catch (e) {
            flash(red(e.message));
          }
        },
      };
      draw();
    } else if (k === "o") {
      spawn("open", [`${BASE}/advanced`], { stdio: "ignore", detached: true }).unref();
      flash(dim("Opened Nexus."));
    }
  });
  out.on("resize", draw);
  await refresh();
  setInterval(refresh, 4000);
}

function help() {
  console.log(`${bold("nexus")} — every coding agent on this Mac, in your terminal

  nexus                 live split view: each agent as its own CLI shows it
  nexus ls [--json]     list steps, working ones first
  nexus tail <step>     stream one step (add --raw for the process output)
  nexus say <step> ...  send a message to a step while it works
  nexus stop <step>     stop a step

<step> is a number from \`nexus ls\` or a session id.
Needs the Nexus app open (or \`npm run dev\`). Set NEXUS_URL for another port.`);
}

function die(m) {
  console.error(m);
  process.exit(1);
}

const run = { watch, ls, tail, say, stop: stopCmd, help, "-h": help, "--help": help }[cmd];
if (!run) {
  console.error(`Unknown command "${cmd}".\n`);
  help();
  process.exit(1);
}
Promise.resolve(run()).catch((e) => die(e.message));
