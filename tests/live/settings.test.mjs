import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { copyFileSync, readdirSync, renameSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

const options = { skip: !existsSync("/usr/bin/quickshell") && "requires Quickshell" }

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "sd-settings-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, ".config/omarchy/spacedock.json")
  mkdirSync(join(dir, ".config/omarchy"), { recursive: true })
  mkdirSync(join(dir, "scripts"))
  for (const name of ["ConfigStore.qml", "scripts/state.py"])
    copyFileSync(new URL("../../" + name, import.meta.url), join(dir, name))

  return { dir, file }
}

async function run(dir, onLog = () => {}) {
  const proc = spawn("/usr/bin/quickshell", ["--no-color", "-p", dir], {
    cwd: dir, timeout: 6000, killSignal: "SIGKILL",
    env: { HOME: dir, XDG_RUNTIME_DIR: dir, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen",
      QS_DISABLE_FILE_WATCHER: "1", PATH: "/usr/bin", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
  })
  let log = ""
  function output(data) {
    log += data
    onLog(log)
  }
  proc.stderr.on("data", output)
  proc.stdout.on("data", output)
  const [code] = await once(proc, "close")
  assert.equal(code, 0, log)
  return log
}

describe("live settings", { ...options, concurrency: 6 }, () => {
test("Quickshell coalesces edits and keeps the last good settings until the file is fixed", async t => {
  const { dir, file } = fixture(t)
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    id: config
    onFailed: {
      if (!revision && value.iconSize === 45 && value.opacity === 87) console.log("SD_RETAINED")
    }
    onValueChanged: {
      if (value.iconSize === 52 && value.label === "Łódź") {
        console.log("SD_RECOVERED")
        Qt.quit()
      }
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 20
    onTriggered: {
      if (config.revision !== "missing") return
      stop()
      for (let size = 25; size <= 45; size++) config.change({ iconSize: size })
      config.change({ opacity: 87 }, function() { console.log("SD_SAVED") })
    }
  }
}
`)
  let saved = "", stage = 0
  const log = await run(dir, log => {
    if (stage === 0 && log.includes("SD_SAVED")) {
      stage++
      saved = readFileSync(file, "utf8")
      writeFileSync(file, "{")
    } else if (stage === 1 && log.includes("SD_RETAINED")) {
      stage++
      writeFileSync(file, '{"iconSize":52,"label":"Łódź"}')
    }
  })
  assert.match(log, /SD_RECOVERED/)
  assert.deepEqual(JSON.parse(saved), { iconSize: 45, opacity: 87 })
})

test("callbacks belong to the successful batch, including two saves queued during a write", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    id: config
    property int step: 0
    onFailed: {
      if (step === 1) {
        console.log("SD_REJECTED", saved.iconSize)
        step = 2
      }
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 20
    onTriggered: {
      if (!config.revision) return
      if (config.step === 0) {
        config.step = 1
        config.change({ iconSize: 41 }, data => console.log("SD_FIRST", data.iconSize, config.value.iconSize))
        config.change({ opacity: 85 }, data => console.log("SD_SECOND", data.opacity))
        config.pump()
        config.change({ iconSize: 54 }, () => console.log("SD_BAD"))
        config.change({ folders: false }, () => console.log("SD_BAD"))
      } else if (config.step === 2) {
        stop()
        config.change({ iconSize: 50 }, data => {
          console.log("SD_LAST", data.iconSize)
          Qt.quit()
        })
      }
    }
  }
}
`)
  const log = await run(dir)
  assert.deepEqual(log.match(/SD_[A-Z]+[0-9 ]*/g)?.map(s => s.trim()), [
    "SD_FIRST 41 54", "SD_SECOND 85", "SD_REJECTED 41", "SD_LAST 50"
  ], log)
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), { iconSize: 50, opacity: 85 })
})

