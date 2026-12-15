import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync, spawnSync } from "node:child_process"
import { chmodSync, closeSync, openSync, statSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { basename, join } from "node:path"
import { fileURLToPath } from "node:url"

const copy = fileURLToPath(new URL("../scripts/copy-into.sh", import.meta.url))
const send = fileURLToPath(new URL("../scripts/tailnet-send.sh", import.meta.url))

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "spacedock-files-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  return dir
}

test("copy numbers full-length names by byte count without splitting UTF-8 or losing the extension", t => {
  const dir = fixture(t), dest = join(dir, "target")
  mkdirSync(dest)
  const limit = Number(execFileSync("getconf", ["NAME_MAX", dest], { encoding: "utf8" }))
  const prefix = "a".repeat(limit - 8)
  const name = prefix + "📂.txt", folder = "b".repeat(limit)
  const file = join(dir, name)
  writeFileSync(file, "new")
  writeFileSync(join(dest, name), "old")
  mkdirSync(join(dir, folder))
  mkdirSync(join(dest, folder))
  for (let n = 2; n < 10; n++) writeFileSync(join(dest, folder.slice(2) + " " + n), "taken")
  writeFileSync(join(dir, folder, "child"), "child")
  execFileSync("/bin/bash", [copy, dest, file, file, join(dir, folder)], {
    env: { HOME: dir, PATH: "/usr/bin", LC_ALL: "C" }, timeout: 5000
  })
  assert.equal(readFileSync(join(dest, name), "utf8"), "old")
  for (const n of [2, 3]) assert.equal(readFileSync(join(dest, prefix + " " + n + ".txt"), "utf8"), "new")
  assert.equal(readFileSync(join(dest, folder.slice(3) + " 10", "child"), "utf8"), "child")
  assert.equal(readdirSync(dest).length, 13)
})

// The sender only records arguments and saves a local copy of the archive.
// No real sender is reachable, even if a stub is missing.
function taildrop(t, pack) {
  const dir = fixture(t), bin = join(dir, "bin"), tmp = join(dir, "tmp")
  mkdirSync(bin)
  mkdirSync(tmp)
  for (const name of ["mktemp", "mkdir", "rm", "cp", "stat", "mv", "jq", "timeout", "head", "cat"])
    symlinkSync("/usr/bin/" + name, join(bin, name))
  function stub(name, script) {
    writeFileSync(join(bin, name), "#!/bin/bash\nset -eu\n" + script, { mode: 0o700 })
  }
  stub("omarchy-notification-send", 'echo "$1" >> notified')
  const peer = {DNSName: "Peer.example.", Online: true, TaildropTarget: 1, UserID: 1}
  const status = {BackendState: "Running", Self: {UserID: 1, CapMap: {"https://tailscale.com/cap/file-sharing": []}}, Peer: {A: peer}}
  writeFileSync(join(dir, "current"), JSON.stringify(status))
  writeFileSync(join(dir, "changed"), JSON.stringify({...status, Peer: {B: peer}}))
  stub("tailscale", '[[ $* == "status --json" ]] || exit 1\ncat current')
  stub("omarchy-i18n", 'echo "Choose files"')
  // The portal helper returns NUL-separated paths. Keep the sender isolated.
  stub("python3", String.raw`
    [[ $1 == -I && $2 == */pick-files.py ]] || exit 2
    if [[ -f cancel ]]; then exit 1; fi
    if [[ -f change ]]; then mv changed current; fi
    if [[ -f picked ]]; then cat picked; else printf '%s\0' "$HOME/notes.txt"; fi`)
  if (pack) stub("bsdtar", pack)
  else symlinkSync("/usr/bin/bsdtar", join(bin, "bsdtar"))
  stub("omarchy-tailscale-send", `
    printf '%s\\0' "$@" >> sent
    if [[ $2 == "$TMPDIR/"* ]]; then cp -- "$2" archive.zip; fi
    exit "$code"
  `)
  const folder = join(dir, "parent\n", "Docs"), file = join(dir, "notes.txt")
  mkdirSync(folder, { recursive: true })
  writeFileSync(join(folder, "note"), "selected")
  writeFileSync(file, "notes")
  function run(paths, code = 0) {
    const result = spawnSync("/bin/bash", [send, "A", "peer.example", "preparation failed", "unavailable", ...paths], {
      cwd: dir, env: { PATH: bin, HOME: dir, TMPDIR: tmp, code }, encoding: "utf8", timeout: 5000
    })
    assert.ifError(result.error)
    assert.deepEqual(readdirSync(tmp), [])
    return result.status
  }
  return { dir, folder, file, run, sent: join(dir, "sent"), status, peer }
}

