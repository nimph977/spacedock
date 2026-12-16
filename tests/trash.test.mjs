import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { execFile, execFileSync, spawnSync } from "node:child_process"
import { existsSync, readFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync, statSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)

// Exercise real desktop entry expansion, without launching a file manager or
// touching the user's MIME associations or Trash.
describe("trash", { concurrency: true }, () => {
test("Trash follows the directory handler on every click and preserves Folio Restore", async t => {
  const python = "/usr/bin/python3"
  if (spawnSync(python, ["-c", "from gi.repository import Gio, GioUnix"]).status !== 0)
    return t.skip("requires python-gobject")

  const home = mkdtempSync(join(tmpdir(), "spacedock-trash-"))
  t.after(() => rmSync(home, { recursive: true, force: true }))
  const data = join(home, "user data")
  const apps = join(data, "applications")
  mkdirSync(apps, { recursive: true })
  const env = {
    PATH: "/usr/bin", HOME: home, XDG_DATA_HOME: data, XDG_CONFIG_HOME: home,
    XDG_CONFIG_DIRS: home, XDG_DATA_DIRS: home, XDG_CACHE_HOME: home,
    DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(home, "no-bus"), GIO_USE_VFS: "local"
  }
  const log = join(home, "launch.log")
  const recorder = join(home, "record.sh")
  writeFileSync(recorder, [
    "#!/bin/sh",
    'out=$(readlink /proc/$$/fd/1 2>/dev/null || true)',
    'err=$(readlink /proc/$$/fd/2 2>/dev/null || true)',
    'printf "%s\\t%s\\t%s\\t%s\\n" "$out" "$err" "$1" "$2" > "' + log + '"'
  ].join("\n"), { mode: 0o700 })
  for (const [id, field] of [["local", "%f"], ["uri", "%U"], ["folio", "%U"]]) {
    writeFileSync(join(apps, id + ".desktop"), [
      "[Desktop Entry]", "Type=Application", "Name=" + id,
      "Exec=" + recorder + " " + id + " " + field, "MimeType=inode/directory;", ""
    ].join("\n"))
  }
  function launch(id, ...args) {
    rmSync(log, { force: true })
    writeFileSync(join(home, "mimeapps.list"), "[Default Applications]\ninode/directory=" + id + ".desktop\n")
    const out = execFileSync(python, ["scripts/open-trash.py", ...args], {
      cwd: new URL("..", import.meta.url), env, timeout: 5000, encoding: "utf8"
    })
    assert.equal(out, "")
    for (let i = 0; i < 100 && !existsSync(log); i++) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 10)
    const [fd1, fd2, app, target] = readFileSync(log, "utf8").trim().split("\t")
    assert.equal(fd1, "/dev/null")
    assert.equal(fd2, "/dev/null")
    return app + " " + target
  }
  const files = join(data, "Trash", "files")
  assert.equal(launch("local"), "local " + files)
  assert.equal(statSync(files).mode & 0o777, 0o700)
  assert.equal(launch("uri"), "uri trash:///")
  assert.equal(launch("folio"), "folio " + files)
  assert.equal(launch("local", "--restore"), "folio " + files)
  rmSync(join(apps, "folio.desktop"))
  const missing = spawnSync(python, ["scripts/open-trash.py", "--restore"], {
    cwd: new URL("..", import.meta.url), env, timeout: 5000, encoding: "utf8"
  })
  assert.equal(missing.status, 3)
  assert.equal(missing.stderr, "")

  rmSync(files, { recursive: true })
  writeFileSync(files, "unavailable")
  const failed = spawnSync(python, ["scripts/open-trash.py"], {
    cwd: new URL("..", import.meta.url), env, timeout: 5000, encoding: "utf8"
  })
  assert.equal(failed.status, 1)
  assert.equal(failed.stderr, "")
})

test("Trash snapshots bind to specific items and interrupted claims recover without overwriting", async t => {
  const python = "/usr/bin/python3"
  if (spawnSync(python, ["-c", "from gi.repository import Gio"]).status !== 0)
    return t.skip("requires python-gobject")
  const dir = mkdtempSync(join(tmpdir(), "spacedock-trash-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  await execFileAsync(python, ["-I", "-B", "tests/trash_test.py"], {
    cwd: new URL("..", import.meta.url), timeout: 10000,
    env: { HOME: dir, TMPDIR: dir, XDG_DATA_HOME: dir, GIO_USE_VFS: "local",
      DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
  })
})

test("Trash delays confirmation, closes stale menus, recovers and reports partial deletion", async t => {
  if (!existsSync("/usr/bin/quickshell")) return t.skip("requires Quickshell")
  const dir = mkdtempSync(join(tmpdir(), "spacedock-trash-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8")
  const write = (path, data) => writeFileSync(join(dir, path), data, { mode: 0o700 })
  mkdirSync(join(dir, "scripts"))
  mkdirSync(join(dir, "mocks"))
  write("mocks/qmldir", "singleton I18n 1.0 I18n.qml\nsingleton Style 1.0 Style.qml\n")
  write("mocks/I18n.qml", "pragma Singleton\nimport QtQuick\nQtObject { function formatNumber(n) { return String(n) } }")
  write("mocks/Style.qml", `pragma Singleton
import QtQuick
QtObject { property var spacing: ({ md: 4 }); property int cornerRadius: 4; property color hoverFill: "gray" }`)
  write("SmoothIcon.qml", "import QtQuick\nItem { property string source }")
  write("Model.js", read("Model.js"))
  write("TrashIcon.qml", read("TrashIcon.qml").replaceAll("import qs.Commons", 'import "mocks"'))
  let trashSrc = read("Trash.qml").replaceAll("import qs.Commons", 'import "mocks"').replace("function helper(action, seconds) {",
    'function helper(action, seconds) { if (dock.failStart) return ["/nonexistent/worker"]')
  assert.ok(trashSrc.includes("property Timer startup: Timer {\n      interval: 2000"))
  assert.ok(trashSrc.includes("id: refresh\n    interval: 180"))
  trashSrc = trashSrc
    .replace("property Timer startup: Timer {\n      interval: 2000", "property Timer startup: Timer {\n      interval: 250")
    .replace("id: refresh\n    interval: 180", "id: refresh\n    interval: 40")
  write("Trash.qml", trashSrc)
  write("shell.qml", read("tests/trash-shell.qml"))
  // These are the only executables on PATH. No system bus, input or file manager.
  write("stdbuf", '#!/bin/sh\nshift\nexec "$@"\n')
  write("gio", `#!/bin/sh
if [ "$1" = monitor ]; then
  while [ -d "$HOME" ] && [ ! -e "$HOME/changed" ]; do /usr/bin/sleep .02; done
  echo changed
  while [ -d "$HOME" ] && [ ! -e "$HOME/scanning" ]; do /usr/bin/sleep .02; done
  echo changed
  exec /usr/bin/sleep 15
fi
count=1
if [ -e "$HOME/retry" ]; then
  read -r retry < "$HOME/retry"
  if [ "$retry" != 2 ]; then count=0; fi
fi
echo "trash::item-count: $count"
`)
  write("change", '#!/bin/sh\n: > "$HOME/changed"\n')
  write("omarchy-notification-send", '#!/bin/sh\necho "$1" >> "$HOME/log"\n')
  write("scripts/open-trash.py", "raise SystemExit(3)")
  write("scripts/trash.py", `import os, sys
action = sys.argv[1]
if action == "recover":
    with open(os.environ["HOME"] + "/log", "a") as out:
        print("recover", file=out)
    from pathlib import Path
    retry = Path.home() / "retry"
    if retry.exists():
        retry.write_text(str(int(retry.read_text()) + 1))
        if int(retry.read_text()) <= 2:
            raise SystemExit(2)
elif action == "snapshot":
    from pathlib import Path
    from time import sleep
    home = Path.home()
    if not (home / "failed").exists():
        (home / "failed").touch()
        raise SystemExit(1)
    if (home / "changed").exists() and not (home / "scanning").exists():
        (home / "scanning").touch()
        sleep(.15)
        print("b" * 64)
    else:
        print("a" * 64)
else:
    with open(os.environ["HOME"] + "/log", "a") as out:
        print(action, sys.argv[2:], sys.stdin.readline().strip(), file=out)
    if action == "empty":
        from pathlib import Path
        marker = Path.home() / "attempt"
        attempt = int(marker.read_text()) + 1 if marker.exists() else 1
        marker.write_text(str(attempt))
        if attempt == 2:
            raise SystemExit(2)
        if attempt == 3:
            print(1, 4)
            raise SystemExit(137)
        if attempt == 4:
            raise SystemExit(124)
        if attempt == 5:
            (Path.home() / "retry").write_text("0")
            raise SystemExit(2)
        print(1, 3)
        print(2, 3)
        raise SystemExit(3)
`)
  let status = 0, stdout = "", stderr = ""
  try {
    ({ stdout, stderr } = await execFileAsync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
      cwd: dir, timeout: 12000, killSignal: "SIGKILL", encoding: "utf8",
      env: { HOME: dir, XDG_RUNTIME_DIR: dir, LANG: "C.UTF-8", QT_QPA_PLATFORM: "offscreen",
        QS_DISABLE_FILE_WATCHER: "1", PATH: dir, DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus") }
    }))
  } catch (err) {
    status = err.code ?? 1
    stdout = err.stdout ?? ""
    stderr = err.stderr ?? ""
  }
  const log = stdout + stderr
  assert.equal(status, 0, log)
  assert.match(log, /SD_DONE/, log)
  assert.doesNotMatch(log, /SD_FAIL|TypeError|ReferenceError|Unable to assign/, log)
  assert.deepEqual(readFileSync(join(dir, "log"), "utf8").trim().split("\n").sort(), [
    ...Array(5).fill("empty ['1'] " + "a".repeat(64)), 'move [] ["/fake"]', ...Array(8).fill("recover"),
    "trash.changed", "trash.changed", "trash.folioMissing", "trash.interrupted", "trash.interruptedAfter 1 4",
    "trash.moveFailed", "trash.partial 2 3", "trash.recoveryFailed"
  ])
})
})
