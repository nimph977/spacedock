import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

const source = name => readFileSync(new URL("../" + name, import.meta.url), "utf8")
const model = { exports: {} }
new Function("module", source("Model.js").replace(".pragma library", ""))(model)
const M = model.exports

test("the selected Taildrop peer must still own its DNS name", () => {
  const peer = { id: "one", dns: "laptop.example.ts.net", canSend: true }
  const other = { ...peer, id: "two" }
  assert.equal(M.currentPeer([peer], peer), peer)
  assert.equal(M.currentPeer([{ ...peer, canSend: false }], peer).canSend, false)
  assert.equal(M.currentPeer([other], peer), null)
  assert.equal(M.currentPeer([peer, other], peer), null)
  assert.equal(M.currentPeer([], peer), null)
  for (const dns of ["", "-h", "laptop..net", "host/other", "host#share"]) {
    const invalid = { ...peer, dns }
    assert.equal(M.currentPeer([invalid], invalid), null)
  }
})

test("editing a visible folder preserves filtered entries, duplicates and extra fields", () => {
  const hidden = { path: "Work" }
  const first = { path: "/tmp", extra: "keep" }
  const raw = { folders: [hidden, first, null, { path: "/tmp", extra: "2" }] }
  assert.deepEqual(M.normalizeConfig(raw).folders.map(f => f.path), ["/tmp", "/tmp"])
  assert.deepEqual(M.editFolder(raw, 0, { sort: "name" }), [hidden, { ...first, sort: "name" }, null, raw.folders[3]])
  assert.deepEqual(M.editFolder(raw, 1, null), [hidden, first, null])
  assert.equal(M.editFolder(raw, 2, null), null)
  assert.deepEqual(M.folderList(raw).concat({ path: "/new" }), [...raw.folders, { path: "/new" }])
  assert.deepEqual(M.normalizeConfig({}).folders[0], {
    name: "Downloads", path: "~/Downloads", icon: "folder-download", display: "folder", sort: "added", view: "auto"
  })
  assert.deepEqual(M.editFolder({}, 0, null), [])
})

test("all file drop targets reject oversized selections as a unit", () => {
  const short = "file:///tmp/one"
  assert.equal(M.droppedPaths(Array(1024).fill(short)).length, 1024)
  assert.deepEqual(M.droppedPaths(Array(1025).fill(short)), [])
  assert.deepEqual(M.droppedPaths([short, "file:///" + "a".repeat(4095)]), [])
  assert.deepEqual(M.droppedPaths(Array(70).fill("file:///" + "ą".repeat(1000))), [])
})

// Run the QML action bodies against a compositor that records commands and
// a store with explicit batch boundaries. No desktop services are required.
function actions() {
  const src = source("Spacedock.qml")
  const saves = [], commands = []
  const root = { activeWs: 1, pins: { 1: ["app"] }, pendingMoves: Object.create(null), windows: [] }
  const settings = { change(patch, callback) {
    Object.assign(root, patch)
    if (callback) saves.push(() => callback({ pins: root.pins }))
    return true
  } }
  for (const name of ["goTo", "drop", "setPins", "pinnedAt", "moveWindows", "pin", "quit"]) {
    const start = src.indexOf("  function " + name + "(")
    assert.notEqual(start, -1)
    const body = src.slice(start, src.indexOf("\n  }", start) + 4)
    root[name] = new Function("root", "Model", "settings", "Hyprland", "return " + body)(
      root, M, settings, { dispatch: cmd => commands.push(cmd) })
  }
  return { root, saves, commands }
}

test("navigation accepts high positive workspace ids without accepting invalid targets", () => {
  const { root, commands } = actions()
  for (const id of [1, 99, 100, "101"]) assert.ok(root.goTo(id))
  for (const id of [0, -1, 1.5, "01", "1a", "1.0", "1\n", [], 2147483648]) assert.equal(root.goTo(id), false)
  assert.equal(commands.length, 3)
  assert.match(commands.at(-1), /"101"/)
  assert.equal(M.isSpaceId("100"), false)
})

test("only a committed drop moves the original windows still in scope", () => {
  const { root, commands, saves } = actions()
  const live = { key: "app", ws: 1, address: "0xa", toplevel: {} }
  const moved = { ...live, address: "0xb", toplevel: {} }
  const gone = { ...live, address: "0xc", toplevel: {} }
  root.windows = [live, moved, gone]
  root.drop("app", 1, "2")
  assert.equal(commands.length, 0)
  root.windows = [{ ...live }, { ...moved, ws: 3 }, { ...gone, toplevel: {} }]
  saves.shift()()
  assert.equal(commands.length, 1)
  assert.match(commands[0], /workspace = "2".*address:0xa/)
  assert.equal(Object.keys(root.pendingMoves).length, 0)
})

test("two rapid drops keep only the final destination and independent apps", () => {
  const { root, commands, saves } = actions()
  root.windows = ["app", "other"].map((key, i) => ({ key, ws: 1, address: "0x" + (i + 1), toplevel: {} }))
  root.drop("app", 1, "2")
  root.drop("other", 1, "2")
  root.drop("app", 2, "3")
  saves.forEach(done => done())
  assert.equal(commands.length, 2)
  assert.match(commands[0], /workspace = "2".*address:0x2/)
  assert.match(commands[1], /workspace = "3".*address:0x1/)
})

test("close all ignores gone or replaced windows and follows shelf scope", () => {
  const { root } = actions()
  const closed = []
  const win = i => ({ key: "app", ws: 1, address: "0x" + i, toplevel: { close: () => closed.push(i) } })
  const item = { key: "app", windows: [win(1), win(2), win(3), win(4)] }
  root.windows = [win(1), { ...item.windows[1], ws: 2 }, item.windows[2], { ...item.windows[3], key: "other" }]
  root.quit(item, 1)
  assert.deepEqual(closed, [3])
  root.quit(item, -1)
  assert.deepEqual(closed, [3, 2, 3])
})
