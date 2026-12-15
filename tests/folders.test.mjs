import { test } from "node:test"
import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { execFileSync, spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, symlinkSync, truncateSync,
  utimesSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { setTimeout as delay } from "node:timers/promises"
import { fileURLToPath } from "node:url"
import { crc32 } from "node:zlib"

const root = fileURLToPath(new URL("../", import.meta.url))
const model = { exports: {} }
new Function("module", readFileSync(join(root, "Model.js"), "utf8").replace(".pragma library", ""))(model)
const M = model.exports
const list = join(root, "scripts/list-folder.py")
const previews = join(root, "scripts/previews.py")
const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=", "base64")

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), "sd-f-"))
  t.after(() => rmSync(home, { recursive: true, force: true }))
  const dir = join(home, "folder # %\n test")
  const cache = join(home, "cache %")
  mkdirSync(dir)
  const env = { PATH: "/usr/bin", HOME: home, TMPDIR: home, XDG_CACHE_HOME: cache, LANG: "C.UTF-8" }
  const run = ([cmd, ...args]) => execFileSync(cmd, args, { env, cwd: home, timeout: 5000, encoding: "utf8" })
  function scan(sort = "added", limit = 120, path = dir) {
    const raw = run(M.listCommand(list, path, sort, limit))
    assert.ok(Buffer.byteLength(raw) <= 128 * 1024)
    return M.parseListing(raw, path, limit)
  }
  function preview(item, kind, look = true) {
    return run(M.previewCommand(previews, dir, [item.name, item.key, kind], look)).trim()
  }
  return { home, dir, cache, env, run, scan, preview }
}

test("worker handles newline names, hidden entries, subfolders, errors and empty folders", t => {
  const { dir, scan } = fixture(t)
  const name = "żółć\t\nf\t1\t2\t3\t4\tghost.jpg"
  writeFileSync(join(dir, name), "hello")
  writeFileSync(join(dir, ".secret"), "")
  const sub = join(dir, "dir\nnext")
  mkdirSync(sub)
  symlinkSync(sub, join(dir, "linked"))
  const result = scan("kind")
  assert.equal(result.count, 3)
  assert.equal(result.partial, false)
  assert.deepEqual(result.items.map(item => item.name), ["dir\nnext", "linked", name])
  assert.equal(result.items[1].dir, true)
  assert.equal(result.items[2].path, join(dir, name))
  assert.equal(result.items[2].size, 5)
  assert.deepEqual(scan("name", 120, sub), { count: 0, items: [], partial: false, failed: false })
  for (const bad of [join(dir, "missing"), join(dir, name)]) assert.equal(scan("name", 120, bad).failed, true)
  writeFileSync(Buffer.concat([Buffer.from(dir + "/invalid"), Buffer.of(255)]), "")
  assert.equal(scan().partial, true)
})

test("sort before limiting, with natural names, folder-first kinds and date tie breaks", t => {
  const { dir, scan } = fixture(t)
  mkdirSync(join(dir, "z"))
  for (let i = 160; i > 0; --i) {
    const path = join(dir, "file" + i + ".txt")
    writeFileSync(path, "")
    utimesSync(path, 100, i <= 2 ? 300 : i)
  }
  writeFileSync(join(dir, "y.PDF"), "")
  const stack = scan("name", 3)
  const popup = scan("name")
  assert.equal(stack.count, 162)
  assert.equal(stack.partial, false)
  assert.equal(stack.items.length, 3)
  assert.equal(popup.items.length, 120)
  assert.deepEqual(stack.items, popup.items.slice(0, 3))
  assert.equal(popup.items[119].name, "file120.txt")
  assert.deepEqual(scan("kind", 3).items.map(x => x.name), ["z", "y.PDF", "file1.txt"])
  assert.deepEqual(scan("modified").items.slice(2, 5).map(x => x.name), ["file1.txt", "file2.txt", "file160.txt"])
})

