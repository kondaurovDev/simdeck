import { execFile } from "node:child_process"
import { existsSync } from "node:fs"
import * as path from "node:path"
import { promisify } from "node:util"

const run = promisify(execFile)

/** A command simdeck refused or that gave no answer: `message` is simdeck's own reason. */
export class SimdeckError extends Error {
  override name = "SimdeckError"
}

// The binary shipped beside this file; a checkout has none there and names its build
// (SIMDECK_BIN=.build/debug/simdeck), else the one on PATH.
const shipped = path.join(import.meta.dirname, "..", "bin", "simdeck-darwin")
export const binary = (): string =>
  process.env["SIMDECK_BIN"] ?? (existsSync(shipped) ? shipped : "simdeck")

const read = (error: unknown, field: string): unknown =>
  typeof error === "object" && error !== null && field in error
    ? (error as Record<string, unknown>)[field]
    : undefined

/** One simdeck command, as on the command line; its output without the last newline. */
export async function simdeck(args: ReadonlyArray<string>, timeoutMs = 180_000): Promise<string> {
  try {
    const { stdout } = await run(binary(), [...args], { timeout: timeoutMs, maxBuffer: 64 << 20 })
    return stdout.trimEnd()
  } catch (error) {
    if (read(error, "code") === "ENOENT") throw new SimdeckError(`no simdeck binary at ${binary()}`)
    if (read(error, "killed") === true) {
      const verb = args.find((word) => !word.startsWith("--")) ?? ""
      throw new SimdeckError(`simdeck ${verb} gave no answer in ${timeoutMs / 1000} s`)
    }
    const stderr = read(error, "stderr")
    const said = typeof stderr === "string" ? stderr.trim().replace(/^simdeck: /, "") : ""
    throw new SimdeckError(said || (error instanceof Error ? error.message : String(error)))
  }
}
