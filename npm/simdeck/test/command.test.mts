import * as assert from "node:assert/strict"
import { test } from "node:test"

import { commandLine } from "../src/command.mts"

test("options are flags, what is left out is not sent, words stand as they are", () => {
  assert.deepEqual(
    commandLine(["web", "click"], ["#save"], { nth: 2, double: true, httpOnly: true, as: undefined, dark: false }),
    ["web", "click", "--nth", "2", "--double", "--http-only", "--", "#save"],
  )
  assert.deepEqual(commandLine(["type"], ["--json"], {}), ["type", "--", "--json"])
})