test("Taildrop packs the selected parent including its trailing newline and sends the whole drop once", t => {
  const { dir, folder, file, run, sent } = taildrop(t)
  const other = join(dir, "parent", "Docs")
  mkdirSync(other, { recursive: true })
  writeFileSync(join(other, "note"), "wrong")
  assert.equal(run([folder + "/", file]), 0)
  const args = readFileSync(sent, "utf8").split("\0")
  assert.deepEqual([args[0], basename(args[1]), basename(args[2]), ...args.slice(3)], ["peer.example", "Docs.zip", "notes.txt", ""])
  assert.notEqual(args[2], file)
  assert.equal(execFileSync("/usr/bin/bsdtar", ["-xOf", join(dir, "archive.zip")], { encoding: "utf8" }), "selected")
})

test("Taildrop never calls the sender with missing files or a failed or incomplete archive", t => {
  const { dir, file, run, sent } = taildrop(t)
  assert.notEqual(run([file, join(dir, "missing")]), 0)
  assert.equal(readFileSync(join(dir, "notified"), "utf8"), "preparation failed\n")
  assert.ok(!existsSync(sent))
  for (const pack of ['echo partial > "$3"; exit 1', 'exit 0', ': > "$3"', 'echo zip > "$3"; rm -- "$HOME/notes.txt"']) {
    const drop = taildrop(t, pack)
    assert.notEqual(drop.run([drop.file, drop.folder]), 0, pack)
    assert.ok(!existsSync(drop.sent), pack)
  }
})

test("Taildrop cancels the batch when a previous selection is replaced during packing", t => {
  const drop = taildrop(t, 'echo zip > "$3"; echo other > other; mv other "$HOME/notes.txt"')
  assert.notEqual(drop.run([drop.file, drop.folder]), 0)
  assert.ok(!existsSync(drop.sent))
  const special = taildrop(t)
  execFileSync("mkfifo", [join(special.folder, "pipe")])
  assert.notEqual(special.run([special.folder]), 0)
  assert.ok(!existsSync(special.sent))
})

test("copy fails if the destination is replaced before publication", t => {
  const dir = fixture(t), dest = join(dir, "dest"), file = join(dir, "note")
  mkdirSync(dest)
  writeFileSync(file, "data")
  writeFileSync(join(dir, "cp"), '#!/bin/bash\nset -e\n/usr/bin/cp "$@"\nmv dest old\nmkdir dest\n', {mode: 0o700})
  const result = spawnSync("/bin/bash", [copy, dest, file], {
    cwd: dir, env: { HOME: dir, PATH: dir + ":/usr/bin" }, timeout: 5000
  })
  assert.equal(result.status, 1)
  assert.deepEqual(readdirSync(dest), [])
  assert.deepEqual(readdirSync(join(dir, "old")), [])
})

