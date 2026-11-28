// Assembles the npm package of a release: node npm/build.mjs <version> <simdeck binary>
// writes npm/dist/simdeck — the launcher and the Apple silicon binary beside it.
import { chmodSync, copyFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import * as path from "node:path"

const [version, binary] = process.argv.slice(2)
if (version === undefined || binary === undefined) {
  console.error("usage: node npm/build.mjs <version> <simdeck binary>")
  process.exit(1)
}
const here = import.meta.dirname
const out = path.join(here, "dist", "simdeck")
rmSync(path.join(here, "dist"), { recursive: true, force: true })
mkdirSync(path.join(out, "bin"), { recursive: true })
const manifest = JSON.parse(readFileSync(path.join(here, "simdeck", "package.json"), "utf8"))
delete manifest.private
manifest.version = version
writeFileSync(path.join(out, "package.json"), `${JSON.stringify(manifest, null, 2)}\n`)
copyFileSync(path.join(here, "simdeck", "bin", "simdeck.js"), path.join(out, "bin", "simdeck.js"))
copyFileSync(binary, path.join(out, "bin", "simdeck-darwin"))
chmodSync(path.join(out, "bin", "simdeck-darwin"), 0o755)
copyFileSync(path.join(here, "..", "license"), path.join(out, "license"))
copyFileSync(path.join(here, "..", "readme.md"), path.join(out, "readme.md"))
console.log(out)
