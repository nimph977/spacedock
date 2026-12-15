import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync, spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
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
  for (const name of ["mktemp", "mkdir", "rm", "cp", "stat", "mv"])
    symlinkSync("/usr/bin/" + name, join(bin, name))
  function stub(name, script) {
    writeFileSync(join(bin, name), "#!/bin/bash\nset -eu\n" + script, { mode: 0o700 })
  }
  stub("omarchy-notification-send", 'echo "$1" >> notified')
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
    const result = spawnSync("/bin/bash", [send, "--notify", "preparation failed", "peer.example", ...paths], {
      cwd: dir, env: { PATH: bin, HOME: dir, TMPDIR: tmp, code }, encoding: "utf8", timeout: 5000
    })
    assert.ifError(result.error)
    assert.deepEqual(readdirSync(tmp), [])
    return result.status
  }
  return { dir, folder, file, run, sent: join(dir, "sent") }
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

test("Taildrop propagates sender failure and removes temporary archives", t => {
  const { folder, run, sent, dir } = taildrop(t)
  assert.equal(run([folder], 7), 7)
  assert.equal(existsSync(join(dir, "notified")), false)
  assert.ok(existsSync(sent))
})