test("LC_COLLATE preserves Polish letters and numeric order, including date ties", t => {
  const { dir, env, scan } = fixture(t)
  env.LC_COLLATE = "pl_PL.UTF-8"
  if (spawnSync("python3", ["-BES", "-c", 'import locale; locale.setlocale(locale.LC_COLLATE, "")'], { env }).status)
    return t.skip("requires pl_PL.UTF-8")
  const names = ["Las", "Łódź", "Most", "zamek", "zapis2", "zapis10", "źrebak", "żaba"]
  for (const name of names.toReversed()) {
    const path = join(dir, name)
    writeFileSync(path, "")
    utimesSync(path, 123, 123)
  }
  for (const sort of ["name", "modified", "kind"])
    assert.deepEqual(scan(sort).items.map(e => e.name), names)
  assert.deepEqual(scan("name", 3).items.map(e => e.name), names.slice(0, 3))
  env.LC_COLLATE = "no_such_locale"
  assert.deepEqual(scan("name").items.map(e => e.name).filter(s => s.startsWith("zapis")), ["zapis2", "zapis10"])
})

test("added uses change time and created follows birth time, falling back to mtime", async t => {
  const { home, dir, scan } = fixture(t)
  const old = join(home, "moving")
  writeFileSync(old, "")
  await delay(25)
  const recent = join(dir, "new")
  writeFileSync(recent, "")
  utimesSync(recent, 1, 1)
  await delay(25)
  renameSync(old, join(dir, "old"))
  assert.equal(scan("added").items[0].name, "old")
  assert.equal(scan("modified").items[0].name, "old")
  assert.equal(scan("created").items[0].name, statSync(recent).birthtimeMs > 0 ? "new" : "old")
})

test("byte, entry and time budgets yield partial results, never half a JSON record", t => {
  const { dir, scan, run } = fixture(t)
  for (let i = 0; i < 120; ++i) writeFileSync(join(dir, "\x01".repeat(240) + i), "")
  const result = scan("name")
  assert.equal(result.count, 120)
  assert.equal(result.partial, true)
  assert.ok(result.items.length > 0 && result.items.length < 120)
  // Lower the soft limits in-process so these cases stay cheap on every test run.
  const limited = run(["python3", "-BES", "-c", [
    "import runpy, sys, json",
    "sys.path.insert(0,sys.argv[1])",
    "read = runpy.run_path(sys.argv[2])['listing']",
    "read.__globals__['MAX_SCAN'] = 7",
    "a = read(sys.argv[3], 'name', 3)",
    "read.__globals__['SCAN_SECONDS'] = 0",
    "b = read(sys.argv[3], 'name', 3)",
    "print(json.dumps([a,b]))"
  ].join("\n"), join(root, "scripts"), list, dir])
  const [a, b] = JSON.parse(limited)
  assert.deepEqual([a.count, a.items.length, a.partial, b.count, b.partial, b.failed], [7, 3, true, 0, true, false])
})

function withMetadata(fields) {
  const chunks = Object.entries(fields).map(([k, v]) => {
    const body = Buffer.from("tEXt" + k + "\0" + v)
    const length = Buffer.alloc(4), crc = Buffer.alloc(4)
    length.writeUInt32BE(body.length - 4)
    crc.writeUInt32BE(crc32(body))
    return Buffer.concat([length, body, crc])
  })
  return Buffer.concat([png.subarray(0, 33), ...chunks, png.subarray(33)])
}

