import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { execFile } from "node:child_process"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)
const options = { skip: !existsSync("/usr/bin/quickshell") && "requires Quickshell" }

// Use the actual store, helper and drop handlers with two fake windows.
// Stop or race the helper at a known step instead of racing a QML timer.
async function run(t, { start, before = "", after = "", tick = "", failed = "", done = "root.count > 0", timeout = 5000 }) {
  const dir = mkdtempSync(join(tmpdir(), "sd-pin-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, ".config/omarchy/spacedock.json")
  mkdirSync(join(dir, ".config/omarchy"), { recursive: true })
  mkdirSync(join(dir, "scripts"))
  writeFileSync(file, '{"pins":{"1":["app"]}}')
  for (const name of ["ConfigStore.qml", "Model.js"])
    copyFileSync(new URL("../../" + name, import.meta.url), join(dir, name))
  const source = name => readFileSync(new URL("../../" + name, import.meta.url), "utf8")
  const helper = source("scripts/state.py").replace("        result = process(json.loads(line))", `
        import os, subprocess
        from pathlib import Path
        request = json.loads(line)
        file = Path.home() / ".config/omarchy/spacedock.json"
        if request["op"] == "save":
            with (Path.home() / "writes").open("a") as out:
                print(request["saveId"], file=out)
${before}
        result = process(request)
${after}`)
  writeFileSync(join(dir, "scripts/state.py"), helper)
  const src = source("Spacedock.qml")
  const actions = src.slice(src.indexOf("  property var pendingMoves:"), src.indexOf("  // index counts"))
  const setter = src.indexOf("  function setPins(")
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
import "Model.js" as Model
ShellRoot {
  id: root
  QtObject { id: first }
  QtObject { id: second }
  property var windows: [{ key: "app", ws: 1, address: "0xa", toplevel: first },
                         { key: "app", ws: 2, address: "0xb", toplevel: second }]
  onWindowsChanged: if (root.pinRoutes && root.pinRoutes.size) root.syncPinMoves()
  property var pins: Model.normalizeConfig(settings.value).pins
  property int stage: 0
  property int count: 0
  function moveWindows(list, ws) {
    count++
    console.log("SD_MOVE", stage, list.map(w => w.address).join(","), ws, Model.pinTarget(settings.saved.pins, "app"))
  }
  ${actions}
  ${src.slice(setter, src.indexOf("\n  }", setter) + 4)}
  ConfigStore {
    id: settings
    onFailed: {
      root.rejectPinMoves()
      console.log("SD_CONFLICT", root.pinnedAt("app"))
      ${failed}
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 20
    onTriggered: {
      if (!settings.revision && !settings.confirming) return
      if (root.stage === 0) {
        root.stage = 1
        ${start}
      } else {
        ${tick}
      }
      if (${done}) {
        console.log("SD_DONE", root.pinRoutes.size, Object.keys(root.pendingMoves).length)
        Qt.quit()
      }
    }
  }
}
`)
  let status = 0, stdout = "", stderr = ""
  try {
    ({ stdout, stderr } = await execFileAsync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
      cwd: dir, timeout, killSignal: "SIGKILL", encoding: "utf8",
      env: { HOME: dir, XDG_RUNTIME_DIR: dir, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen",
        QS_DISABLE_FILE_WATCHER: "1", PATH: "/usr/bin", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
    }))
  } catch (err) {
    status = err.code ?? 1
    stdout = err.stdout ?? ""
    stderr = err.stderr ?? ""
  }
  const log = stdout + stderr
  assert.equal(status, 0, log)
  assert.doesNotMatch(log, /ReferenceError|TypeError|Save callback failed/, log)
  const writes = readFileSync(join(dir, "writes"), "utf8").trim().split("\n")
  assert.equal(new Set(writes).size, writes.length, log)
  return { events: log.match(/SD_[A-Z]+[^\n]*/g), saved: JSON.parse(readFileSync(file, "utf8")), writes: writes.length }
}

const loseReply = `        if request["op"] == "save":
            os._exit(19)`
const loseConfirmation = `        if request["op"] == "read" and "saveId" in request:
            os._exit(19)`

// Keep the directory locked past the original four reads. Unlocking
// does not change spacedock.json or send a file event to the store.
const lockDirectory = `            fd = os.open(file.parent, DIRECTORY)
            fcntl.flock(fd, fcntl.LOCK_EX)
            subprocess.Popen(["sleep", "3.4"], pass_fds=(fd,), stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            os.close(fd)`

const twoSaves = `root.drop("app", 1, "2")
        settings.pump()
        root.drop("app", 2, "3")`

const failReads = `        if request["op"] == "read" and "3" in result["value"]["pins"]:
            attempts = Path.home() / "attempts"
            n = int(attempts.read_text()) + 1 if attempts.exists() else 1
            attempts.write_text(str(n))
            if n == 1: raise BlockingIOError()
            if n == 2: raise ValueError()
            if n == 3: os._exit(19)
            if n == 4: del result["saveId"]`

describe("live pin drop", { ...options, concurrency: 6 }, () => {
  test("a conflicting pin save never moves a window, and the next drop still works", async t => {
    const result = await run(t, {
      start: 'settings.revision = "stale"; root.drop("app", 1, "2")',
      failed: "root.stage = 2",
      tick: `if (root.stage === 2) {
            root.stage = 3
            root.drop("app", 1, "2")
            root.drop("app", 2, "3")
          }`
    })
    assert.deepEqual(result.events, ["SD_CONFLICT 1", "SD_MOVE 3 0xa,0xb 3 3", "SD_DONE 2 0"])
    assert.deepEqual(result.saved.pins, { 3: ["app"] })
  })

  test("startup reads recover after a prolonged directory lock and accept a new edit", async t => {
    const result = await run(t, {
      before: `        if request["op"] == "read" and not (Path.home() / "locked").exists():
            (Path.home() / "locked").touch()
${lockDirectory}`,
      start: 'root.drop("app", 1, "2")',
      timeout: 8000
    })
    assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_DONE 1 0"])
    assert.deepEqual(result.saved.pins, { 2: ["app"] })
    assert.equal(result.writes, 1)
  })

  test("a lost reply recovers the committed drop once, even after a busy read", async t => {
    const result = await run(t, {
      start: 'root.drop("app", 1, "2")',
      after: loseReply,
      before: `        if request["op"] == "read" and "saveId" in request and not file.with_suffix(".busy").exists():
              file.with_suffix(".busy").touch()
              raise BlockingIOError`
    })
    assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_DONE 1 0"])
    assert.equal(result.writes, 1)
    assert.deepEqual(result.saved, { pins: { 2: ["app"] } })
  })

  for (const committed of [false, true]) {
    test(`an interruption ${committed ? "after" : "before"} the commit marker settles the journal once`, async t => {
      const result = await run(t, {
        start: 'root.drop("app", 1, "2")',
        before: `        if request["op"] == "save":
              original_write = write
              def stop_at_marker(fd, name, data):
                  if not name.endswith(".ok"):
                      return original_write(fd, name, data)
                  ${committed ? "original_write(fd, name, data)" : ""}
                  os._exit(19)
              write = stop_at_marker`,
        failed: "root.stage = 2",
        done: "root.stage === 2 || root.count > 0"
      })
      assert.deepEqual(result.events, committed ? ["SD_MOVE 1 0xa 2 2", "SD_DONE 1 0"] : ["SD_CONFLICT 1", "SD_DONE 0 0"])
      assert.equal(result.writes, 1)
      assert.deepEqual(result.saved.pins, { [committed ? 2 : 1]: ["app"] })
    })
  }

  for (const [other, retry] of [[true, false], [false, true]]) {
    const reason = other ? "a different save" : "a replaced file"
    const before = other ? `        if request["op"] == "save":
            request["saveId"] = "abc123"` : ""
    const after = other ? loseReply : `        if request["op"] == "save":
            replacement = file.with_suffix(".new")
            replacement.write_bytes(file.read_bytes())
            replacement.replace(file)
            os._exit(19)`
    test(`an identical pin from ${reason} never confirms a drop${retry ? " on retry" : ""}`, async t => {
      const result = await run(t, {
        start: 'root.drop("app", 1, "2")',
        before,
        after: retry ? after + "\n" + loseConfirmation : after,
        failed: "root.stage = 2",
        done: "root.stage === 2"
      })
      assert.deepEqual(result.events, ["SD_CONFLICT 2", "SD_DONE 0 0"])
      assert.deepEqual(result.saved.pins, { 2: ["app"] })
      assert.equal(result.writes, 1)
    })
  }

  for (const lost of [false, true]) {
    test(`a queued conflict retains the first move with ${lost ? "a lost" : "a normal"} reply`, async t => {
      const result = await run(t, {
        start: twoSaves,
        before: `        if request["op"] == "save" and "3" in request["changes"]["pins"]:
              file.write_text(json.dumps({**json.loads(file.read_text()), "opacity": 60}))`,
        after: lost ? loseReply : "",
        failed: "root.stage = 2",
        done: "root.stage === 2"
      })
      assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_CONFLICT 2", "SD_DONE 1 0"])
      assert.deepEqual(result.saved, { pins: { 2: ["app"] }, opacity: 60 })
      assert.equal(result.writes, 2)
    })
  }

  for (const [failure, lock, readError, retries] of [
    ["a lock", lockDirectory, "", 1],
    ["lost confirmation replies", "", loseConfirmation, 1],
    ["repeated read failures", "", failReads, 4]
  ]) {
    test(`a lost second save reply followed by ${failure} only moves to the final workspace`, async t => {
      const result = await run(t, {
        start: twoSaves,
        after: `        if request["op"] == "save" and "3" in request["changes"]["pins"]:
${lock}
            os._exit(19)
${readError}`,
        tick: `if (root.stage === 1 && settings.retries >= ${retries}) {
            root.stage = 2
            console.log("SD_WAIT", !!settings.confirming, !!root.pendingMoves.app, root.count)
          }`,
        timeout: 8000
      })
      assert.deepEqual(result.events, ["SD_WAIT true true 0", "SD_MOVE 2 0xa,0xb 3 3", "SD_DONE 2 0"])
      assert.deepEqual(result.saved.pins, { 3: ["app"] })
      assert.equal(result.writes, 2)
    })
  }

  test("a drop queued during a lock survives a read-only pause and supersedes the older moves", async t => {
    const result = await run(t, {
      start: twoSaves,
      after: `        if request["op"] == "save" and "3" in request["changes"]["pins"]:
            os._exit(19)
${failReads}`,
      tick: `if (root.stage === 1 && settings.confirming && settings.retries) {
            root.stage = 2
            console.log("SD_QUEUED", root.drop("app", 3, "4"))
          } else if (root.stage === 2 && settings.retries >= 4) {
            root.stage = 3
            console.log("SD_PAUSED", root.pinnedAt("app"), root.drop("app", 2, "5"), !!root.pendingMoves.app)
          }`,
      timeout: 8000
    })
    assert.deepEqual(result.events, ["SD_QUEUED true", "SD_PAUSED 2 false true", "SD_MOVE 3 0xa,0xb 4 4", "SD_DONE 2 0"])
    assert.deepEqual(result.saved.pins, { 4: ["app"] })
    assert.equal(result.writes, 3)
  })

  test("a second drag from the original visible icon follows only its window", async t => {
    const result = await run(t, {
      start: 'root.drop("app", 1, "2")',
      tick: `if (root.count === 1 && root.stage === 1) {
            root.stage = 2
            const section = Model.buildSections(root.pins, root.windows, 1, 3)[0]
            const icon = section.items[0]
            console.log("SD_ICON", section.id, icon.pinned, icon.windows[0].address)
            root.drop(icon.key, section.id, "3")
          }`,
      done: 'root.stage === 2 && !!settings.saved.pins["3"]'
    })
    assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_ICON 1 false 0xa", "SD_MOVE 2 0xa 3 3", "SD_DONE 1 0"])
    assert.deepEqual(result.saved.pins, { 3: ["app"] })
    assert.equal(result.writes, 2)
  })

  test("1 -> 2 -> 1 follows both handles before the model catches up", async t => {
    const result = await run(t, {
      start: 'root.drop("app", 1, "2")',
      tick: `if (root.count === 1 && root.stage === 1) {
            root.stage = 2
            root.drop("app", 2, "1")
          } else if (root.count === 2) {
            console.log("SD_PENDING", root.pinRoutes.size)
            root.windows = root.windows.map(w => Object.assign({}, w, { ws: 2 }))
            root.windows = root.windows.map(w => Object.assign({}, w, { ws: 1 }))
            root.stage = 3
          }`,
      done: "root.stage === 3"
    })
    assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_MOVE 2 0xa,0xb 1 1", "SD_PENDING 2", "SD_DONE 0 0"])
    assert.equal(result.writes, 2)
    assert.deepEqual(result.saved.pins, { 1: ["app"] })
  })

  test("the QML timer releases an unacknowledged route without another dispatch", async t => {
    const result = await run(t, {
      start: 'root.drop("app", 1, "2")',
      tick: "if (root.pinRoutes.size) root.stage = 2",
      done: "root.stage === 2 && !root.pinRoutes.size"
    })
    assert.deepEqual(result.events, ["SD_MOVE 1 0xa 2 2", "SD_DONE 0 0"])
    assert.equal(result.writes, 1)
  })
})
