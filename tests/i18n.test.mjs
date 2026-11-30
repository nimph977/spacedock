import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync, readdirSync } from "node:fs"

const dir = new URL("../i18n/", import.meta.url)
const en = JSON.parse(readFileSync(new URL("en.json", dir), "utf8"))

test("every translation has exactly the English keys and placeholders", () => {
  for (const file of readdirSync(dir).filter(f => f !== "en.json")) {
    const other = JSON.parse(readFileSync(new URL(file, dir), "utf8"))
    assert.deepEqual(Object.keys(other).sort(), Object.keys(en).sort(), file)
    for (const key of Object.keys(en)) {
      const holes = s => (s.match(/%\d/g) || []).sort().join()
      assert.equal(holes(other[key]), holes(en[key]), `${file}: ${key}`)
    }
  }
})

test("every key the QML asks for exists in English", () => {
  const qml = readdirSync(new URL("..", import.meta.url)).filter(f => f.endsWith(".qml"))
    .map(f => readFileSync(new URL("../" + f, import.meta.url), "utf8")).join("\n")
  const used = [...qml.matchAll(/\bt\("([a-zA-Z.]+)"/g)].map(m => m[1])
  assert.ok(used.length > 10)
  // A key built at run time ("settings.page." + id) needs some key under it.
  for (const key of used) assert.ok(key.endsWith(".") ? Object.keys(en).some(k => k.startsWith(key)) : key in en, key)
})