test("busy reads retry without a file event and a replacement during a failed read is retained", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(file, "{")
  const script = join(dir, "scripts/state.py")
  // The fake first reports a busy lock. On retry it sees a broken file, but
  // a valid replacement reaches the watcher before that failure is delivered.
  writeFileSync(script, `import os, time
from pathlib import Path
path = Path.home() / ".config/omarchy/spacedock.json"
busy = path.with_name("busy")
if not busy.exists():
    busy.touch()
    raise SystemExit(75)
if path.read_text() == "{":
    path.write_text('{"iconSize":55}')
    time.sleep(0.35)
    raise SystemExit(1)
` + readFileSync(script, "utf8"))
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    id: config
    onValueChanged: {
      if (revision && value.iconSize === 55) {
        console.log("SD_RELOADED")
        Qt.quit()
      }
    }
  }
}
`)
  const log = await run(dir)
  assert.match(log, /SD_RELOADED/, log)
})

test("startup shows a read-only dock while interrupted layouts recover without another move", options, async t => {
  const { dir, file } = fixture(t)
  const layouts = join(dir, ".local/state/omarchy/workspace-layouts")
  mkdirSync(layouts, { recursive: true })
  writeFileSync(join(layouts, "1.lua"), 'o.workspace_mode({ workspace = "1", mode = "scrolling" })\n')
  writeFileSync(file, '{"iconSize":44,"pins":{"1":["foot"]}}')
  const helper = join(dir, "scripts/state.py")
  // Interrupt a prior worker after installing the layouts. The fake
  // compositor will accept a mode refresh only once the dock is visible.
  const script = readFileSync(helper, "utf8").replace(/def dispatch\(lua\):[^]*?\ndef stage\(/, `import contextlib, os
from pathlib import Path
folder = Path.home() / ".config/omarchy"
calls = Path.home() / "calls"

def dispatch(lua):
    ready, = folder.glob("*.ready")
    sync = lua.endswith(",true)")
    with calls.open("a") as out:
        print("sync" if sync else "move", file=out)
    if not sync:
        raise SystemExit(19)
    if (Path.home() / "resume").exists():
        ready.rename(ready.with_suffix(".ok"))

def stage(`).replace("        result = process(json.loads(line))", `        if not calls.exists():
            with contextlib.suppress(SystemExit):
                process(dict(op="move", moveId="abc", ids=[1, 2], revision=process(dict(op="read"))["revision"],
                             changes=dict(pins={"2": ["foot"]})))
        result = process(json.loads(line))`)
  assert.doesNotMatch(script, /\/usr\/bin\/hyprctl/)
  writeFileSync(helper, script)
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    onLoadedChanged: if (loaded)
      console.log("SD_READY", retries, !!revision, change({iconSize: 55}), move([1, 2], null))
    onMoveFinished: console.log("SD_UNEXPECTED_MOVE")
    onValueChanged: if (revision && value.iconSize === 44 && !value.opacity)
      change({opacity: 75}, () => Qt.quit())
  }
}`)
  const folder = join(dir, ".config/omarchy")
  const journal = join(folder, ".spacedock-pending")
  let pending
  const log = await run(dir, output => {
    if (pending || !output.includes("SD_READY")) return
    pending = JSON.parse(readFileSync(journal, "utf8"))
    writeFileSync(join(dir, "resume"), "")
  })
  assert.deepEqual(log.match(/SD_[^\n]*/g), ["SD_READY 4 false false false"], log)
  assert.equal(pending.moveId, "abc")
  assert.equal(pending.moved, false)
  assert.equal(existsSync(journal), false)
  assert.deepEqual(JSON.parse(readFileSync(join(folder, ".spacedock-moves"), "utf8")), { abc: [[1, 2], false] })
  assert.match(readFileSync(join(dir, "calls"), "utf8"), /^move\n(sync\n){5,}$/)
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), {iconSize: 44, pins: {"1": ["foot"]}, opacity: 75})
})

