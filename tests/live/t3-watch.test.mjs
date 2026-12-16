import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { execFile } from "node:child_process"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { promisify } from "node:util"

const options = { skip: !["quickshell", "inotifywait"].every(name => existsSync("/usr/bin/" + name))
  && "requires Quickshell and inotifywait" }

// Keep the writer connected throughout. Closing a read-only connection can
// otherwise create a new WAL, obscuring the distinction between close and write.
describe("T3 watcher", { ...options, concurrency: true }, () => {
for (const mode of ["wal", "delete"]) {
  test("T3 watcher stays quiet between SQLite writes in " + mode + " mode", async t => {
    const { DatabaseSync } = await import("node:sqlite")
    const dir = mkdtempSync(join(tmpdir(), "sd-t3-"))
    const data = join(dir, "userdata")
    mkdirSync(data)
    const db = new DatabaseSync(join(data, "statev2.sqlite"))
    t.after(() => { db.close(); rmSync(dir, { recursive: true, force: true }) })
    db.exec(`PRAGMA journal_mode=${mode};
      CREATE TABLE orchestration_v2_projection_threads (thread_id, title, payload_json, updated_at, archived_at, deleted_at);
      CREATE TABLE orchestration_v2_projection_runs (run_id, thread_id, status, completed_at, ordinal);
      CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id, status, kind);
      INSERT INTO orchestration_v2_projection_threads VALUES ('test', 'before', '{}', 1, NULL, NULL);`)
    assert.equal(db.prepare("PRAGMA journal_mode").get().journal_mode, mode)

    const source = file => new URL("../../" + file, import.meta.url)
    for (const file of ["Model.js", "LatestProcess.qml", "scripts/agents.py"])
      copyFileSync(source(file), join(dir, file.split("/").pop()))
    const src = readFileSync(source("Spacedock.qml"), "utf8")
    const watch = src.slice(src.indexOf("  // T3 Code: event-driven"), src.indexOf("  // Scan on changes to window"))
    writeFileSync(join(dir, "shell.qml"), `import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model
ShellRoot {
  id: root
  property var config: ({ agentStatus: true })
  property bool displayAwake: true
  property bool hasT3Window: true
  property string _lastT3Json: ""
  property var t3Scan: null
  property var agentCommand: ["/usr/bin/python3", "-I", "-S", "agents.py"]
  property string t3Dir: Quickshell.env("T3CODE_HOME") + "/userdata"
  ${watch}
  Component.onCompleted: t3Read.restart()
  Connections {
    target: t3ScanProc
    function onDone(ok) {
      console.log("SD_READ", ok ? JSON.parse(t3Data.text)[0].title : "error")
      if (!quiet.running) quiet.start()
    }
  }
  Timer {
    id: quiet
    interval: 1100
    onTriggered: {
      if (!root.t3WatchOk) Qt.quit()
      else if (root.t3Scan[0].title === "before") console.log("SD_WRITE")
      else Qt.quit()
    }
  }
}`)
    const run = promisify(execFile)("/usr/bin/quickshell", ["--no-color", "-p", dir], {
      cwd: dir, timeout: 8000, killSignal: "SIGKILL",
      env: { HOME: dir, T3CODE_HOME: dir, XDG_RUNTIME_DIR: dir, LANG: "C.UTF-8", PATH: "/usr/bin",
        QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software", QS_DISABLE_FILE_WATCHER: "1",
        DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
    })
    let log = "", written = false
    for (const stream of [run.child.stdout, run.child.stderr]) stream.on("data", data => {
      log += data
      if (!written && log.includes("SD_WRITE")) {
        written = true
        db.exec("UPDATE orchestration_v2_projection_threads SET title='after'")
      }
    })
    await run
    assert.deepEqual(log.match(/SD_READ \w+/g), ["SD_READ before", "SD_READ after"], log)
  })
}
})
