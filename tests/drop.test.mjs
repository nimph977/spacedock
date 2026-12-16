import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { execFile, execFileSync, spawn, spawnSync } from "node:child_process"
import { once } from "node:events"
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, readlinkSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { setTimeout as delay } from "node:timers/promises"
import { fileURLToPath } from "node:url"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)
const copy = fileURLToPath(new URL("../scripts/copy-into.sh", import.meta.url))
const check = fileURLToPath(new URL("../scripts/drop-check.py", import.meta.url))

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "spacedock-drop-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const dest = join(dir, "target folder")
  mkdirSync(dest)
  return { dir, dest }
}

function desktopEnv(dir) {
  const system = join(dir, "system")
  mkdirSync(system)
  symlinkSync("/usr/share/mime", join(system, "mime"))
  return {
    HOME: dir, TMPDIR: dir, PATH: "/usr/bin", LANG: "C.UTF-8", XDG_RUNTIME_DIR: dir,
    XDG_CONFIG_HOME: dir, XDG_CACHE_HOME: dir, XDG_DATA_HOME: dir, XDG_DATA_DIRS: system,
    GIO_USE_VFS: "local", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus")
  }
}

describe("file and app drops", { concurrency: 4 }, () => {
test("GIO checks every path, inherited and wildcard types, using the current desktop file", async t => {
  const python = "/usr/bin/python3"
  if (spawnSync(python, ["-c", "from gi.repository import Gio, GioUnix"]).status !== 0)
    return t.skip("requires python-gobject")
  const { dir, dest } = fixture(t)
  const apps = join(dir, "applications")
  mkdirSync(apps)
  const entry = "org.spacedock.DropTest.desktop"
  const env = desktopEnv(dir)
  function declare(types) {
    writeFileSync(join(apps, entry), [
      "[Desktop Entry]", "Type=Application", "Name=DropTest", "Exec=/usr/bin/false %F",
      "MimeType=" + types + ";", ""
    ].join("\n"))
  }
  function probe(...args) {
    const result = spawnSync(python, ["-I", check, ...args], { env, timeout: 5000, encoding: "utf8" })
    assert.ifError(result.error)
    assert.equal(result.stderr, "")
    return result.status
  }
  const py = join(dir, "a b #?.py"), txt = join(dir, "text file.txt"), png = join(dir, "test.png")
  writeFileSync(py, "#!/usr/bin/python3\nprint(42)\n")
  writeFileSync(txt, "notes")
  writeFileSync(png, Buffer.from("89504e470d0a1a0a0000000d49484452", "hex"))
  declare("text/x-python")
  assert.equal(probe(entry, py), 0)
  assert.equal(probe(entry, txt), 1)
  declare("text/plain")
  assert.equal(probe(entry, py, txt), 0)
  // A file can change after validation while the dock waits for focus.
  const request = JSON.stringify([entry, [txt]]) + "\n"
  const stamp = execFileSync(python, ["-I", check], { input: request, env, encoding: "utf8" })
  const launch = spawn(python, ["-I", check, "--launch"], { cwd: dir, env, timeout: 5000 })
  const closed = once(launch, "close")
  launch.stdin.write(request + stamp)
  const [reply] = await once(launch.stdout, "data")
  assert.equal(reply.toString(), "spacedock-ready\n")
  writeFileSync(txt, "updated after validation")
  launch.stdin.end("open\n")
  assert.equal((await closed)[0], 1)
  assert.equal(probe(entry, py, png), 1)
  assert.equal(probe(entry, py, join(dir, "gone.py")), 1)
  assert.equal(probe(entry, dest), 1)
  assert.equal(probe(entry), 1)
  assert.equal(probe("missing.spacedock.desktop", txt), 1)
  assert.equal(probe(join(apps, entry), txt), 1)
  declare("image/*;inode/directory")
  assert.equal(probe(entry, png, dest), 0)
  assert.equal(probe(entry, py), 1)
  declare("")
  assert.equal(probe(entry, txt), 1)
})

test("multi-file drops require a list field at hover and launch and start one GIO opener", async t => {
  const python = "/usr/bin/python3"
  const { dir } = fixture(t)
  const env = desktopEnv(dir)
  if (spawnSync(python, ["-I", "-c", "from gi.repository import Gio, GioUnix"], { env }).status !== 0)
    return t.skip("requires python-gobject")
  const entry = "org.spacedock.Batch.desktop"
  mkdirSync(join(dir, "applications"))
  const fake = join(dir, "fake-opener")
  writeFileSync(fake, [
    "#!/usr/bin/python3 -I", "import json, os, sys",
    "with open(os.environ['HOME'] + '/opened', 'a') as f: print(json.dumps(sys.argv[1:]), file=f)"
  ].join("\n"), { mode: 0o700 })
  const paths = ["first", "second item", "third"].map(name => {
    const path = join(dir, name + ".txt")
    writeFileSync(path, "notes")
    return path
  })
  function run(files, stamp = "") {
    const input = JSON.stringify([entry, files]) + "\n" + stamp + (stamp ? "open\n" : "")
    return spawnSync(python, ["-I", check, ...(stamp ? ["--launch"] : [])],
      { input, env, cwd: dir, timeout: 5000, encoding: "utf8" })
  }
  for (const field of ["%f", "%u", "", "%%F", "--open=%F", "%f %F",
    '"%F"', '"%U"', "'%F'", '""%U', '%F""', '"prefix %F suffix"', "%F", "%U"]) {
    writeFileSync(join(dir, "applications", entry), [
      "[Desktop Entry]", "Type=Application", "Name=Batch", 'Exec="' + fake + '" ' + field,
      "MimeType=text/plain;", ""
    ].join("\n"))
    const single = run(paths.slice(0, 1))
    assert.equal(single.status, 0, field + single.stderr)
    const batch = field === "%F" || field === "%U"
    assert.equal(run(paths).status, batch ? 0 : 1, field)
    // Even a valid stamp from a single-file probe cannot bypass the limit.
    const launch = run(paths, single.stdout)
    assert.equal(launch.status, batch ? 0 : 1, field + launch.stderr)
    assert.equal(launch.stdout, batch ? "spacedock-ready\n" : "", field)
    if (!batch) continue
    const opened = join(dir, "opened")
    const deadline = Date.now() + 2000
    while (!readdirSync(dir).includes("opened") && Date.now() < deadline) await delay(20)
    assert.deepEqual(JSON.parse(readFileSync(opened, "utf8")), paths)
    rmSync(opened)
  }
})

test("folder drops never clobber files, merge directories or follow a destination link", t => {
  const { dir, dest } = fixture(t)
  const file = join(dir, "name.txt"), folder = join(dir, "folder"), dot = join(dir, ".config")
  writeFileSync(file, "new")
  writeFileSync(dot, "hidden")
  mkdirSync(folder)
  writeFileSync(join(folder, "child"), "new child")
  writeFileSync(join(dest, "name.txt"), "old")
  symlinkSync("absent", join(dest, "name 2.txt"))
  mkdirSync(join(dest, "folder"))
  writeFileSync(join(dest, "folder", "child"), "old child")
  symlinkSync("folder", join(dest, ".config"))
  execFileSync("bash", [copy, dest, file, folder + "/", dot, join(dest, "name.txt")])
  assert.equal(readFileSync(join(dest, "name.txt"), "utf8"), "old")
  assert.equal(readlinkSync(join(dest, "name 2.txt")), "absent")
  assert.equal(readFileSync(join(dest, "name 3.txt"), "utf8"), "new")
  assert.equal(readFileSync(join(dest, "folder", "child"), "utf8"), "old child")
  assert.equal(readFileSync(join(dest, "folder 2", "child"), "utf8"), "new child")
  assert.equal(readlinkSync(join(dest, ".config")), "folder")
  assert.equal(readFileSync(join(dest, ".config 2"), "utf8"), "hidden")
  assert.ok(!readdirSync(dest).some(f => f.startsWith(".spacedock-") || f === "absent" || f === "name 4.txt"))
})

test("concurrent folder drops publish each source under a separate name", async t => {
  const { dir, dest } = fixture(t)
  const sources = ["left", "right"].map(name => {
    mkdirSync(join(dir, name))
    const path = join(dir, name, "same.txt")
    writeFileSync(path, name)
    return path
  })
  await Promise.all(sources.map(source => promisify(execFile)("bash", [copy, dest, source])))
  assert.deepEqual(readdirSync(dest).sort(), ["same 2.txt", "same.txt"])
  assert.deepEqual(readdirSync(dest).map(file => readFileSync(join(dest, file), "utf8")).sort(), ["left", "right"])
})

test("failed copies publish no partial folder and leave no staging files", t => {
  const { dir, dest } = fixture(t)
  const result = spawnSync("bash", [copy, dest, dir], { timeout: 5000 })
  assert.ifError(result.error)
  assert.notEqual(result.status, 0)
  assert.deepEqual(readdirSync(dest), [])
})

function dropShell(t) {
  const { dir } = fixture(t)
  const env = {
    ...desktopEnv(dir), PATH: dir + ":/usr/bin", QT_QPA_PLATFORM: "offscreen", QS_NO_CRASH_HANDLER: "1"
  }
  if (spawnSync("quickshell", ["--version"], { env }).error?.code === "ENOENT") {
    t.skip("requires Quickshell")
    return
  }
  const shell = join(dir, "shell.qml")
  copyFileSync(new URL("../AppDrop.qml", import.meta.url), join(dir, "AppDrop.qml"))
  copyFileSync(new URL("app-drop.qml", import.meta.url), shell)
  mkdirSync(join(dir, "scripts"))
  const script = join(dir, "scripts/drop-check.py")
  copyFileSync(check, script)
  writeFileSync(join(dir, "uwsm-app"), [
    "#!/bin/sh", '[ "$1 $2 $3" = "-t scope --" ] || exit 2', "shift 3",
    'if [ -x "$HOME/before" ]; then "$HOME/before" || exit 3; fi',
    'exec "$@"'
  ].join("\n"), { mode: 0o700 })
  async function run() {
    let status = 0, stdout = "", stderr = ""
    try {
      ({ stdout, stderr } = await execFileAsync("quickshell", ["--no-color", "--path", shell], {
        cwd: dir, env, timeout: 8000, encoding: "utf8"
      }))
    } catch (err) {
      status = err.code ?? 1
      stdout = err.stdout ?? ""
      stderr = err.stderr ?? ""
    }
    const log = stdout + stderr
    assert.equal(status, 0, log)
    assert.doesNotMatch(log, /(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/)
    assert.match(log, /DROP-RESULT /)
    return JSON.parse(log.match(/DROP-RESULT (.+)/)[1])
  }
  return { dir, script, env, run }
}

test("app drop recovers from failed start and scopes each fresh check to the submitted files and workspace", async t => {
  const shell = dropShell(t)
  if (!shell) return
  const { dir, script, run } = shell
  writeFileSync(script, [
    "import json, sys, time",
    "app, paths = json.loads(input())",
    "if app == 'quick.desktop': time.sleep(0.1)",
    "if app == 'denied.desktop': sys.exit(1)",
    "if '--launch' not in sys.argv: print('current'); sys.exit(0)",
    "assert input() == 'current'",
    "if app == 'changed.desktop': sys.exit(1)",
    "print('spacedock-ready', flush=True)",
    "if input() != 'open': sys.exit(1)",
    "with open(app, 'w') as f: json.dump(paths, f)"
  ].join("\n"))
  const [results, workspaces] = await run()
  assert.deepEqual(workspaces.sort((a, b) => a - b), [5, 7, 9, 10])
  assert.deepEqual(results.sort(), [
    ["after", true], ["changed", false], ["denied", false], ["missing", false],
    ["missing-launcher", false], ["quick", true], ["shelf", true], ["stale", false],
    ["unfocused", false], ["unsupported", false]
  ])
  const opened = readdirSync(dir).filter(name => name.endsWith(".desktop")).sort()
  assert.deepEqual(opened, ["after.desktop", "quick.desktop", "shelf.desktop"])
  for (const app of opened)
    assert.deepEqual(JSON.parse(readFileSync(join(dir, app))), ["/a b", "/a\nb", "/%20;#?"])
})

test("GIO rejects changed paths and launchers, then opens a valid drop after a 2 MiB selection", async t => {
  const shell = dropShell(t)
  if (!shell) return
  const { dir, env, run } = shell
  if (spawnSync("/usr/bin/python3", ["-I", "-c", "from gi.repository import Gio, GioUnix"], { env }).status !== 0)
    return t.skip("requires python-gobject")
  const apps = join(dir, "applications")
  mkdirSync(apps)
  const target = join(apps, "org.spacedock.DropTest.desktop")
  const file = join(dir, "a b\n%20;#? $(touch unexpected) '$HOME'.txt")
  const fake = join(dir, "fake-opener")
  writeFileSync(fake, [
    "#!/usr/bin/python3 -I", "import json, os, sys",
    "path = os.environ['HOME'] + '/opened'",
    "with open(path + '.tmp', 'w') as f: json.dump(sys.argv[1:], f)",
    "os.replace(path + '.tmp', path)"
  ].join("\n"), { mode: 0o700 })
  env.DROP_DESKTOP = "1"
  env.DROP_FILES = JSON.stringify([file])
  async function attempt(before, expected) {
    writeFileSync(target, [
      "[Desktop Entry]", "Type=Application", "Name=DropTest", 'Exec="' + fake + '" %F',
      "MimeType=text/plain;", ""
    ].join("\n"))
    writeFileSync(file, "notes")
    writeFileSync(join(dir, "before"), [
      "#!/usr/bin/python3 -I", "import json, os", "from pathlib import Path",
      "entry = Path('applications/org.spacedock.DropTest.desktop')",
      "file = Path(json.loads(os.environ['DROP_FILES'])[0])", before
    ].join("\n"), { mode: 0o700 })
    const results = [["org.spacedock.DropTest", expected]]
    if (env.DROP_HUGE) results.unshift(["oversized", false])
    assert.deepEqual(await run(), [results, expected ? [101] : []])
    assert.equal(readdirSync(dir).includes("unexpected"), false)
    if (!expected) assert.equal(readdirSync(dir).includes("opened"), false)
  }
  await attempt("entry.write_text(entry.read_text().replace('text/plain', 'image/png'))", false)
  await attempt("new = Path('new')\nnew.write_text(entry.read_text())\nnew.replace(entry)", false)
  await attempt("file.unlink()\nfile.mkdir()", false)
  rmSync(file, { recursive: true })
  env.DROP_HUGE = "1"
  await attempt("", true)
  const deadline = Date.now() + 2000
  while (!readdirSync(dir).includes("opened") && Date.now() < deadline) await delay(20)
  assert.deepEqual(JSON.parse(readFileSync(join(dir, "opened"))), [file])
})
})