test("an unreadable save pauses edits until a repaired file settles the receipt", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(file, '{"iconSize":44}')
  const helper = join(dir, "scripts/state.py")
  writeFileSync(helper, readFileSync(helper, "utf8").replace("        result = process(json.loads(line))", `
        from pathlib import Path
        request = json.loads(line)
        assert request["op"] in ("read", "save")
        if request["op"] == "save" and "iconSize" in request["changes"]:
            (Path.home() / ".config/omarchy/spacedock.json").write_text("{")
        result = process(request)`))
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    onLoadedChanged: if (loaded) change({iconSize: 55}, () => console.log("SD_WRONG_RECEIPT"))
    onValueChanged: if (confirming && value.iconSize === 44)
      console.log("SD_PAUSED", retries, change({opacity: 80}), move([1, 2], null))
    onFailed: {
      console.log("SD_FAILED", !!confirming, value.iconSize)
      if (!confirming) change({blur: true}, () => Qt.quit())
    }
  }
}`)
  let repaired = false
  const log = await run(dir, output => {
    if (repaired || !output.includes("SD_PAUSED")) return
    repaired = true
    writeFileSync(file, '{"iconSize":48}')
  })
  assert.deepEqual(log.match(/SD_[^\n]*/g), ["SD_PAUSED 4 false false", "SD_FAILED false 48"], log)
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), {iconSize: 48, blur: true})
})

test("late workspace confirmation unlocks writes and completes the move just once", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(file, '{"pins":{"1":["foot"]}}')
  const helper = join(dir, "scripts/state.py")
  // The fake compositor claims the ticket immediately. Only the ticket,
  // not the watched configuration, changes once the move finishes.
  writeFileSync(helper, readFileSync(helper, "utf8").replace(/def dispatch\(lua\):[^]*?\ndef stage\(/, `from pathlib import Path
def dispatch(lua):
    ready, = (Path.home() / ".config/omarchy").glob("*.ready")
    ready.rename(ready.with_suffix(".running"))

def stage(`))
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    id: config
    onAwaitingChanged: if (awaiting) console.log("CLAIMED")
    onMoveFinished: function(ok) {
      console.log("SD_OUTCOME", ok)
      if (ok && value.pins["2"][0] === "foot")
        change({opacity: 70}, () => Qt.quit())
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 20
    onTriggered: {
      if (!config.loaded) return
      stop()
      config.move([1, 2], {"2": ["foot"]})
    }
  }
}`)
  const folder = join(dir, ".config/omarchy")
  let timer
  t.after(() => clearTimeout(timer))
  const log = await run(dir, output => {
    if (timer || !output.includes("CLAIMED")) return
    timer = setTimeout(() => {
      const ticket = readdirSync(folder).find(name => name.endsWith(".running"))
      if (ticket) renameSync(join(folder, ticket), join(folder, ticket.replace(".running", ".ok")))
    }, 2550)
  })
  assert.deepEqual(log.match(/SD_OUTCOME \w+/g), ["SD_OUTCOME true"], log)
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), {pins: {"2": ["foot"]}, opacity: 70})
})

