import { test } from "node:test"
import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { copyFileSync, readdirSync, renameSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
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

test("Quickshell coalesces edits and keeps the last good settings until the file is fixed", options, async t => {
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

test("late workspace confirmation unlocks writes and completes the move just once", options, async t => {
  const { dir, file } = fixture(t)
  writeFileSync(file, '{"pins":{"1":["foot"]}}')
  const helper = join(dir, "scripts/state.py")
  // The fake compositor claims the ticket immediately. Only the ticket,
  // not the watched configuration, changes once the move finishes.
  writeFileSync(helper, readFileSync(helper, "utf8").replace(/def dispatch\(lua\):[^]*?\ndef stage\(/, `def dispatch(lua):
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