test("Taildrop verifies ownership after packing and after the picker closes", t => {
  for (const picker of [false, true]) {
    const drop = taildrop(t, 'echo zip > "$3"; mv changed current')
    if (picker) writeFileSync(join(drop.dir, "change"), "")
    assert.notEqual(drop.run(picker ? [] : [drop.folder]), 0)
    assert.equal(readFileSync(join(drop.dir, "notified"), "utf8"), "unavailable\n")
    assert.ok(!existsSync(drop.sent))
  }
  const drop = taildrop(t)
  writeFileSync(join(drop.dir, "cancel"), "")
  assert.equal(drop.run([]), 0)
  assert.ok(!existsSync(drop.sent) && !existsSync(join(drop.dir, "notified")))
  rmSync(join(drop.dir, "cancel"))
  assert.equal(drop.run([]), 0)
  assert.ok(existsSync(drop.sent))
})

test("Taildrop stops for ambiguous names, revoked permissions and invalid status", t => {
  const { dir, file, run, sent, status, peer } = taildrop(t)
  for (const data of ["{", "", {BackendState: "Stopped"}, {Self: {}}, {Peer: {A: peer, B: peer}},
    ...[0, ""].map(UserID => ({Self: {...status.Self, UserID}, Peer: {A: {...peer, TaildropTarget: 0, UserID}}})),
    {Peer: {A: {...peer, Online: false}}}, {Peer: {A: {...peer, TaildropTarget: 5}}}]) {
    writeFileSync(join(dir, "current"), typeof data === "string" ? data : JSON.stringify({...status, ...data}))
    assert.notEqual(run([file]), 0)
    assert.ok(!existsSync(sent))
  }
  writeFileSync(join(dir, "current"), JSON.stringify({...status, Peer: {A: {...peer, TaildropTarget: 0}}}))
  assert.equal(run([file]), 0)
})

test("Taildrop rejects direct symlinks to files and folders", t => {
  const { dir, file, folder, run, sent } = taildrop(t)
  for (const path of [file, folder]) {
    const link = join(dir, basename(path) + "-link")
    symlinkSync(path, link)
    assert.notEqual(run([link]), 0)
    assert.ok(!existsSync(sent))
  }
})

test("Taildrop propagates sender failure and removes temporary archives", t => {
  const { folder, run, sent, dir } = taildrop(t)
  assert.equal(run([folder], 7), 7)
  assert.equal(existsSync(join(dir, "notified")), false)
  assert.ok(existsSync(sent))
})

test("Taildrop preserves portal selection boundaries and rejects chooser directories", t => {
  const { dir, folder, file, run, sent } = taildrop(t)
  const selected = join(dir, "first\nsecond.txt")
  writeFileSync(selected, "choice")
  const picker = fileURLToPath(new URL("../scripts/pick-files.py", import.meta.url))
  const encode = paths => spawnSync("/usr/bin/python3", ["-I", "-c", `
import sys, runpy
from pathlib import Path
encode = runpy.run_path(sys.argv[1])["selection"]
sys.stdout.buffer.write(encode([Path(p).as_uri() for p in sys.argv[2:]]))`, picker, ...paths], {
    cwd: dir, env: {HOME: dir, GIO_USE_VFS: "local", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + dir + "/offline"}
  })
  const paths = encode([selected, file])
  assert.equal(paths.status, 0, String(paths.stderr))
  assert.equal(paths.stdout.toString(), selected + "\0" + file + "\0")
  assert.equal(encode([file, folder]).status, 1)
  writeFileSync(join(dir, "picked"), folder + "\0")
  assert.notEqual(run([]), 0)
  assert.ok(!existsSync(sent))
  writeFileSync(join(dir, "picked"), paths.stdout)
  assert.equal(run([]), 0)
  assert.deepEqual(readFileSync(sent, "utf8").split("\0").slice(1, -1).map(p => basename(p)),
    [basename(selected), basename(file)])
})