test("freedesktop thumbnails require matching URI, mtime and size, with a fallback across tiers", t => {
  const { dir, cache, scan } = fixture(t)
  const file = join(dir, "test\n#.jpg")
  writeFileSync(file, "data")
  const uri = M.fileUrl(file)
  const key = createHash("md5").update(uri).digest("hex") + ".png"
  const fields = { "Thumb::URI": uri, "Thumb::MTime": Math.floor(statSync(file).mtimeMs / 1000), "Thumb::Size": 4 }
  function save(size, metadata) {
    const path = join(cache, "thumbnails", size)
    mkdirSync(path, { recursive: true })
    writeFileSync(join(path, key), withMetadata(metadata))
  }
  for (const bad of [{ "Thumb::URI": uri + "z" }, { "Thumb::MTime": 0 }, { "Thumb::Size": 0 }]) {
    save("large", { ...fields, ...bad })
    assert.equal(scan().items[0].thumb, undefined)
  }
  save("normal", fields)
  assert.equal(scan().items[0].thumb, "normal/" + key)
  save("large", fields)
  const item = scan().items[0]
  assert.equal(item.thumb, "large/" + key)
  assert.equal(M.thumbKind(item), "")
  writeFileSync(file, "replacement")
  const updated = { ...fields, "Thumb::MTime": Math.floor(statSync(file).mtimeMs / 1000), "Thumb::Size": 11 }
  save("normal", updated)
  save("large", updated)
  const next = scan().items[0]
  assert.equal(next.thumb, item.thumb)
  assert.notEqual(item.key, next.key)
  utimesSync(join(cache, "thumbnails/large", key), 1, 1)
  assert.equal(scan().items[0].thumb, "normal/" + key)
})

test("previews reject replaced files, symlinks, pipes, oversized and binary input", t => {
  const { dir, scan, preview, run } = fixture(t)
  const file = join(dir, "file\n.txt")
  writeFileSync(file, "<img src='no'>" + "x".repeat(50000))
  const item = scan().items[0]
  const text = JSON.parse(preview(item, "text")).text
  assert.ok(text.startsWith("<img src='no'>"))
  assert.equal(text.length, 32768)
  writeFileSync(file, "a\0b")
  assert.equal(preview(scan().items[0], "text"), "")
  writeFileSync(file, "replacement")
  assert.equal(preview(item, "text"), "stale")
  truncateSync(file, 33 * 1024 ** 2)
  assert.equal(preview(scan().items[0], "image", false), "")
  rmSync(file)
  run(["mkfifo", file])
  symlinkSync(file, join(dir, "linked.txt"))
  for (const e of scan().items) assert.equal(e.key, undefined)
  assert.equal(preview(item, "text"), "stale")
})

test("thumbnail and Quick Look render to separate, bounded PNGs through a file descriptor", t => {
  const { dir, cache, scan, preview, env } = fixture(t)
  if (spawnSync("vipsthumbnail", ["--help"], { env }).status !== 0) return t.skip("requires vipsthumbnail")
  writeFileSync(join(dir, "--name #\n[page=4].png"), png)
  const item = scan().items[0]
  for (const look of [false, true]) {
    assert.equal(preview(item, "image", look), item.key)
    const path = join(cache, "spacedock/thumbs", (look ? "look-" : "") + item.key + ".png")
    const data = readFileSync(path)
    assert.deepEqual(data.subarray(0, 8), png.subarray(0, 8))
    assert.ok(data.readUInt32BE(16) <= (look ? 1024 : 256))
    assert.equal(statSync(path).mode & 0o077, 0)
  }
  assert.equal(scan().items[0].thumb, "local")
})

test("replacing or rewriting a source during decoding never publishes the old thumbnail or Quick Look", t => {
  const { home, dir, cache, scan, preview, env } = fixture(t)
  env.PATH = home + ":" + env.PATH
  env.INPUT = join(dir, "test.png")
  writeFileSync(env.INPUT, png)
  writeFileSync(join(home, "vipsthumbnail"), `#!/usr/bin/python3 -BES
import os, sys
from pathlib import Path
data = Path(sys.argv[1]).read_bytes()
Path(sys.argv[-1].removesuffix("[strip]")).write_bytes(data)
source = Path(os.environ["INPUT"])
if os.environ["MODE"] == "swap":
    tmp = source.with_suffix(".tmp")
    tmp.write_bytes(data)
    tmp.replace(source)
elif os.environ["MODE"] == "rewrite":
    source.write_bytes(data + b"x")
`, { mode: 0o700 })
  for (const look of [false, true]) {
    for (const mode of ["swap", "rewrite"]) {
      env.MODE = mode
      const old = scan().items[0]
      assert.equal(preview(old, "image", look), "stale")
      const base = join(cache, "spacedock/thumbs", (look ? "look-" : "") + old.key)
      assert.equal(existsSync(base + ".png") || existsSync(base + ".fail"), false)
      assert.notEqual(scan().items[0].key, old.key)
    }
    env.MODE = "stable"
    const current = scan().items[0]
    assert.equal(preview(current, "image", look), current.key)
  }
})

