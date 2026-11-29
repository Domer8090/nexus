import { z } from "zod";
import type { HelpReply, HelpState, Explanation, Proof } from "@/lib/proof-types";
import { kvGet, kvSet } from "./db";
import { newId } from "./ids";

/**
 * Ask a friend: one HTML file a person can send to anyone. The friend opens it in a browser (no
 * account, no install, works offline), reads the change, leaves notes and sends back a reply.
 * Nothing is uploaded: the file travels however the two people already talk.
 */

const key = (sid: string) => `help:${sid}`;
export const getHelp = (sid: string) => kvGet<HelpState>(key(sid));

export function saveHelp(sid: string, patch: Partial<HelpState>): HelpState {
  const cur = getHelp(sid) ?? { id: newId("help"), ask: "", at: new Date().toISOString(), replies: [], explanation: null };
  const next = { ...cur, ...patch };
  kvSet(key(sid), next);
  return next;
}

const replySchema = z.object({
  format: z.literal("nexus-reply/v1"),
  id: z.string().max(80),
  from: z.string().trim().min(1).max(40),
  verdict: z.enum(["good", "changes", "question"]),
  overall: z.string().trim().max(2000),
  notes: z.array(z.object({ file: z.string().max(400), text: z.string().trim().min(1).max(1000) })).max(60),
});

export function parseReply(text: string, id: string): Omit<HelpReply, "at"> {
  let j: unknown;
  try {
    j = JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1));
  } catch {
    throw new Error("That isn't a Nexus reply. Paste everything your friend copied.");
  }
  const p = replySchema.safeParse(j);
  if (!p.success) throw new Error("That reply is incomplete. Ask your friend to copy it again.");
  if (p.data.id !== id) throw new Error("That reply belongs to a different change.");
  const { from, verdict, overall, notes } = p.data;
  return { from, verdict, overall, notes };
}

export function addReply(sid: string, text: string): HelpState {
  const h = getHelp(sid);
  if (!h) throw new Error("Make a help file for this change first.");
  const r = parseReply(text, h.id);
  const same = (x: HelpReply) => JSON.stringify([x.from, x.verdict, x.overall, x.notes]) === JSON.stringify([r.from, r.verdict, r.overall, r.notes]);
  if (h.replies.some(same)) throw new Error("You already added this reply.");
  return saveHelp(sid, { replies: [...h.replies, { ...r, at: new Date().toISOString() }].slice(-20) });
}

export type PacketData = { id: string; project: string; task: string; ask: string; explanation: Explanation | null; proof: Pick<Proof, "items">; files: { path: string; status: string; additions: number; deletions: number; patch: string }[] };