test("an inventory failure keeps the current drive until the retry confirms removal", t => {
  const dir = fixture(t)
  const read = name => readFileSync(new URL("../" + name, import.meta.url), "utf8")
  for (const file of ["Model.js", "LatestProcess.qml"]) writeFileSync(join(dir, file), read(file))
  const src = read("Spacedock.qml")
  const drives = src.slice(src.indexOf("  property var drives:"), src.indexOf("  // Unmounts the drive"))
  writeFileSync(join(dir, "shell.qml"), `import QtQuick
    import Quickshell
    import Quickshell.Io
    import "Model.js" as Model
    ShellRoot {
      id: root
      property var config: ({ drives: true, driveFolder: {} })
      ${drives}
      property bool mounted: false
      onDrivesChanged: {
        if (drives.length) {
          mounted = true
          driveRead.schedule()
        } else if (mounted) Qt.quit()
      }
    }`)
  mkdirSync(join(dir, "scripts"))
  writeFileSync(join(dir, "scripts/drives.py"), `
from pathlib import Path
attempt = Path("attempt")
n = int(attempt.read_text()) + 1 if attempt.exists() else 1
attempt.write_text(str(n))
if n == 2:
    raise SystemExit(1)
print('{"blockdevices":[{"type":"disk","path":"/dev/mock","hotplug":true,"mountpoint":"/media/mock"}]}' if n == 1 else '{"blockdevices":[]}')
`)
  symlinkSync("/usr/bin/true", join(dir, "findmnt"))
  const result = spawnSync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
    cwd: dir, timeout: 6000, encoding: "utf8", killSignal: "SIGKILL",
    env: { HOME: dir, PATH: dir, XDG_RUNTIME_DIR: dir, QT_QPA_PLATFORM: "offscreen",
      DBUS_SESSION_BUS_ADDRESS: "unix:path=" + dir + "/offline", QS_DISABLE_FILE_WATCHER: "1" }
  })
  if (result.error?.code === "ENOENT") return t.skip("requires Quickshell")
  assert.equal(result.status, 0, result.stdout + result.stderr)
  assert.equal(readFileSync(join(dir, "attempt"), "utf8"), "3")
})

test("a drive drop uses the selected mount, disk sequence and open directory together", t => {
  const dir = fixture(t), dest = join(dir, "portable"), src = join(dir, "note")
  mkdirSync(dest)
  writeFileSync(src, "copied")
  const fd = openSync(dest, "r")
  const id = readFileSync("/proc/self/fdinfo/" + fd, "utf8").match(/^mnt_id:\s+(\d+)/m)[1]
  closeSync(fd)
  const dev = "/dev/example1", disk = "/dev/example"
  const devices = sequence => ({blockdevices: [
    {path: disk, type: "disk", "disk-seq": sequence, hotplug: true},
    {path: dev, pkname: disk, type: "part", mountpoint: dest, "maj:min": "8:1"}
  ]})
  const mount = {target: dest, source: dev, id, "maj:min": "8:1"}
  for (const [command, key] of [["lsblk","devices"], ["findmnt","mounts"]])
    writeFileSync(join(dir, command), '#!/bin/sh\nprintf "%s\\n" "$' + key + '"\n', {mode: 0o700})
  const env = (live, list) => ({ HOME: dir, PATH: dir + ":/usr/bin", devices: JSON.stringify(live),
    mounts: JSON.stringify({filesystems: list}) })
  const inventory = execFileSync("/usr/bin/python3", ["-I", "-S",
    fileURLToPath(new URL("../scripts/drives.py", import.meta.url))], {
    env: env(devices(71), [mount]), encoding: "utf8", timeout: 5000
  })
  const source = name => readFileSync(new URL("../" + name, import.meta.url), "utf8")
  const model = { exports: {} }
  new Function("module", source("Model.js").replace(".pragma library", ""))(model)
  const [drive] = model.exports.parseDrives(inventory)
  assert.equal(drive.mountId, id)
  const body = source("Spacedock.qml").match(/  function copyInto\([^]*?\n  }/)[0]
  const qt = { resolvedUrl: name => new URL("../" + name, import.meta.url) }
  let command
  const process = { createObject: () => ({ submit: args => { command = args } }) }
  const drop = new Function("root", "Qt", "copyProcess", "return " + body)(
    { expandPath: path => path }, qt, process)
  function run(list, live = devices(71), expected = id) {
    drop({ ...drive, mountId: expected }, [src])
    assert.equal(command[0], "bash")
    return spawnSync("/bin/bash", command.slice(1), { env: env(live, list), timeout: 5000 })
  }
  for (const attempt of [
    run([], devices(71)), run([mount], devices(72)), run([{...mount, id: "0"}]),
    run([mount], devices(71), "0"), run([{...mount, "maj:min": "8:2"}]), run([mount, mount])
  ]) {
    assert.equal(attempt.status, 1)
    assert.deepEqual(readdirSync(dest), [])
  }
  const ok = run([mount])
  assert.equal(ok.status, 0, String(ok.stderr))
  assert.equal(readFileSync(join(dest, "note"), "utf8"), "copied")
})

