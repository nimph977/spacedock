import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { execFile } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)

describe("agents", { concurrency: true }, () => {
test("the agent scanner reads only bounded, relevant data", async () => {
  await execFileAsync("python3", ["-B", "-S", "tests/agents_test.py"], {
    cwd: new URL("..", import.meta.url), timeout: 10000
  })
})

// Keep the real bindings, timers and LatestProcess queue. Every process,
// window, monitor and dispatched command is local to this offscreen fixture.
test("Qt Quick handles late agent replies, PID churn, DPMS and menu ownership", async t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-agents-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const read = file => readFileSync(new URL("../" + file, import.meta.url), "utf8")
  const write = (file, text) => writeFileSync(join(dir, file), text)
  mkdirSync(join(dir, "Quickshell/Io"), { recursive: true })
  write("Quickshell/Io/qmldir", "module Quickshell.Io\nProcess 1.0 Process.qml\nSplitParser 1.0 SplitParser.qml\nStdioCollector 1.0 StdioCollector.qml\n")
  write("Quickshell/Io/Process.qml", `import QtQuick
    Item {
      property bool running
      property var command
      property var stdout
      signal exited(int code, int status)
    }`)
  write("Quickshell/Io/SplitParser.qml", "import QtQuick\nItem { signal read(string name) }")
  write("Quickshell/Io/StdioCollector.qml", "import QtQuick\nItem { property string text }")
  for (const file of ["Model.js", "LatestProcess.qml"]) write(file, read(file))
  const src = read("Spacedock.qml")
  const awake = src.slice(src.indexOf("  readonly property bool displayAwake"), src.indexOf("  onDisplayAwakeChanged:"))
  const outputs = src.slice(src.indexOf("  // DPMS changes"), src.indexOf("  // An app dragged out of the grid"))
  let section = src.slice(src.indexOf("  // ---- agents "), src.indexOf("  // ---- actions "))
  for (const [pattern, replacement] of [
    ["id: t3WatchHealth\n    interval: 800", "id: t3WatchHealth\n    interval: 150"],
    ["id: t3Read\n    interval: 600", "id: t3Read\n    interval: 120"],
    ["id: procScanSoon\n    interval: 250", "id: procScanSoon\n    interval: 80"]
  ]) {
    assert.ok(section.includes(pattern), "missing " + pattern)
    section = section.replace(pattern, replacement)
  }
  const focus = src.indexOf("  function focusWindow(")
  write("AgentHost.qml", `import QtQuick
    import Quickshell.Io
    import "Model.js" as Model
    Item {
      id: root
      property var mappedWindows: []
      readonly property var windows: mappedWindows.filter(w => w.ws >= 1)
      property var attentionState: ({ requests: {} })
      property var config: ({ agentStatus: false, agentIcons: false })
      property var screens: [{ name: "A" }, { name: "B" }, { name: "FALLBACK" }]
      property var monitors: ({ values: [] })
      property var dockWindows: []
      property alias monitorTimer: monitorRefresh
      signal refreshMonitors()
      property var commands: []
      property var focused: []
      property int refreshes: 0
      function env(key) { return "" }
      function execDetached(cmd) { commands.push(cmd) }
      ${src.slice(focus, src.indexOf("\n  }", focus) + 4).replace("w.toplevel.activate()", "root.focused.push(w.address)")}
      function refreshToplevels() { refreshes++ }
      property alias proc: procScanProc
      property alias polling: procScanTimer
      property alias watch: t3Watch
      property alias t3: t3ScanProc
      property alias retry: t3Retry
      property alias alive: aliveProc
      property alias checking: aliveTimer
      property alias action: agentAction
      ${(awake + outputs + section).replaceAll(/\b(Quickshell|Hyprland)\./g, "root.")}
    }`)
  write("tst_agents.qml", read("tests/tst_agents.qml"))
  const runner = ["/usr/lib/qt6/bin/qmltestrunner", "/usr/lib64/qt6/bin/qmltestrunner"].find(existsSync) || "qmltestrunner6"
  let status = 0, stdout = "", stderr = ""
  try {
    ({ stdout, stderr } = await execFileAsync(runner, ["-o", "-,txt", "-input", dir, "-import", dir], {
      cwd: dir, timeout: 20000, encoding: "utf8",
      env: { PATH: process.env.PATH, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
        QML_DISABLE_DISK_CACHE: "1", HOME: dir, XDG_CACHE_HOME: dir, XDG_CONFIG_HOME: dir, XDG_RUNTIME_DIR: dir }
    }))
  } catch (err) {
    if (err.code === "ENOENT") return t.skip("requires Qt 6 qmltestrunner")
    status = err.code ?? 1
    stdout = err.stdout ?? ""
    stderr = err.stderr ?? ""
  }
  const log = stdout + stderr
  assert.equal(status, 0, log)
  assert.doesNotMatch(log, /QWARN|Binding loop|TypeError|ReferenceError|Unable to assign/, log)
})
})
