import assert from "node:assert/strict"
import {describe, it} from "node:test"
import reloadField from "./reload_field.js"

function pageWith(value) {
  const field = {value}
  return {field, doc: {getElementById: id => (id === "item_name" ? field : null)}}
}

describe("reloadField", () => {
  it("shows someone else's saved text in a field the user hasn't changed", () => {
    const {field, doc} = pageWith("Milk")

    reloadField(doc, {id: "item_name", from: "Milk", to: "Oat milk"})

    assert.equal(field.value, "Oat milk")
  })

  it("keeps text the user typed since the server last saw the field", () => {
    const {field, doc} = pageWith("Milk carton")

    reloadField(doc, {id: "item_name", from: "Milk", to: "Oat milk"})

    assert.equal(field.value, "Milk carton")
  })

  it("does nothing when the field is gone", () => {
    const {doc} = pageWith("Milk")

    assert.doesNotThrow(() => reloadField(doc, {id: "item_notes", from: "", to: "x"}))
  })
})
