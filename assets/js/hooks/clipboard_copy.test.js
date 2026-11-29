import assert from "node:assert/strict"
import {afterEach, beforeEach, describe, it, mock} from "node:test"
import ClipboardCopy from "./clipboard_copy.js"

function button() {
  const live = {textContent: ""}
  return {
    isConnected: true,
    dataset: {copy: "secret", state: "idle"},
    querySelector: () => live,
    live,
  }
}

function hookFor(el) {
  const hook = Object.create(ClipboardCopy)
  hook.el = el
  return hook
}

describe("ClipboardCopy", () => {
  let resolveWrite

  beforeEach(() => {
    mock.timers.enable({apis: ["setTimeout"]})
    Object.defineProperty(globalThis, "navigator", {
      configurable: true,
      value: {clipboard: {writeText: () => new Promise((resolve) => (resolveWrite = resolve))}},
    })
  })

  afterEach(() => mock.timers.reset())

  it("shows Copied, then goes back to idle", async () => {
    const el = button()
    const copying = hookFor(el).copy("secret")

    resolveWrite()
    await copying

    assert.equal(el.dataset.state, "copied")
    assert.equal(el.live.textContent, "Copied to clipboard")
    mock.timers.tick(2000)
    assert.equal(el.dataset.state, "idle")
  })

  it("does nothing when the write finishes after the button is gone", async () => {
    const el = button()
    const hook = hookFor(el)
    const copying = hook.copy("secret")

    el.isConnected = false
    hook.destroyed()
    resolveWrite()
    await copying

    assert.equal(el.dataset.state, "idle")
    assert.equal(el.live.textContent, "")
  })
})
