/**
 * A short, readable name from a prompt: its first sentence, cut at a word boundary.
 * "The usage-limit warning fires when an agent has used 80% of a window. Change that to 85%."
 * becomes "The usage-limit warning fires when an agent has used 80% of a window".
 */
export function shortTitle(text: string, max = 60): string {
  const line = text.trim().split("\n").find((l) => l.trim()) ?? "";
  const first = line.trim().split(/(?<=[.!?])\s+/)[0].replace(/[.!?:;,]+$/, "");
  if (first.length <= max) return first;
  const cut = first.slice(0, max + 1);
  const space = cut.lastIndexOf(" ");
  return `${(space > max * 0.5 ? cut.slice(0, space) : first.slice(0, max)).replace(/[\s,;:–-]+$/, "")}…`;
}
