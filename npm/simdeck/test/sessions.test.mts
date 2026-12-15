// Sessions side by side: needs Chrome and a simdeck binary, as web.test.mts.
import * as assert from "node:assert/strict"
import { execFile, spawn } from "node:child_process"
import { once } from "node:events"
import { readdirSync } from "node:fs"
import { createServer } from "node:http"
import type { AddressInfo } from "node:net"
import { homedir } from "node:os"
import * as path from "node:path"
import { after, before, test } from "node:test"
import { setTimeout as sleep } from "node:timers/promises"
import { promisify } from "node:util"

import { devices, page } from "../src/index.mts"

// What the shared session is named after: a run inside another simdeck session leaves it be.
process.env["SIMDECK_OWNER"] = `npm-test-${process.pid}`

const server = createServer((_, response) => {
  response.setHeader("content-type", "text/html")
  response.end('<input data-testid="box">')
})
let origin = ""
const booted = (await devices()).find((device) => device.state === "Booted" && /iPhone/.test(device.name))
const CHROME = { browser: "chrome", window: "900x700" }

before(async () => {
  server.listen(0, "localhost")
  await once(server, "listening")
  origin = `http://localhost:${(server.address() as AddressInfo).port}`
})
after(() => server.close())

test("pages at once keep their address, cookies, storage and typing apart", async () => {
  await Promise.all(
    ["ann", "bob", "cid"].map(async (who) => {
      const web = page()
      await web.start(`${origin}/${who}`, CHROME)
      await web.cookie("me", who)
      await web.evaluate(`localStorage.me = "${who}"`)
      for (let turn = 1; turn <= 3; turn += 1) {
        await web.click("#box")
        await web.type(who)
        assert.deepEqual(
          await web.evaluate(`[location.pathname, document.cookie, localStorage.me, document.querySelector("input").value]`),
          [`/${who}`, `me=${who}`, who, who.repeat(turn)],
        )
      }
      await web.stop()
    }),
  )
})

const running = async (mark: string) =>
  (await promisify(execFile)("ps", ["-axo", "command"])).stdout.split("\n").filter((line) => line.includes(mark)).length

test("a killed scenario takes its browser with it", async () => {
  const mark = `killed-${process.pid}`
  const code = `
    const { page } = await import(${JSON.stringify(new URL("../src/index.mts", import.meta.url).href)})
    await page().start("${origin}/${mark}", ${JSON.stringify(CHROME)})
    console.log("up")
    setInterval(() => {}, 1000)`
  // The browser's command line names its profile, and the profile the session, after its owner.
  const child = spawn(process.execPath, ["--input-type=module", "-e", code], {
    env: { ...process.env, SIMDECK_OWNER: mark },
    stdio: ["ignore", "pipe", "inherit"],
  })
  await once(child.stdout, "data")
  assert.ok((await running(`chromium-${mark}`)) > 0)
  child.kill("SIGKILL")
  const until = Date.now() + 10_000
  while ((await running(`chromium-${mark}`)) > 0 && Date.now() < until) await sleep(300)
  assert.equal(await running(`chromium-${mark}`), 0)
})

test("a named session is the one another page of that name goes on with", async () => {
  const first = page({ session: "kept" })
  await first.start(`${origin}/kept`, CHROME)
  assert.equal(new URL(await page({ session: "kept" }).url()).pathname, "/kept")
  await first.stop()
})

const sessionFiles = () =>
  readdirSync(path.join(homedir(), "Library/Caches/simdeck/web")).filter((name) => name.startsWith("session-"))

test("a Safari session its script left goes with the script", { skip: booted === undefined && "no simulator is booted" }, async () => {
  const before = sessionFiles()
  const code = `
    const { page } = await import(${JSON.stringify(new URL("../src/index.mts", import.meta.url).href)})
    await page().start("${origin}/left", { device: ${JSON.stringify(booted?.udid)} })`
  const child = spawn(process.execPath, ["--input-type=module", "-e", code], { stdio: "inherit" })
  await once(child, "exit")
  assert.equal(child.exitCode, 0)
  const until = Date.now() + 10_000
  while (sessionFiles().length > before.length && Date.now() < until) await sleep(300)
  assert.deepEqual(sessionFiles(), before)
})
