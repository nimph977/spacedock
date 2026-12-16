import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { execFile, execFileSync, spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, symlinkSync, truncateSync,
  utimesSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { setTimeout as delay } from "node:timers/promises"
import { fileURLToPath } from "node:url"
import { promisify } from "node:util"
import { crc32 } from "node:zlib"

const execFileAsync = promisify(execFile)

const root = fileURLToPath(new URL("../", import.meta.url))
const model = { exports: {} }
new Function("module", readFileSync(join(root, "Model.js"), "utf8").replace(".pragma library", ""))(model)
const M = model.exports
const list = join(root, "scripts/list-folder.py")
const previews = join(root, "scripts/previews.py")
const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=", "base64")
const wide = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAAAAADRSSBWAAAAC0lEQVR4nGNgYAAAAAMAAbitOmMAAAAASUVORK5CYII=", "base64")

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

test("configured folders round-trip through drag URLs without resolving '..' across links", t => {
  const { home, scan } = fixture(t)
  mkdirSync(join(home, "target/nested"), { recursive: true })
  symlinkSync("target/nested", join(home, "link"))
  writeFileSync(join(home, "target/nested/100% #.txt"), "data")
  const raw = { folders: [
    { path: home + "/link/..", extra: 1 },
    { path: home + "/link/../nested", extra: 2 },
    { path: home + "//./link/./.", extra: 3 },
    { path: "~//./A//.hidden", extra: 4 }
  ] }
  const folders = M.normalizeConfig(raw).folders
  assert.deepEqual(folders.map(f => f.path), [home + "/link", "~/A/.hidden"])
  assert.equal(folders[0].name, "link")
  const child = scan("name", 120, folders[0].path).items[0]
  assert.deepEqual(M.droppedPaths([M.fileUrl(child.path)]), [home + "/link/100% #.txt"])
  assert.deepEqual(M.editFolder(raw, 0, { sort: "name" }),
    [raw.folders[0], raw.folders[1], { ...raw.folders[2], sort: "name" }, raw.folders[3]])
  assert.equal(M.validFolderPath("~/link//../dir"), false)
  assert.deepEqual(M.droppedPaths(["file:///a//b"]), [])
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

test("name and kind fetch metadata only for the selected rows and symlinks", t => {
  const { dir, run } = fixture(t)
  for (let i = 0; i < 160; i++) writeFileSync(join(dir, "file" + i), "data")
  symlinkSync("missing", join(dir, "broken"))
  const result = run(["python3", "-BES", "-c", `import os, runpy, sys
sys.path.insert(0, os.path.dirname(sys.argv[1]))
listing = runpy.run_path(sys.argv[1])["listing"]
def count(frame, event, fn):
    global reads
    if event == "c_call" and fn.__name__ == "stat" and isinstance(fn.__self__, os.DirEntry):
        reads += 1
for sort in ("name", "kind"):
    for limit in (3, 120):
        reads = 0
        sys.setprofile(count)
        result = listing(sys.argv[2], sort, limit)
        sys.setprofile(None)
        assert result["count"] == 160 and result["partial"] and len(result["items"]) == limit
        print(reads)
`, list, dir])
  assert.deepEqual(result.trim().split("\n").map(Number), [4, 121, 4, 121])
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

test("a same-size rewrite with restored mtime invalidates the desktop thumbnail and prefers the local version", async t => {
  const { dir, cache, scan } = fixture(t)
  const file = join(dir, "test.png")
  writeFileSync(file, png)
  utimesSync(file, 100, 100)
  const uri = M.fileUrl(file)
  const name = createHash("md5").update(uri).digest("hex") + ".png"
  const desktop = join(cache, "thumbnails/large", name)
  mkdirSync(join(cache, "thumbnails/large"), { recursive: true })
  writeFileSync(desktop, withMetadata({ "Thumb::URI": uri, "Thumb::MTime": 100, "Thumb::Size": png.length }))
  const original = scan().items[0]
  assert.equal(original.thumb, "large/" + name)
  await delay(20)
  assert.equal(wide.length, png.length)
  writeFileSync(file, wide)
  utimesSync(file, 100, 100)
  const changed = scan().items[0]
  assert.notEqual(changed.key, original.key)
  assert.equal(changed.thumb, undefined)
  assert.equal(M.thumbKind(changed), "image")
  mkdirSync(join(cache, "spacedock/thumbs"), { recursive: true })
  writeFileSync(join(cache, "spacedock/thumbs", changed.key + ".png"), wide)
  utimesSync(desktop, 1, Math.ceil(Date.now() / 1000) + 1)
  assert.equal(scan().items[0].thumb, "local")
})

test("folder rows ignore cache hits but track actual file changes and order", () => {
  const file = { path: "/dir/image.png", dir: false, key: "a".repeat(32), size: 23 }
  const folder = { path: "/dir/child", dir: true, size: 0 }
  const rows = [file, folder]
  assert.ok(M.sameFolderRows(rows, [{ ...file, thumb: "local" }, folder]))
  for (const patch of [{ key: "b".repeat(32) }, { size: 12 }, { dir: true }, { path: "/new" }])
    assert.equal(M.sameFolderRows(rows, [{ ...file, ...patch }, folder]), false)
  assert.equal(M.sameFolderRows(rows, [folder, file]), false)
  assert.equal(M.sameFolderRows(rows, [file]), false)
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

async function offscreen(t, { home, env }, source) {
  symlinkSync(join(root, "LatestProcess.qml"), join(home, "LatestProcess.qml"))
  writeFileSync(join(home, "shell.qml"), source)
  let status = 0, stdout = "", stderr = ""
  try {
    ({ stdout, stderr } = await execFileAsync("qs", ["--no-color", "-p", home], {
      env: { ...env, XDG_RUNTIME_DIR: home, QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
        DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(home, "no-bus"), QS_DISABLE_FILE_WATCHER: "1" },
      cwd: home, timeout: 6000, killSignal: "SIGKILL", encoding: "utf8"
    }))
  } catch (err) {
    if (err.code === "ENOENT") return t.skip("requires Quickshell")
    status = err.code ?? 1
    stdout = err.stdout ?? ""
    stderr = err.stderr ?? ""
  }
  const log = stdout + stderr
  assert.equal(status, 0, log)
  assert.doesNotMatch(log, /(?:WARN|ERROR).*\.qml[\[: ]|(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/, log)
  return log
}

describe("offscreen folder components", { concurrency: 6 }, () => {
test("a closed stack scans once when the watcher attaches and still works without it", async t => {
  const fx = fixture(t)
  const { home } = fx
  for (const file of ["Model.js", "FolderListing.qml"]) writeFileSync(join(home, file), readFileSync(join(root, file)))
  mkdirSync(join(home, "scripts"))
  writeFileSync(join(home, "scripts/list-folder.py"), `import sys
with open("calls", "a") as log:
    print(sys.argv[1], sys.argv[3], file=log)
print('{"count":0,"failed":false,"partial":false,"items":[]}')
`)
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
ShellRoot {
  id: root
  property bool fsWatchOk: false
  property bool displayAwake: true
  signal folderDirty(string dir)
  function thumbCommand() { return null }
  FolderListing { dock: root; path: "/stack"; sort: "name"; limit: 3 }
  FolderListing { dock: root; path: "/fallback"; sort: "name"; limit: 3 }
  FolderListing { id: opening; dock: root; path: "/opened"; sort: "name"; limit: 3 }
  Timer {
    running: true
    interval: 100
    onTriggered: { opening.limit = 120; root.fsWatchOk = true; root.folderDirty("/stack") }
  }
  Timer { running: true; interval: 1000; onTriggered: Qt.quit() }
}`)
  if (log) assert.deepEqual(readFileSync(join(home, "calls"), "utf8").trim().split("\n").sort(),
    ["/fallback 3", "/opened 120", "/stack 3"])
})

test("software rendering keeps a thumbnail visible without a shader mask", async t => {
  const fx = fixture(t)
  for (const file of ["FileThumb.qml", "RoundedMask.qml"]) symlinkSync(join(root, file), join(fx.home, file))
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
ShellRoot {
  id: root
  property int artRadius: 12
  function thumbSource() { return "data:image/png;base64,${wide.toString("base64")}" }
  function kindIconSource() { return "" }
  Window {
    width: 128; height: 128; visible: true
    FileThumb { id: thumb; anchors.fill: parent; entry: ({}); dock: root }
  }
  Timer {
    running: true; repeat: true; interval: 30
    onTriggered: {
      const image = thumb.children.find(child => child instanceof Image)
      if (image.status !== Image.Ready || image.GraphicsInfo.api !== GraphicsInfo.Software) return
      console.log("THUMB", image.visible, image.paintedWidth, image.layer.enabled)
      Qt.quit()
    }
  }
}`)
  if (log) assert.match(log, /THUMB true 128 false/, log)
})

test("Qt switches from an evicted local thumbnail to the desktop hit and reloads it when the key changes", async t => {
  const fx = fixture(t)
  const { home, cache } = fx
  for (const file of ["Model.js", "FileThumb.qml", "RoundedMask.qml"]) symlinkSync(join(root, file), join(home, file))
  const thumbSource = readFileSync(join(root, "Spacedock.qml"), "utf8").match(/function thumbSource\(entry\) \{[\s\S]*?\n  \}/)[0]
  mkdirSync(join(cache, "spacedock/thumbs"), { recursive: true })
  writeFileSync(join(cache, "spacedock/thumbs", "a".repeat(32) + ".png"), png)
  mkdirSync(join(cache, "thumbnails/normal"), { recursive: true })
  const path = join(cache, "thumbnails/normal/fixture.png")
  writeFileSync(path, wide)
  writeFileSync(path + ".new", "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAAAAAC86un7AAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC", "base64")
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model
ShellRoot {
  id: root
  property string cacheDir: Quickshell.env("XDG_CACHE_HOME")
  property string thumbDir: cacheDir + "/spacedock/thumbs/"
  property var thumbs: ({ ["a".repeat(32)]: true })
  property int artRadius: 0
  function kindIconSource() { return "" }
  ${thumbSource}
  FileThumb {
    id: thumb
    width: 128; height: 128
    dock: root
    entry: ({ key: "a".repeat(32) })
  }
  Process {
    id: evict
    onExited: thumb.entry = ({ thumb: "normal/fixture.png", key: "a".repeat(32) })
  }
  Process {
    id: swap
    onExited: thumb.entry = ({ thumb: "normal/fixture.png", key: "b".repeat(32) })
  }
  Timer {
    running: true; repeat: true; interval: 20
    property int step: 0
    onTriggered: {
      const image = thumb.children.find(child => child instanceof Image)
      if (evict.running || swap.running || thumb.thumbFailed || image.status !== Image.Ready) return
      console.log("THUMB", image.paintedWidth, image.paintedHeight)
      if (step === 0) {
        evict.exec(["rm", root.thumbDir + thumb.entry.key + ".png"])
      } else if (step === 1) {
        const path = root.cacheDir + "/thumbnails/normal/fixture.png"
        swap.exec(["mv", path + ".new", path])
      } else if (thumb.entry.key[0] === "b") Qt.quit()
      step++
    }
  }
}`)
  if (log) assert.match(log, /THUMB 128 128[\s\S]*THUMB 128 64[\s\S]*THUMB 64 128/, log)
})

test("Quickshell drops cancelled output and executes only the latest queued request", async t => {
  const log = await offscreen(t, fixture(t), [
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

test("a failed start releases the queue and repeated refreshes keep one follow-up", async t => {
  const log = await offscreen(t, fixture(t), `import QtQuick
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

function popupComponents(home) {
  for (const file of ["Model.js", "FolderIcon.qml", "FolderListing.qml", "FolderPopup.qml",
    "QuickLook.qml", "FileThumb.qml", "RoundedMask.qml", "SmoothIcon.qml"])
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
}

test("folder popups fit short and narrow displays and Quick Look tracks keyless metadata", async t => {
  const fx = fixture(t)
  popupComponents(fx.home)
  const log = await offscreen(t, fx, readFileSync(join(root, "tests/folder-popup.qml"), "utf8"))
  if (log) assert.match(log, /POPUP_OK/)
})

test("a busy stack opens at full size and refreshes the current subfolder after stale Quick Look", async t => {
  const fx = fixture(t)
  const { env, home, dir } = fx
  popupComponents(home)
  mkdirSync(join(dir, "sub"))
  writeFileSync(join(dir, "sub/note.txt"), "old")
  for (let i = 0; i < 30; i++) writeFileSync(join(dir, "file" + i), "")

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
  const log = await offscreen(t, fx, readFileSync(join(root, "tests/folders.qml"), "utf8"))
  if (log) assert.match(log, /FOLDER_OK/)
})

for (const deadline of ["soft", "hard"]) test(`${deadline} thumbnail deadlines advance past failures and resume only the current folder`, async t => {
  const fx = fixture(t)
  const { dir, home, env } = fx
  for (const file of ["Model.js", "FolderListing.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  const other = join(home, "other")
  mkdirSync(other)
  for (const name of ["bad.png", "leave.png", "obsolete.png"]) writeFileSync(join(dir, name), png)
  for (const name of ["bad.png", "one.png", "two.png", "z.png"]) writeFileSync(join(other, name), png)
  Object.assign(env, { FIXTURE: dir, READER: previews, WRAPPER: join(home, "batch.py") })
  if (deadline === "hard") {
    env.PATH = home + ":" + env.PATH
    env.STALL = "1"
    // Keep the worker's real timeout and signal handling, but shorten the wait.
    writeFileSync(join(home, "timeout"), `#!/bin/bash
if [[ $3 == 13 ]]; then shift 3; exec /usr/bin/timeout -k 0.3 0.4 "$@"; fi
exec /usr/bin/timeout "$@"
`, { mode: 0o700 })
  }
  // Give the real batch loop a zero-second budget. Each run must attempt
  // exactly one entry, even when the decoder reports no successful key.
  writeFileSync(env.WRAPPER, `import os, runpy, sys
batch = runpy.run_path(os.environ["READER"])["preview_batch"]
def decode(folder, name, key, kind, look):
    with open("attempts", "a") as log:
        print(name, file=log)
    if name == "bad.png" and os.getenv("STALL"):
        import time
        time.sleep(20)
    if name != "bad.png":
        print(key, flush=True)
batch.__globals__["preview"] = decode
batch(sys.argv[2], sys.argv[3:], False, seconds=0)
`)
  const thumbCommand = readFileSync(join(root, "Spacedock.qml"), "utf8").match(/function thumbCommand\(folder, entries\) \{[\s\S]*?\n  \}/)[0]
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import "Model.js" as Model
ShellRoot {
  id: root
  property bool fsWatchOk: true
  property var thumbs: ({})
  property string previewScript: Quickshell.env("WRAPPER")
  signal folderDirty(string dir)
  ${thumbCommand}
  function thumbReady(key) {
    thumbs[key] = true
    const name = listing.entries.find(e => e.key === key).name
    console.log("READY", name)
    if (name === "leave.png") listing.path = Quickshell.env("HOME") + "/other"
    if (name === "z.png") Qt.quit()
  }
  FolderListing {
    id: listing
    dock: root
    path: Quickshell.env("FIXTURE")
    sort: "name"
    limit: 120
  }
}`)
  if (!log) return
  assert.deepEqual(readFileSync(join(home, "attempts"), "utf8").trim().split("\n"),
    ["bad.png", "leave.png", "bad.png", "one.png", "two.png", "z.png"])
  assert.match(log, /READY leave\.png[\s\S]*READY one\.png[\s\S]*READY two\.png[\s\S]*READY z\.png/)
})

test("watch replacement keeps state events flowing until the new watches are confirmed", async t => {
  if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
  const fx = fixture(t)
  const { home, dir, env } = fx
  env.FIXTURE = dir
  env.PATH = home + ":" + env.PATH
  symlinkSync(join(root, "FolderWatch.qml"), join(home, "FolderWatch.qml"))
  symlinkSync(join(root, "scripts"), join(home, "scripts"))
  // Delay the second installation beyond the old fixed health interval.
  writeFileSync(join(home, "inotifywait"), `#!/bin/bash
for path; do
  [[ $path == "$FIXTURE" ]] || continue
  sleep 0.9
  echo updated > "$HOME/state/background"
  sleep 0.2
done
exec /usr/bin/inotifywait "$@"
`, { mode: 0o700 })
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
ShellRoot {
  FolderWatch {
    property bool received: false
    stateDir: Quickshell.env("HOME") + "/state"
    layoutDir: ""
    directories: [stateDir]
    onChanged: function(path) {
      if (path === stateDir + "/background" && !ready) received = true
    }
    onInstalled: function(dir) {
      if (dir === stateDir) directories = [stateDir, Quickshell.env("FIXTURE")]
      else {
        console.log("HANDOVER", received, ready)
        Qt.quit()
      }
    }
  }
}`)
  if (log) assert.match(log, /HANDOVER true true/, log)
})

test("folder edits preserve __proto__ as data through a settings save and reload", async t => {
  const fx = fixture(t)
  const { home } = fx
  const path = join(home, ".config/omarchy/spacedock.json")
  mkdirSync(join(home, ".config/omarchy"), { recursive: true })
  const raw = JSON.parse('{"folders":[{"path":"/fixture","__proto__":{"custom":true},"sort":"added"}]}')
  writeFileSync(path, JSON.stringify(raw))
  const expected = { ...raw.folders[0], sort: "name" }
  assert.deepEqual(M.editFolder(raw, 0, { sort: "name" }), [expected])
  for (const file of ["Model.js", "ConfigStore.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import "Model.js" as Model
ShellRoot {
  ConfigStore {
    onLoadedChanged: if (loaded) {
      change({ folders: Model.editFolder(value, 0, { sort: "name" }) }, () => Qt.quit())
    }
  }
}`)
  if (log) assert.deepEqual(JSON.parse(readFileSync(path, "utf8")).folders, [expected])
})

test("one watch follows parent replacements and retargeted links and refreshes both aliases", async t => {
  if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
  const fx = fixture(t)
  const { home, dir, env } = fx
  env.FIXTURE = dir
  for (const file of ["Model.js", "FolderListing.qml", "FolderWatch.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  mkdirSync(join(dir, "parent/sub"), { recursive: true })
  mkdirSync(join(dir, "other"))
  writeFileSync(join(dir, "parent/sub/first"), "")
  writeFileSync(join(dir, "other/new"), "")
  symlinkSync("parent/sub", join(dir, "link"))
  symlinkSync("link", join(dir, "alias"))
  const log = await offscreen(t, fx, readFileSync(join(root, "tests/folder-watch.qml"), "utf8"))
  if (log) assert.match(log, /ALIAS_OK/)
})

test("a folder missing when the dock starts fills in once it is created", async t => {
  if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
  const fx = fixture(t)
  const { home, dir, env } = fx
  env.FIXTURE = dir
  for (const file of ["Model.js", "FolderListing.qml", "FolderWatch.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
  id: root
  readonly property string home: Quickshell.env("FIXTURE")
  readonly property bool fsWatchOk: watch.ready
  readonly property var unwatchedDirs: watch.missing
  property bool displayAwake: true
  signal folderDirty(string dir)
  function thumbCommand() { return null }
  function watchRestoredFolder(dir) { if (watch.ready && watch.missing.includes(dir)) watch.restart(dir) }
  FolderListing { id: downloads; dock: root; path: root.home + "/Downloads"; sort: "name"; limit: 3 }
  FolderWatch {
    id: watch
    stateDir: root.home
    layoutDir: ""
    directories: [stateDir, downloads.path]
    onInstalled: function(dir, replaced) { if (replaced) root.folderDirty(dir) }
    onChanged: function(full) { root.folderDirty(full.slice(0, full.lastIndexOf("/"))) }
  }
  Process { id: writer; workingDirectory: root.home }
  Timer {
    property int step: 0
    interval: 30
    repeat: true
    running: true
    onTriggered: {
      if (!watch.ready || writer.running) return
      if (step === 0 && watch.missing.includes(downloads.path) && downloads.result && downloads.result.failed) {
        writer.exec(["bash", "-ec", "mkdir Downloads; touch Downloads/file.pdf"])
      } else if (step === 1 && downloads.entries.map(e => e.name).join() === "file.pdf") {
        console.log("CREATED_OK")
        Qt.quit()
      } else return
      step++
    }
  }
}`)
  if (log) assert.match(log, /CREATED_OK/)
})

test("restarting a lost watch reconciles launcher and layout edits made only during the gap", async t => {
  if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
  const fx = fixture(t)
  const { home, env } = fx
  if (spawnSync("/usr/bin/python3", ["-I", "-c", "from gi.repository import GioUnix"], { env }).status !== 0)
    return t.skip("requires python-gobject")
  for (const file of ["AppCatalog.qml", "AppResolver.js", "FolderWatch.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  Object.assign(env, { PATH: home + ":" + env.PATH, XDG_DATA_HOME: join(home, "data"),
    XDG_DATA_DIRS: join(home, "system"), GIO_USE_VFS: "local" })
  for (const path of ["data/applications", "system/applications", "layouts"]) mkdirSync(join(home, path), { recursive: true })
  const entry = icon => "[Desktop Entry]\nType=Application\nName=Fixture\nExec=/usr/bin/true\nIcon=" + icon + "\n"
  writeFileSync(join(home, "data/applications/Fixture.desktop"), entry("before"))
  writeFileSync(join(home, "edited"), entry("missed"))
  writeFileSync(join(home, "layouts/1"), "before")
  writeFileSync(join(home, "inotifywait"), `#!/bin/bash
if mkdir "$HOME/once" 2>/dev/null; then exec timeout 0.9 /usr/bin/inotifywait "$@"; fi
exec /usr/bin/inotifywait "$@"
`, { mode: 0o700 })
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
  id: root
  property bool started: false
  property bool edited: false
  AppCatalog { id: catalog; onWatchInvalidated: watch.restart() }
  Process {
    id: writer
    command: ["bash", "-ec", "cp edited data/applications/Fixture.desktop; echo missed > layouts/1"]
    onExited: function(code) { root.edited = code === 0 && !watch.ready }
  }
  Process {
    id: layout
    command: ["cat", "layouts/1"]
    stdout: StdioCollector { id: result; waitForEnd: true }
  }
  FolderWatch {
    id: watch
    stateDir: Quickshell.env("HOME") + "/state"
    layoutDir: Quickshell.env("HOME") + "/layouts"
    directories: [stateDir, layoutDir].concat(catalog.watchDirectories)
    onReadyChanged: {
      if (ready) Qt.callLater(catalog.watchReady)
      else if (root.started && !root.edited) writer.running = true
    }
    onChanged: function(full) { catalog.changed(full) }
    onInstalled: function(dir, replaced) {
      if (!replaced) return
      if (dir === layoutDir) layout.running = true
      if (catalog.directories.includes(dir)) catalog.replaced[dir] = true
    }
  }
  Timer {
    running: true
    repeat: true
    interval: 30
    onTriggered: {
      if (!watch.ready) return
      const icon = catalog.entry("Fixture")?.icon
      if (icon === "before") root.started = true
      if (root.edited && icon === "missed" && result.text.trim() === "missed") {
        console.log("OUTAGE_OK")
        Qt.quit()
      }
    }
  }
}`)
  if (log) assert.match(log, /OUTAGE_OK/)
})

test("the observer verifies link targets again before announcing readiness", async t => {
  if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
  const fx = fixture(t)
  const { home, env } = fx
  env.PATH = home + ":" + env.PATH
  for (const file of ["FolderWatch.qml", "scripts"])
    symlinkSync(join(root, file), join(home, file))
  mkdirSync(join(home, "old"))
  mkdirSync(join(home, "new"))
  symlinkSync("old", join(home, "alias"))
  // Change the alias after resolving its target, before inotify can see the rename.
  writeFileSync(join(home, "inotifywait"), `#!/bin/bash
if mkdir "$HOME/once" 2>/dev/null; then ln -sfn new "$HOME/alias"; fi
exec /usr/bin/inotifywait "$@"
`, { mode: 0o700 })
  const log = await offscreen(t, fx, `import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
  Process { id: writer; command: ["touch", "new/created"] }
  FolderWatch {
    property string aliasPath: Quickshell.env("HOME") + "/alias"
    stateDir: Quickshell.env("HOME") + "/state"
    layoutDir: ""
    directories: [stateDir, aliasPath]
    onReadyChanged: if (ready) writer.running = true
    onChanged: function(full) {
      if (ready && full === aliasPath + "/created") {
        console.log("VERIFIED")
        Qt.quit()
      }
    }
  }
}`)
  if (log) assert.match(log, /VERIFIED/)
})
})
