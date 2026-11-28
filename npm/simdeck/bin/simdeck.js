#!/usr/bin/env node
// Runs the universal macOS binary shipped beside this launcher.
const { spawnSync } = require("node:child_process")
const path = require("node:path")

const binary = path.join(__dirname, "simdeck-darwin")
const result = spawnSync(binary, process.argv.slice(2), { stdio: "inherit" })
if (result.error) {
  console.error(`simdeck: ${result.error.message}`)
  process.exit(1)
}
process.exit(result.status ?? 1)
