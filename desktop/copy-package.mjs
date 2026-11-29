// Copies an installed package and everything it depends on, keeping their places in node_modules.
import fs from "node:fs";
import path from "node:path";

const [name, out] = process.argv.slice(2);
const root = process.cwd();
const seen = new Set();

function find(dep, from) {
  for (let d = from; d.startsWith(root); d = path.dirname(d)) {
    const p = path.join(d, "node_modules", dep);
    if (fs.existsSync(path.join(p, "package.json"))) return fs.realpathSync(p);
  }
  return null;
}

function copy(dep, from, optional) {
  const dir = find(dep, from);
  if (!dir) {
    if (optional) return;
    throw new Error(`${dep} is not installed`);
  }
  if (seen.has(dir)) return;
  seen.add(dir);
  fs.cpSync(dir, path.join(out, path.relative(root, dir)), { recursive: true, dereference: true, filter: (s) => !s.slice(dir.length).includes("/node_modules") });
  const pkg = JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8"));
  for (const d of Object.keys(pkg.dependencies ?? {})) copy(d, dir, false);
  for (const d of Object.keys(pkg.optionalDependencies ?? {})) copy(d, dir, true);
}

copy(name, root, false);
console.log(`Copied ${name} and ${seen.size - 1} dependencies.`);
