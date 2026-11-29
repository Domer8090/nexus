/** Which sessions the Advanced panes show. The grid is as big as what is open: 1, 2, 3 or 4. */
export type Panes = { ids: string[]; focus: number };

/** A clicked session joins beside the open one. Past the limit it takes the focused pane. */
export function openPane(p: Panes, id: string, max: number): Panes {
  const at = p.ids.indexOf(id);
  if (at >= 0) return { ...p, focus: at };
  if (p.ids.length < Math.max(2, max)) return { ids: [...p.ids, id], focus: p.ids.length };
  return { ids: p.ids.map((x, i) => (i === p.focus ? id : x)), focus: p.focus };
}

export function closePane(p: Panes, i: number): Panes {
  const ids = p.ids.filter((_, k) => k !== i);
  const focus = i < p.focus ? p.focus - 1 : p.focus;
  return { ids, focus: Math.max(0, Math.min(focus, ids.length - 1)) };
}

/** Another session in one pane, unless it is already open elsewhere. */
export function replacePane(p: Panes, i: number, id: string): Panes {
  const at = p.ids.indexOf(id);
  return at >= 0 ? { ...p, focus: at } : { ids: p.ids.map((x, k) => (k === i ? id : x)), focus: i };
}

/** A layout button: fewer keeps the focused pane first, more fills from the list. */
export function resizePanes(p: Panes, n: number, order: string[]): Panes {
  if (p.ids.length >= n) {
    const start = Math.max(0, Math.min(p.focus, p.ids.length - n));
    return { ids: p.ids.slice(start, start + n), focus: p.focus - start };
  }
  return { ids: [...p.ids, ...order.filter((x) => !p.ids.includes(x))].slice(0, n), focus: p.focus };
}
