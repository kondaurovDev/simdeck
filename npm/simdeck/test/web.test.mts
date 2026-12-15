// A desktop browser driven through the package, as a scenario would: needs Chrome and a
// simdeck binary (SIMDECK_BIN=<checkout>/.build/debug/simdeck, else the one on PATH).
import * as assert from "node:assert/strict"
import * as path from "node:path"
import { after, before, test } from "node:test"
import { pathToFileURL } from "node:url"

import { page, SimdeckError } from "../src/index.mts"

type Seen = { type: string; key: string | null; shift: boolean; trusted: boolean; on: string | null }

const web = page()
const seen = async () => (await web.evaluate("window.seen")) as Seen[]
const forget = () => web.evaluate("window.seen = []")

before(async () => {
  const started = await web.start(pathToFileURL(path.join(import.meta.dirname, "page.html")).href, {
    browser: "chrome",
    window: "900x700",
  })
  assert.equal(started.width, 900)
  assert.equal(started.reused, false)
})

after(() => web.stop())

test("typing is key presses, in any language, after what the field holds", async () => {
  assert.equal(await web.typeInto("#name", " Жук 5!"), "start Жук 5!")
  const keys = (await seen()).filter((event) => event.type === "keydown")
  assert.ok(keys.length >= 7 && keys.every((event) => event.trusted && event.on === "name"))
})

test("a key edits as it does under a hand, its modifiers held", async () => {
  await web.key("shift+left")
  await web.key("shift+left")
  await web.key("delete")
  assert.equal(await web.evaluate(`document.querySelector('[data-testid="name"]').value`), "start Жук ")
  await web.key("cmd+a")
  await web.type("new")
  assert.equal(await web.evaluate(`document.querySelector('[data-testid="name"]').value`), "new")
})

test("typing goes where the click put the focus", async () => {
  await web.click("#notes")
  await web.type("x")
  await web.key("enter")
  await web.type("y")
  assert.equal(await web.evaluate(`document.querySelector("textarea").value`), "x\ny")
})

test("a click is the mouse's, twice and with a modifier held", async () => {
  await forget()
  await web.click("#from", { holding: "shift", double: true })
  const events = await seen()
  assert.deepEqual(
    events.map((event) => event.type),
    ["mousedown", "click", "mousedown", "click", "dblclick"],
  )
  assert.ok(events.every((event) => event.shift && event.trusted && event.on === "from"))
})

test("a covered button is not clicked, though its click() would answer", async () => {
  const cover = (display: string) =>
    web.evaluate(`document.querySelector('[data-testid="cover"]').style.display = "${display}"`)
  await cover("block")
  await forget()
  await web.click("#covered").catch((error: unknown) => assert.ok(error instanceof SimdeckError))
  assert.ok((await seen()).every((event) => event.on !== "covered"))
  await cover("none")
  await web.click("#covered")
  assert.equal((await seen()).at(-1)?.on, "covered")
})

test("a drag carries the pressed mouse from one element to the other", async () => {
  await web.evaluate("window.dragged = 0")
  await web.drag("#from", "#to")
  assert.ok(Number(await web.evaluate("window.dragged")) >= 10)
})

test("reads, and a refusal in simdeck's own words", async () => {
  assert.equal(await web.text("#from"), "from")
  assert.equal(await web.count("#to"), 1)
  await assert.rejects(web.wait("#nothing", 1), SimdeckError)
})

test("a shot is the viewport, its points the page's CSS pixels", async () => {
  const shot = await web.shot({ name: "simdeck-web-test", max: 450 })
  assert.equal(shot.width, 450)
  assert.equal(shot.pointsPerPixel, 2)
  assert.ok(shot.path.includes(`${path.sep}simdeck${path.sep}simdeck-web-test-`))
})