// Complete the compositor claim in the fixture, keeping the real worker,
// journal, file watcher and read retries. Only the first reply is lost.
for (const scenario of ["lost_move_reply", "lost_poll_reply", "prior_reader", "other_ticket", "invalid_default", "independent_edit"]) {
  test(`workspace confirmation with ${scenario}`, options, async t => {
    const { dir, file } = fixture(t)
    const layouts = join(dir, ".local/state/omarchy/workspace-layouts")
    mkdirSync(layouts, { recursive: true })
    const noPins = scenario === "independent_edit"
    const foreign = scenario === "other_ticket"
    writeFileSync(file, noPins ? '{"opacity":50}' : '{"pins":{"1":["foot"]}}')
    const helper = join(dir, "scripts/state.py")
    const script = readFileSync(helper, "utf8").replace(/def dispatch\(lua\):[^]*?\ndef stage\(/, `import os
from pathlib import Path
scenario = "${scenario}"
folder = Path.home() / ".config/omarchy"
default = Path.home() / ".local/state/omarchy/workspace-layouts/default.lua"

def dispatch(lua):
    ready, = folder.glob("*.ready")
    sync = ready.name.endswith(".sync.ready")
    with (Path.home() / "calls").open("a") as out:
        print("sync" if sync else "move", file=out)
    delayed = scenario in ("lost_poll_reply", "prior_reader", "other_ticket")
    ready.rename(ready.with_suffix(".running" if delayed else ".ok"))
    if scenario == "invalid_default" and not sync:
        default.write_text("invalid")
    if scenario == "independent_edit":
        (folder / CONFIG).write_text('{"opacity":75}')

def stage(`).replace("        result = process(json.loads(line))", `        request = json.loads(line)
        if scenario == "other_ticket" and request["op"] == "move":
            try:
                process(dict(request, moveId="abc", ids=[1, 3], changes={"pins": {"3": ["foot"]}}))
            except PendingMove:
                pass
        first = not (folder / "polled").exists()
        if request.get("ticket"):
            (folder / "polled").touch()
            for running in folder.glob("*.running"):
                running.rename(running.with_suffix(".ok"))
            if scenario == "prior_reader":
                process({"op": "read"})
            if scenario == "invalid_default" and not first:
                default.write_text('o.workspace_mode({ default = "dwindle" })')
        result = process(request)
        if scenario == "lost_move_reply" and request["op"] == "move":
            os._exit(19)
        if scenario == "lost_poll_reply" and request.get("ticket") and first:
            os._exit(19)`)
    assert.doesNotMatch(script, /\/usr\/bin\/hyprctl/)
    writeFileSync(helper, script)
    writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    onLoadedChanged: if (loaded) move([1, 2], ${noPins ? "null" : '{"2":["foot"]}'})
    onRequestChanged: if (request && request.ticket) console.log("SD_POLL", request.ticket)
    onMoveFinished: function(ok) {
      console.log("SD_OUTCOME", ok, JSON.stringify(value))
      change({iconSize: 43}, () => Qt.quit())
    }
  }
}`)
    const log = await run(dir)
    const expected = noPins ? { opacity: 75 } : { pins: { [foreign ? 3 : 2]: ["foot"] } }
    const polls = log.match(/SD_POLL [a-f0-9-]+/g) || []
    assert.equal(polls.length, noPins ? 0 : ["lost_poll_reply", "invalid_default"].includes(scenario) ? 2 : 1, log)
    assert.ok(new Set(polls).size <= 1, log)
    assert.deepEqual(log.match(/SD_OUTCOME [^\n]*/g), [`SD_OUTCOME ${!foreign} ${JSON.stringify(expected)}`], log)
    assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), { ...expected, iconSize: 43 })
    assert.equal(existsSync(join(dir, ".config/omarchy/.spacedock-pending")), false)
    assert.equal(readFileSync(join(dir, "calls"), "utf8"), scenario === "invalid_default" ? "move\nsync\n" : "move\n")
  })
}

test("a missing worker finishes startup read-only after bounded retries and can recover", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(file, '{"iconSize":48}')
  const store = join(dir, "ConfigStore.qml")
  writeFileSync(store, readFileSync(store, "utf8").replace('"/usr/bin/timeout"',
    'Quickshell.env("HOME") + "/missing-worker"'))
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
ShellRoot {
  ConfigStore {
    id: config
    property int attempts: 0
    onRequestChanged: if (request) attempts++
    onLoadedChanged: {
      if (loaded && !revision && !request && !change({ iconSize: 41 }))
        console.log("SD_READ_ONLY", attempts)
    }
    onValueChanged: {
      if (revision && value.iconSize === 53) {
        console.log("SD_RECOVERED", attempts)
        Qt.quit()
      }
    }
  }
}`)
  let restored = false
  const log = await run(dir, output => {
    if (restored || !output.includes("SD_READ_ONLY")) return
    restored = true
    symlinkSync("/usr/bin/timeout", join(dir, "missing-worker"))
    writeFileSync(file, '{"iconSize":53}')
  })
  assert.deepEqual(log.match(/SD_[A-Z_]+ \d+/g), ["SD_READ_ONLY 4", "SD_RECOVERED 5"], log)
})
})
