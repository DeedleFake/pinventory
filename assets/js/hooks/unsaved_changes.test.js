import assert from "node:assert/strict"
import {describe, it} from "node:test"
import UnsavedChanges from "./unsaved_changes.js"

function mountOn(url, {dirty}) {
  const win = new EventTarget()
  win.location = new URL(url)
  win.answers = []
  win.prompts = 0
  win.confirm = () => {
    win.prompts += 1
    return win.answers.shift() ?? false
  }

  const clickListeners = []
  const doc = {
    addEventListener: (type, fn) => type === "click" && clickListeners.push(fn),
    removeEventListener: () => {},
  }

  globalThis.window = win
  globalThis.document = doc

  const serverEvents = {}
  const navigations = []
  const hook = Object.create(UnsavedChanges)
  hook.el = {dataset: {dirty: String(dirty)}}
  hook.handleEvent = (event, fn) => {
    serverEvents[event] = fn
  }
  hook.js = () => ({navigate: href => navigations.push(href)})
  hook.mounted()

  const page = {
    win,
    navigations,
    serverPush(event, payload) {
      serverEvents[event](payload)
    },
    clickLink(href) {
      const link = {href, target: "", hasAttribute: () => false}
      const event = {
        button: 0,
        defaultPrevented: false,
        target: {closest: () => link},
        preventDefault() {
          this.defaultPrevented = true
        },
        stopImmediatePropagation() {},
      }
      clickListeners.forEach(fn => fn(event))
      return !event.defaultPrevented
    },
    back(detail) {
      return win.dispatchEvent(
        new CustomEvent("phx:before-navigate", {cancelable: true, detail: {pop: true, ...detail}}),
      )
    },
    patched() {
      win.dispatchEvent(new CustomEvent("phx:page-loading-stop", {detail: {kind: "patch"}}))
    },
    closeTab() {
      return win.dispatchEvent(new Event("beforeunload", {cancelable: true}))
    },
  }
  return page
}

describe("UnsavedChanges", () => {
  it("asks before Back leaves a page with unsaved edits and stays on cancel", () => {
    const page = mountOn("https://app.test/item/1", {dirty: true})
    page.win.answers.push(false)

    assert.equal(page.back({href: "https://app.test/items", patch: false}), false)
    assert.equal(page.win.prompts, 1)
  })

  it("lets Back leave once the user confirms", () => {
    const page = mountOn("https://app.test/item/1", {dirty: true})
    page.win.answers.push(true)

    assert.equal(page.back({href: "https://app.test/items", patch: false}), true)
    assert.equal(page.closeTab(), true)
    assert.equal(page.win.prompts, 1)
  })

  it("lets Back go without asking when nothing is unsaved", () => {
    const page = mountOn("https://app.test/item/1", {dirty: false})

    assert.equal(page.back({href: "https://app.test/items", patch: false}), true)
    assert.equal(page.win.prompts, 0)
  })

  it("warns again after a confirmed link kept the page open", () => {
    const page = mountOn("https://app.test/item/1", {dirty: true})
    page.win.answers.push(true)

    assert.equal(page.clickLink("https://app.test/item/1?note=1"), true)
    page.patched()

    assert.equal(page.closeTab(), false)
  })

  it("asks before the server's navigation drops other edits", () => {
    const page = mountOn("https://app.test/item", {dirty: true})
    page.win.answers.push(false, true)

    page.serverPush("confirm-leave", {to: "/item/2"})
    assert.deepEqual(page.navigations, [])

    page.serverPush("confirm-leave", {to: "/item/2"})
    assert.deepEqual(page.navigations, ["/item/2"])
    assert.equal(page.closeTab(), true)
  })
})