function offscreen(t, { home, env }, source) {
  symlinkSync(join(root, "LatestProcess.qml"), join(home, "LatestProcess.qml"))
  writeFileSync(join(home, "shell.qml"), source)
  const result = spawnSync("qs", ["--no-color", "-p", home], {
    env: { ...env, XDG_RUNTIME_DIR: home, QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
      DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(home, "no-bus"), QS_DISABLE_FILE_WATCHER: "1" },
    cwd: home, timeout: 6000, killSignal: "SIGKILL", encoding: "utf8"
  })
  if (result.error?.code === "ENOENT") return t.skip("requires Quickshell")
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.doesNotMatch(log, /(?:WARN|ERROR).*\.qml[\[: ]|(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/, log)
  return log
}

test("Qt reloads a desktop thumbnail at the same path when the entry key changes", t => {
  const fx = fixture(t)
  const { home, cache } = fx
  for (const file of ["Model.js", "FileThumb.qml"]) symlinkSync(join(root, file), join(home, file))
  const thumbSource = readFileSync(join(root, "Spacedock.qml"), "utf8").match(/function thumbSource\(entry\) \{[\s\S]*?\n  \}/)[0]
  mkdirSync(join(cache, "thumbnails/normal"), { recursive: true })
  const path = join(cache, "thumbnails/normal/fixture.png")
  writeFileSync(path, "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAAAAADRSSBWAAAAC0lEQVR4nGNgYAAAAAMAAbitOmMAAAAASUVORK5CYII=", "base64")
  writeFileSync(path + ".new", "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAAAAAC86un7AAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC", "base64")
  const log = offscreen(t, fx, `import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model
ShellRoot {
  id: root
  property string cacheDir: Quickshell.env("XDG_CACHE_HOME")
  property int artRadius: 0
  ${thumbSource}
  FileThumb {
    id: thumb
    width: 128; height: 128
    dock: root
    entry: ({ thumb: "normal/fixture.png", key: "a".repeat(32) })
  }
  Process {
    id: swap
    onExited: thumb.entry = ({ thumb: "normal/fixture.png", key: "b".repeat(32) })
  }
  Timer {
    running: true; repeat: true; interval: 20
    property bool replaced: false
    onTriggered: {
      const image = thumb.children.find(child => child instanceof Image)
      if (image.status !== Image.Ready) return
      console.log("THUMB", image.paintedWidth, image.paintedHeight)
      if (!replaced) {
        replaced = true
        const path = root.cacheDir + "/thumbnails/normal/fixture.png"
        swap.exec(["mv", path + ".new", path])
      } else if (thumb.entry.key[0] === "b") Qt.quit()
    }
  }
}`)
  if (log) assert.match(log, /THUMB 128 64[\s\S]*THUMB 64 128/, log)
})

test("Quickshell drops cancelled output and executes only the latest queued request", t => {
  const log = offscreen(t, fixture(t), [
    "import QtQuick", "import Quickshell", "import Quickshell.Io",
    "ShellRoot {",
    "  LatestProcess {",
    "    id: job",
    '    Component.onCompleted: submit(["sh", "-c", "echo old; exec sleep 2"])',
    "    stdout: SplitParser {",
    "      onRead: function(s) {",
    '        if (s === "old") { job.submit(["echo", "unused"]); job.submit(["echo", "new"]) }',
    '        else console.log("read-" + s)',
    "      }",
    "    }",
    '    onDone: function(ok) { console.log("delivered-" + ok); Qt.quit() }',
    "  }",
    "}"
  ].join("\n"))
  if (!log) return
  assert.match(log, /read-new/)
  assert.match(log, /delivered-true/)
  assert.doesNotMatch(log, /read-unused|delivered-false/)
})

test("a failed start releases the queue and repeated refreshes keep one follow-up", t => {
  const log = offscreen(t, fixture(t), `import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
  LatestProcess {
    id: job
    property var results: []
    stdout: StdioCollector { id: out }
    Component.onCompleted: submit(["/missing-spacedock-test-worker"])
    onStarted: {
      if (command[0] !== "sh") return
      submit(["echo", "unused"], "folder")
      submit(["echo", "latest"], "folder")
    }
    onDone: function(ok) {
      results.push(ok ? out.text.trim() : "failed")
      if (results.length === 1) submit(["sh", "-c", "echo first; sleep 0.1"], "folder")
      else if (results.length === 3) { console.log("QUEUE " + results.join(",")); Qt.quit() }
    }
  }
}`)
  if (log) assert.match(log, /QUEUE failed,first,latest/)
})

test("a busy stack opens at full size and refreshes the current subfolder after stale Quick Look", t => {
  const fx = fixture(t)
  const { env, home, dir } = fx
  mkdirSync(join(dir, "sub"))
  writeFileSync(join(dir, "sub/note.txt"), "old")
  for (let i = 0; i < 30; i++) writeFileSync(join(dir, "file" + i), "")
  for (const file of ["Model.js", "FolderIcon.qml", "FolderListing.qml", "FolderPopup.qml",
    "QuickLook.qml", "FileThumb.qml", "SmoothIcon.qml"])
    writeFileSync(join(home, file), readFileSync(join(root, file)))
  mkdirSync(join(home, "Commons"))
  for (const [type, body] of Object.entries({
    Style: `property real fontScale: 1
      property int cornerRadius: 0
      property int normalBorderWidth: 1
      property color hoverFill: "gray"
      property var spacing: ({ xs:3, sm:4, md:6, lg:8 })`,
    Color: `property color accent: "blue"
      property var menu: ({background:"black", text:"white", border:"gray", selectedBackground:"gray", selectedText:"white"})
      property var popups: menu`,
    Util: "function alpha(c, a) { return c }"
  })) writeFileSync(join(home, "Commons", type + ".qml"), "pragma Singleton\nimport QtQuick\nQtObject { " + body + " }")

  mkdirSync(join(home, "scripts"))
  Object.assign(env, { FIXTURE: dir, LIST: list, READER: previews, WRAPPER: join(home, "reader.py") })
  writeFileSync(join(home, "scripts/list-folder.py"), `import os, runpy, sys, time
if sys.argv[1] == os.environ["FIXTURE"] and sys.argv[3] == "120":
    flag = os.path.join(os.environ["HOME"], "full-scan")
    if os.path.exists(flag):
        open(os.path.join(sys.argv[1], "new"), "a").close()
    open(flag, "a").close()
    time.sleep(0.55)
sys.path.insert(0, os.path.dirname(os.environ["LIST"]))
runpy.run_path(os.environ["LIST"], run_name="__main__")
`)
  writeFileSync(env.WRAPPER, `import os, runpy
from pathlib import Path
note = Path(os.environ["FIXTURE"]) / "sub/note.txt"
if note.read_text() == "old":
    note.write_text("updated")
runpy.run_path(os.environ["READER"], run_name="__main__")
`)
  const log = offscreen(t, fx, readFileSync(join(root, "tests/folders.qml"), "utf8"))
  if (log) assert.match(log, /FOLDER_OK/)
})
