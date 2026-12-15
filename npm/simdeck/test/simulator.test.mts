// The simulator through the package, in iOS's own Settings: needs one booted (an iPhone
// first), and is skipped without.
import * as assert from "node:assert/strict"
import { statSync } from "node:fs"
import { tmpdir } from "node:os"
import * as path from "node:path"
import { after, before, describe, test } from "node:test"

import { devices, simulator, SimdeckError, type Element } from "../src/index.mts"

const SETTINGS = "com.apple.Preferences"
const up = (await devices().catch(() => [])).filter((device) => device.state === "Booted")
// Settings is a list on a phone and two columns on an iPad: the steps are a phone's.
const booted = up.find((device) => /iPhone/.test(device.name)) ?? up[0]
const phone = simulator(booted?.udid)

const all = (element: Element): Element[] => [element, ...element.children.flatMap(all)]
const labels = async () => all(await phone.tree()).map((element) => element.label ?? "")

describe("a simulator", { skip: booted === undefined && "no simulator is booted" }, () => {
  before(async () => {
    await phone.terminate(SETTINGS).catch(() => undefined)
    await phone.launch(SETTINGS)
  })
  after(() => phone.terminate(SETTINGS))

  test("a target waited for is an element, and an element is a target", async () => {
    const general = await phone.wait("General", 10)
    assert.ok(general.frame.width > 0)
    await phone.tap(general)
    await phone.wait("About", 5)
    await phone.back()
    await phone.wait("General", 5)
  })

  test("scroll on reads further, back returns", async () => {
    const at = async () =>
      all(await phone.tree()).find((element) => element.label === "General")?.frame.y ?? -Infinity
    const start = await at()
    await phone.scroll("on")
    await new Promise((done) => setTimeout(done, 800))
    assert.ok((await at()) < start)
    await phone.scroll("back")
  })

  test("a shot says its size and scale", async () => {
    const screen = await phone.screen()
    const shot = await phone.shot(path.join(tmpdir(), "simdeck-test.png"), { max: 800 })
    assert.equal(Math.max(shot.width, shot.height), 800)
    assert.ok(statSync(shot.path).size > 0)
    const tall = Math.max(screen.width, screen.height)
    assert.ok(Math.abs(shot.pointsPerPixel * 800 - tall) < 2)
  })

  test("a shot without a file goes to the temporary folder, and one screen has one glance", async () => {
    const small = await phone.shot({ name: "simdeck-test", max: 400 })
    assert.ok(small.path.startsWith(path.join(tmpdir(), "simdeck", "simdeck-test-")))
    assert.equal((await phone.shot()).glance, small.glance)
    await phone.tap("General")
    await phone.wait("About")
    assert.notEqual((await phone.shot({ max: 400 })).glance, small.glance)
    await phone.back()
    await phone.wait("General")
  })

  test("no system prompt is null, a missing element is a refusal", async () => {
    assert.equal(await phone.alert.read(), null)
    await assert.rejects(phone.tap("no such thing here"), SimdeckError)
    assert.ok((await labels()).length > 3)
  })

  test("apps are listed", async () => {
    assert.ok((await phone.apps({ all: true })).some((app) => app.bundleId === SETTINGS))
  })
})
