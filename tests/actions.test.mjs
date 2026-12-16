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

test("editing one drive setting preserves unknown fields without writing normalized defaults", () => {
  const qml = source("Spacedock.qml")
  const start = qml.indexOf("  function setDriveOption(")
  const raw = { sort: "kind", extra: { keep: true } }
  const settings = { value: { driveFolder: raw } }
  const patch = {}
  const edit = new Function("root", "settings", "return " + qml.slice(start, qml.indexOf("\n  }", start) + 4))(
    { writeConfig: fn => fn(patch) }, settings)
  edit("view", "grid")
  assert.deepEqual({ ...patch.driveFolder }, { sort: "kind", view: "grid", extra: { keep: true } })
  assert.equal(raw.view, undefined)
  settings.value = {}
  edit("display", "stack")
  assert.deepEqual({ ...patch.driveFolder }, { display: "stack" })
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
const actionBodies = (() => {
  const src = source("Spacedock.qml")
  return ["goTo", "drop", "setPins", "pinnedAt", "moveWindows", "pin", "quit",
    "savePin", "syncPinMoves", "rejectPinMoves", "reorderWorkspaces"].map(name => {
    const start = src.indexOf("  function " + name + "(")
    assert.notEqual(start, -1)
    return [name, new Function("root", "Model", "settings", "Hyprland", "pinTimeout", "Date",
      "return " + src.slice(start, src.indexOf("\n  }", start) + 4))]
  })
})()

function actions() {
  const saves = [], commands = []
  let now = 0
  const pinTimeout = { restart() { this.running = true }, stop() { this.running = false } }
  const root = { activeWs: 1, pins: { 1: ["app"] }, pendingMoves: Object.create(null), pinRoutes: new Map(), windows: [] }
  const settings = { change(patch, callback) {
    Object.assign(root, patch)
    if (callback) saves.push((pins = root.pins) => callback({ pins }))
    return true
  } }
  const hyprland = { dispatch: cmd => commands.push(cmd) }
  const clock = { now: () => now }
  for (const [name, compile] of actionBodies)
    root[name] = compile(root, M, settings, hyprland, pinTimeout, clock)
  return { root, saves, commands, pinTimeout, advance(ms) { now += ms; root.syncPinMoves() } }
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

function windows() {
  return [1, 1, 2, 2, 3].map((ws, i) => ({ key: "app", ws, address: "0x" + (i + 1), toplevel: {} }))
}

function moves(commands) {
  return commands.map(cmd => {
    const [, ws, address] = cmd.match(/workspace = "(\d+)".*address:0x(\d+)/)
    return address + "->" + ws
  })
}

test("1 -> 2 -> target includes both sources across all dispatch phases", () => {
  for (const target of ["3", "1"]) {
    for (const phase of ["one batch", "second queued", "first dispatched", "partial update", "model caught up"]) {
      const { root, saves, commands, pinTimeout } = actions()
      root.windows = windows()
      root.drop("app", 1, "2")
      assert.equal(root.reorderWorkspaces([1, 2]), false)
      const first = root.pins
      const dispatched = !["one batch", "second queued"].includes(phase)
      if (dispatched) {
        saves.shift()()
        assert.deepEqual(moves(commands), ["1->2", "2->2"])
        assert.equal(root.reorderWorkspaces([1, 2]), false)
        if (phase === "partial update" || phase === "model caught up") {
          root.windows = root.windows.map((w, i) => i === 0 || (i === 1 && phase === "model caught up") ? { ...w, ws: 2 } : w)
          root.syncPinMoves()
          assert.equal(root.pinRoutes.size, phase === "partial update" ? 1 : 0)
        }
      }
      root.drop("app", 2, target)
      if (phase === "second queued") saves.shift()(first)
      if (!dispatched) assert.equal(commands.length, 0)
      saves.forEach(done => done())
      const expected = dispatched ? ["1->2", "2->2"] : []
      if (dispatched || target === "3") expected.push("1->" + target, "2->" + target)
      expected.push("3->" + target, "4->" + target)
      assert.deepEqual(moves(commands), expected, `${target} / ${phase}`)
      assert.equal(pinTimeout.running, true)
      if (dispatched) {
        // An unrelated model refresh may still report workspace 1.
        root.syncPinMoves()
        assert.equal(root.pinRoutes.size, 4)
        root.windows = root.windows.map(w => w.ws === 1 ? { ...w, ws: 2 } : w)
        root.syncPinMoves()
      }
      root.windows = root.windows.map(w => ({ ...w, ws: Number(target) }))
      root.syncPinMoves()
      assert.equal(root.pinRoutes.size, 0)
      assert.equal(pinTimeout.running, false)
      assert.deepEqual(moves(commands), expected)
    }
  }
})

test("dragging the still visible original icon only takes its handles across phases", () => {
  for (const phase of ["delayed model", "partial update", "model caught up before save", "route expired before save"]) {
    const { root, saves, commands, advance, pinTimeout } = actions()
    root.windows = windows()
    root.drop("app", 1, "2")
    saves.shift()()
    if (phase === "partial update") root.windows[0] = { ...root.windows[0], ws: 2 }
    const [section] = M.buildSections(root.pins, root.windows, 1, 3)
    const [icon] = section.items
    assert.equal(icon.pinned, false)
    assert.equal(icon.windows.length, phase === "partial update" ? 1 : 2)
    root.drop(icon.key, section.id, "3")
    assert.equal(root.reorderWorkspaces([1, 3]), false)
    if (phase === "model caught up before save")
      root.windows = root.windows.map(w => w.ws === 1 ? { ...w, ws: 2 } : w)
    if (phase === "route expired before save") advance(pinTimeout.interval)
    saves.shift()()
    const expected = phase === "partial update" ? ["2->3"] : ["1->3", "2->3"]
    assert.deepEqual(moves(commands), ["1->2", "2->2", ...expected], phase)
    assert.deepEqual(root.pins, { 3: ["app"] })
    assert.deepEqual(Object.keys(root.pendingMoves), [])
  }
})

test("a second drop from the original icon cannot follow replacements or unrelated moves", () => {
  const { root, saves, commands } = actions()
  root.windows = windows()
  root.drop("app", 1, "2")
  saves.shift()()
  root.drop("app", 1, "3")
  root.windows[0] = { ...root.windows[0], toplevel: {} }
  root.windows[1] = { ...root.windows[1], ws: 4 }
  saves.shift()()
  assert.deepEqual(moves(commands), ["1->2", "2->2"])
  assert.equal(root.pinRoutes.size, 0)
})

test("a failed follow-up restores just the confirmed action on surviving source windows", () => {
  const { root, saves, commands } = actions()
  root.windows = windows()
  root.drop("app", 1, "2")
  const first = root.pins
  root.drop("app", 2, "3")
  saves.shift()(first)
  root.windows[1] = { ...root.windows[1], ws: 4 }
  root.pins = first
  root.rejectPinMoves()
  root.rejectPinMoves()
  assert.deepEqual(moves(commands), ["1->2"])
  assert.deepEqual(Object.keys(root.pendingMoves), [])
})

test("a conflicting external pin supersedes the earlier confirmed destination", () => {
  const { root, saves, commands } = actions()
  root.windows = windows()
  root.drop("app", 1, "2")
  const first = root.pins
  root.drop("app", 2, "3")
  saves.shift()(first)
  root.pins = { 4: ["app"] }
  root.rejectPinMoves()
  assert.equal(commands.length, 0)
})

test("a pending route never follows a replaced, retargeted or out-of-scope window", () => {
  const { root, saves, commands } = actions()
  root.windows = windows()
  root.drop("app", 1, "2")
  saves.shift()()
  root.drop("app", 2, "3")
  const [a, b, c, d] = root.windows
  root.windows = [{ ...a, ws: 4 }, { ...b, key: "other" }, { ...c, address: "0xf" }, { ...d, toplevel: {} }]
  saves.shift()()
  assert.deepEqual(moves(commands), ["1->2", "2->2"])
  assert.equal(root.pinRoutes.size, 0)
})

test("unconfirmed dispatches expire without a retry or a stale source on later drops", () => {
  const { root, saves, commands, pinTimeout, advance } = actions()
  root.windows = windows()
  root.drop("app", 1, "2")
  saves.shift()()
  const delay = pinTimeout.interval
  assert.ok(delay > 0 && delay <= 5000)
  advance(delay - 1)
  assert.equal(root.pinRoutes.size, 2)
  advance(1)
  assert.equal(root.pinRoutes.size, 0)
  assert.equal(pinTimeout.running, false)
  root.drop("app", 2, "3")
  saves.shift()()
  assert.deepEqual(moves(commands), ["1->2", "2->2", "3->3", "4->3"])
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