test("a failed copy cleans a read-only partial directory without changing the source", t => {
  let src
  t.after(() => { if (src && existsSync(src)) chmodSync(src, 0o755) })
  const dir = fixture(t), dest = join(dir, "dest")
  src = join(dir, "source")
  mkdirSync(dest)
  mkdirSync(src)
  writeFileSync(join(src, "note"), "data")
  chmodSync(src, 0o555)
  // Reproduce cp failing after successfully copying a read-only subtree,
  // even when the test runner has permission to read the whole fixture.
  writeFileSync(join(dir,"cp"), '#!/bin/sh\n/usr/bin/cp "$@" || exit 2\nexit 1\n', {mode: 0o700})
  const run = spawnSync("/bin/bash", [copy, dest, src], {
    env: { HOME: dir, PATH: dir + ":/usr/bin" }, timeout: 5000
  })
  assert.equal(run.status, 1)
  assert.equal(statSync(src).mode & 0o777, 0o555)
  assert.equal(readFileSync(join(src,"note"), "utf8"), "data")
  assert.deepEqual(readdirSync(dest), [])
})

test("the chooser subscribes before opening and handles success, cancellation and portal failure", t => {
  const dir = fixture(t)
  const picker = fileURLToPath(new URL("../scripts/pick-files.py", import.meta.url))
  const result = spawnSync("/usr/bin/python3", ["-I", "-c", `
from gi.repository import GLib
import runpy, sys
pick = runpy.run_path(sys.argv[1])["pick"]

class Portal:
    def get_unique_name(self): return ":1.37"
    def signal_subscribe(self, name, interface, signal, path, arg, flags, callback):
        assert signal == "Response"
        self.path, self.callback = path, callback
    def call_sync(self, name, path, interface, method, params, *rest):
        parent, title, opts = params.unpack()
        assert method == "OpenFile" and opts["multiple"] and title == "Send files"
        assert self.path == path + "/request/1_37/" + opts["handle_token"]
        reply = GLib.Variant("(ua{sv})", (self.status, {
            "uris": GLib.Variant("as", ["file:///one%0Atwo.txt", "file:///three.txt"])
        }))
        GLib.idle_add(lambda: self.callback(self, name, self.path, interface, "Response", reply))
        return GLib.Variant("(o)", (self.path,))

bus = Portal()
bus.status = 0
assert pick(bus, "Send files") == ["file:///one%0Atwo.txt", "file:///three.txt"]
bus.status = 1
assert pick(bus, "Send files") == []
bus.status = 2
try:
    pick(bus, "Send files")
except ValueError:
    pass
else:
    raise AssertionError("portal failure mistaken for a selection")
`, picker], { cwd: dir, timeout: 5000, env: { HOME: dir, DBUS_SESSION_BUS_ADDRESS: "unix:path=" + dir + "/offline" } })
  assert.equal(result.status, 0, String(result.stderr))
})