/** JSON that is safe inside a <script> tag. */
export const scriptJson = (v: unknown) => JSON.stringify(v).replace(/[<>&\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);

/** Everything is static, escaped HTML, so the page reads fine where scripts are blocked (phone previews, mail). The script only builds the reply. Its CSP allows no network at all. */
export function buildPacket(d: PacketData): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Can you look at this? A Nexus help request</title><style>
:root{color-scheme:light dark;--bg:#fff;--ink:#111;--dim:#5c5c5c;--line:#d8d8d8;--soft:#f5f5f5;--add:#0a6b2d;--del:#a3241b}
@media(prefers-color-scheme:dark){:root{--bg:#0a0a0a;--ink:#f3f3f3;--dim:#a8a8a8;--line:#333;--soft:#161616;--add:#7ad39a;--del:#f3938b}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.55 system-ui,sans-serif}main{max-width:780px;margin:auto;padding:32px 18px 80px}
h1{font-size:28px;line-height:1.2;margin:0 0 8px}h2{font-size:19px;margin:34px 0 8px}p{margin:6px 0}.dim{color:var(--dim);font-size:14px}.ask{border-left:3px solid var(--ink);padding:4px 14px;font-size:18px;margin:18px 0;white-space:pre-wrap}
details{border:1px solid var(--line);margin:8px 0}summary{padding:12px;cursor:pointer;min-height:44px;overflow-wrap:anywhere}.in{padding:0 12px 12px}
pre{overflow:auto;max-height:420px;background:var(--soft);padding:10px;font:12.5px/1.5 ui-monospace,monospace;margin:0 0 10px}.a{color:var(--add)}.d{color:var(--del)}
label{display:block;font-weight:600;margin-top:12px}input,textarea,select,button{font:inherit;color:inherit;background:var(--bg);border:1px solid var(--dim);padding:10px;width:100%;min-height:44px;border-radius:3px}textarea{min-height:84px;resize:vertical}
button{width:auto;background:var(--ink);color:var(--bg);border-color:var(--ink);padding:10px 18px;cursor:pointer;margin:14px 8px 0 0}button.two{background:none;color:var(--ink)}:focus-visible{outline:2px solid var(--ink);outline-offset:2px}
</style></head><body><main id="m">
<h1>Can you look at this change?</h1>
<p class="dim">Someone made this change in ${esc(d.project)} with a coding agent and would like a person's opinion. You don't need an account, an app or the code. Nothing you type leaves this page until you send it yourself.</p>
<p class="ask">${esc(d.ask)}</p>
<h2>What changed</h2>
${explained(d)}
${d.proof.items.length ? `<h2>Nexus noticed</h2><ul>${d.proof.items.slice(0, 12).map((x) => `<li>${esc(x.text + (x.file ? ` (${x.file}${x.line ? `, line ${x.line}` : ""})` : ""))}</li>`).join("")}</ul>` : ""}
<h2>${d.files.length} ${d.files.length === 1 ? "file" : "files"} to look at</h2>
${d.files.map((f, n) => `<details${n === 0 ? " open" : ""} data-path="${esc(f.path)}"><summary>${esc(`${f.path}  (+${f.additions} -${f.deletions})`)}</summary><div class="in"><pre tabindex="0">${patchHtml(f.patch)}</pre><label for="n${n}">Your note on this file (optional)</label><textarea id="n${n}" maxlength="1000"></textarea></div></details>`).join("\n")}
<h2>Your reply</h2>
<noscript><p class="ask">This preview can't send a reply. To reply, open this file in Safari or Chrome (on a phone: Share, then Open in Safari or Chrome).</p></noscript>
<label for="from">First name or nickname</label><input id="from" maxlength="40" autocomplete="off">
<label for="v">What do you think?</label><select id="v"><option value="good">Looks good to me</option><option value="changes">I'd change something</option><option value="question">I have a question</option></select>
<label for="o">Anything else, including what they did well</label><textarea id="o" maxlength="2000"></textarea>
<div id="act"></div>
</main><script>
"use strict";const D=${scriptJson({ id: d.id })};
const $=i=>document.getElementById(i);const act=$("act");
const el=(t,o,p)=>{const e=document.createElement(t);Object.assign(e,o||{});(p||act).append(e);return e};
const from=$("from"),v=$("v"),o=$("o");const notes=[...document.querySelectorAll("details[data-path]")].map(d=>[d.dataset.path,d.querySelector("textarea")]);
const out=()=>{if(!from.value.trim()){say("Add a name first, so they know who helped.");from.focus();return null}return JSON.stringify({format:"nexus-reply/v1",id:D.id,from:from.value.trim(),verdict:v.value,overall:o.value.trim(),notes:notes.filter(n=>n[1].value.trim()).map(n=>({file:n[0],text:n[1].value.trim()}))},null,1)};
const copy=el("button",{textContent:"Copy reply"}),dl=el("button",{className:"two",textContent:"Save reply as a file"});const st=el("p",{className:"dim"});st.setAttribute("role","status");const say=t=>{st.textContent=t};
const box=el("textarea",{hidden:true,readOnly:true});box.setAttribute("aria-label","Your reply to copy");
copy.onclick=async()=>{const t=out();if(!t)return;try{await navigator.clipboard.writeText(t);say("Copied. Paste it into a message to them.")}catch{box.hidden=false;box.value=t;box.select();say("Copy the text in the box and send it to them.")}};
dl.onclick=()=>{const t=out();if(!t)return;const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([t],{type:"application/json"}));a.download="nexus-reply.json";a.click();setTimeout(()=>URL.revokeObjectURL(a.href),1000);say("Saved. Send nexus-reply.json to them.")};
</script></body></html>`;
}

/** HTML-escapes text for the static page. */
export const esc = (t: string) => t.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

function explained(d: PacketData) {
  const x = d.explanation;
  if (!x) return `<p>The request was: ${esc(d.task)}</p>`;
  return [
    `<p>${esc(x.summary)}</p>`,
    x.how.length ? `<ol>${x.how.map((h) => `<li>${esc(h)}</li>`).join("")}</ol>` : "",
    x.terms.length ? `<details><summary>Words that may be new</summary><div class="in">${x.terms.map((t) => `<p><strong>${esc(t.term)}: </strong>${esc(t.meaning)}</p>`).join("")}</div></details>` : "",
    `<p class="dim">Explained by ${esc(x.engine)}. It can be wrong; the changes below are the source.</p>`,
  ].join("\n");
}

/** The diff without git's header lines, added lines green and removed lines red. */
function patchHtml(patch: string) {
  let go = false;
  const out: string[] = [];
  for (const l of patch.split("\n")) {
    if (l.startsWith("@@")) go = true;
    if (!go && /^(diff|index|---|\+\+\+|new file|deleted file)/.test(l)) continue;
    const cls = l[0] === "+" ? "a" : l[0] === "-" ? "d" : "";
    out.push(cls ? `<span class="${cls}">${esc(l)}</span>` : esc(l));
  }
  return out.join("\n");
}
