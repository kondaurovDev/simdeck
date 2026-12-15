import { simdeck } from "./run.mts"

type Value = string | number | boolean | undefined

/**
 * One command's words and options as simdeck reads them: `{ nth: 2, double: true }` is
 * `--nth 2 --double`, an option left out or false is not sent. The words come after `--`,
 * so a text that begins with dashes is a text.
 */
export const commandLine = (
  command: ReadonlyArray<string>,
  words: ReadonlyArray<string | number>,
  options: Record<string, Value>,
): string[] => [
  ...command,
  ...Object.entries(options).flatMap(([name, value]) => {
    if (value === undefined || value === false) return []
    const flag = `--${name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`)}`
    return value === true ? [flag] : [flag, String(value)]
  }),
  "--",
  ...words.map(String),
]

/** A command on one target (a device, a session), as text and as its `--json` answer. */
export const commander = (prefix: ReadonlyArray<string>, always: Record<string, Value>, usualMs?: number) => {
  const run = (
    command: string,
    words: ReadonlyArray<string | number> = [],
    options: Record<string, Value> = {},
    timeoutMs = usualMs,
  ) => simdeck(commandLine([...prefix, command], words, { ...always, ...options }), timeoutMs)
  return {
    run,
    /** The answer's shape is simdeck's own struct, in the binary of the same version. */
    json: async <Answer,>(
      command: string,
      words: ReadonlyArray<string | number> = [],
      options: Record<string, Value> = {},
    ) => JSON.parse(await run(command, words, { ...options, json: true })) as Answer,
  }
}

const DEFAULT_MS = 180_000

/** A wait's own deadline, then time for its answer: the process must outlive the wait. */
export const outliving = (seconds: number) => Math.max(DEFAULT_MS, (seconds + 30) * 1000)
