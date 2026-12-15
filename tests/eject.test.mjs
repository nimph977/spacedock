import { test } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const script = fileURLToPath(new URL("../scripts/eject.py", import.meta.url))
const disk = "/dev/fake", backing = disk + "1", clear = "/dev/mapper/luks-fake"
const target = "/run/media/u/test data"
const node = (path, type, id, mountpoint, children = []) => ({
  path, type, "maj:min": id, hotplug: type === "disk", mountpoints: [mountpoint], children,
  "disk-seq": type === "disk" ? 71 : null
})
const diskTree = parts => JSON.stringify({ blockdevices: [node(disk, "disk", "8:0", null, parts)] })
const tree = children => diskTree([node(backing, "part", "8:1", null, children)])
const table = mounts => JSON.stringify({ filesystems: [
  { source: "rootfs", target: "/", "maj:min": "0:1" }, ...mounts
] })

// No system binaries on PATH, even when a stub is missing. The fake volume
// is listed by mapper name in lsblk and by the kernel alias in findmnt.
function eject(t, scenario = "", overrides = {}) {
  const cwd = mkdtempSync(join(tmpdir(), "spacedock-eject-"))
  t.after(() => rmSync(cwd, { recursive: true, force: true }))
  function stub(name, code) {
    writeFileSync(join(cwd, name), '#!/bin/bash\nset -eu\necho "' + name + ' $*" >> log\n' + code, { mode: 0o700 })
  }
  stub("lsblk", `
    if [[ -f powered ]]; then
      echo "$retry"
    elif [[ -f locked || -f second ]]; then
      [[ $scenario == late-lsblk ]] && exit 1
      echo "$after"
    elif [[ -f unmounted ]]; then
      echo "$middle"
    elif [[ -f probed ]]; then
      echo "$recheck"
    else
      : > probed
      [[ $scenario == bad-tree ]] && { echo '{}'; exit 0; }
      echo "$before"
      [[ $scenario != lsblk ]]
    fi
  `)
  stub("findmnt", `
    [[ $scenario == findmnt ]] && exit 1
    [[ $scenario == empty ]] && exit 0
    [[ $scenario == bad-mounts ]] && { echo 'garbage'; exit 0; }
    [[ $scenario == late-findmnt && -f unmounted ]] && exit 1
    if [[ $scenario == two && -f unmounted && ! -f second ]]; then
      echo "$remaining"
    elif [[ ! -f unmounted || $scenario == busy || ( $scenario == remount && -f locked ) ||
          ( $scenario == retry-remount && -f powered ) ]]; then
      echo "$mounted"
    else
      echo "$empty"
    fi
  `)
  stub("udisksctl", `
    case $1 in
      unmount)
        [[ $scenario == unmount ]] && exit 1
        if [[ -f unmounted ]]; then : > second; else : > unmounted; fi ;;
      lock) [[ $scenario == lock ]] && exit 1; : > locked ;;
      power-off) : > powered; [[ $scenario != unsupported && $scenario != retry-* ]] ;;
      *) exit 2 ;;
    esac
  `)
  stub("notify-send", "exit 0")
  const env = {
    PATH: cwd, HOME: cwd, scenario,
    before: tree([node(clear, "crypt", "253:0", target)]),
    middle: tree([node(clear, "crypt", "253:0", null)]), after: tree([]),
    mounted: table([{ source: "/dev/dm-0", target, "maj:min": "253:0" }]), empty: table([])
  }
  if (scenario === "two") {
    const second = { source: disk + "2", target: target + " 2", "maj:min": "8:2" }
    const partitions = (first, last) => diskTree([
      node(backing, "part", "8:1", first), node(second.source, "part", "8:2", last)
    ])
    env.before = partitions(target, second.target)
    env.middle = partitions(null, second.target)
    env.after = partitions(null, null)
    env.mounted = table([{ source: backing, target, "maj:min": "0:42" }, second])
    env.remaining = table([second])
  }
  if (scenario === "changed") env.after = env.after.replace("8:0", "9:0")
  if (scenario === "internal") env.before = env.before.replace('"hotplug":true', '"hotplug":false')
  if (scenario === "still-unlocked") env.after = env.middle
  Object.assign(env, overrides)
  env.recheck ??= env.before
  env.retry ??= env.after
  const selected = env.selected || (scenario === "two" ? backing : clear)
  const args = ["-I", "-S", script, disk, selected, scenario === "stale" ? "/old" : target, "71", "-done", "failed"]
  const result = spawnSync("/usr/bin/python3", args, { cwd, env, encoding: "utf8", timeout: 5000 })
  assert.ifError(result.error)
  const log = readFileSync(join(cwd, "log"), "utf8").trim().split("\n")
  return { status: result.status, log, actions: log.filter(line => line.startsWith("udisksctl ")) }
}

const unmount = "udisksctl unmount -b " + clear
const lock = "udisksctl lock -b " + backing
const power = "udisksctl power-off -b " + disk

test("eject verifies the unmount before locking LUKS and rechecks before power-off", t => {
  for (const scenario of ["", "unsupported"]) {
    const { status, log, actions } = eject(t, scenario)
    assert.equal(status, 0)
    assert.deepEqual(actions, [unmount, lock, power])
    for (const action of actions) {
      const index = log.indexOf(action)
      assert.match(log[index - 2], /^lsblk .*DISK-SEQ/)
      assert.match(log[index - 1], /^findmnt /)
    }
    assert.match(log.at(-1), /^notify-send .* -- -done$/)
  }
})

test("eject checks all mounted partitions and only locks encrypted volumes", t => {
  const { status, actions } = eject(t, "two")
  assert.equal(status, 0)
  assert.deepEqual(actions, ["udisksctl unmount -b " + backing, "udisksctl unmount -b " + disk + "2", power])
})

function expectFailure(result, expected, message) {
  const { status, log, actions } = result
  assert.equal(status, 1, message)
  assert.deepEqual(actions, expected, message)
  assert.match(log.at(-1), /^notify-send .* -u critical -- failed$/, message)
  assert.ok(log.every(line => !line.includes("-done")), message)
}

test("eject refuses active mappings before unmount, before lock and after failed power-off", t => {
  for (const type of ["raid1", "lvm", "dm", "mpath", "unknown"]) {
    const mapping = node("/dev/active", type, "9:0", null)
    const other = node(disk + "2", "part", "8:2", null, [mapping])
    const mapped = point => diskTree([node(backing, "part", "8:1", null,
      [node(clear, "crypt", "253:0", point)]), other])
    expectFailure(eject(t, "", { before: mapped(target) }), [], type)
    expectFailure(eject(t, "", { middle: mapped(null) }), [unmount], type)
    expectFailure(eject(t, "retry-mapping", { retry: tree([mapping]) }), [unmount, lock, power], type)
  }
})

test("eject stops if another partition changes mounts or identity between unmounts", t => {
  for (const [mountpoint, id] of [["/home", "8:2"], ["/new", "8:2"], [target + " 2", "8:3"]]) {
    const second = node(disk + "2", "part", id, mountpoint)
    const middle = diskTree([node(backing, "part", "8:1", null), second])
    const remaining = table([{ source: second.path, target: mountpoint, "maj:min": id }])
    expectFailure(eject(t, "two", { middle, remaining }), ["udisksctl unmount -b " + backing], mountpoint)
  }
  const remaining = table([{ source: disk + "2", target: target + " 2", "maj:min": "8:3" }])
  expectFailure(eject(t, "two", { remaining }), ["udisksctl unmount -b " + backing], "findmnt changed identity")
})

test("eject never locks a changed backing device, mapping or disk, even at a reused device number", t => {
  const middle = tree([node(clear, "crypt", "253:0", null)])
  for (const changed of [middle.replace("8:1", "8:7"), middle.replace("253:0", "253:1"),
    middle.replace(backing, disk + "4"), middle.replace("71", "72"), tree([])]) {
    expectFailure(eject(t, "", { middle: changed }), [unmount], changed)
  }
  const before = tree([node(clear, "crypt", "253:0", target)])
  expectFailure(eject(t, "", { before: before.replace("71", "null") }), [], "missing disk sequence")
  expectFailure(eject(t, "", { before: before.replace("71", "72") }), [], "replaced after opening menu")
  expectFailure(eject(t, "", { recheck: before.replace("71", "72") }), [], "changed before first unmount")
  expectFailure(eject(t, "retry-change", { retry: tree([]).replace("71", "72") }), [unmount, lock, power], "reused disk")
})

test("eject rejects ambiguous or invalid device and mount information before use", t => {
  const clearNode = node(clear, "crypt", "253:0", target)
  const before = tree([clearNode])
  for (const bad of [before.replace("8:1", "8:0"), before.replace(backing, disk),
    before.replace("[null]", '["[SWAP]"]'), before.replace("[null]", "null"),
    tree([clearNode, node("/dev/mapper/second", "crypt", "253:1", null)])]) {
    expectFailure(eject(t, "", { before: bad }), [], bad)
  }
  const mounted = table([{ source: "/dev/dm-0", target, "maj:min": null }])
  expectFailure(eject(t, "", { mounted }), [], "invalid mount identifier")
})

test("eject preserves safe-removal fallback for an unmounted plain card reader", t => {
  const before = diskTree([node(backing, "part", "8:1", target)])
  const mounted = table([{ source: backing, target, "maj:min": "8:1" }])
  const { status, actions, log } = eject(t, "unsupported", { before, mounted, middle: tree([]), selected: backing })
  assert.equal(status, 0)
  assert.deepEqual(actions, ["udisksctl unmount -b " + backing, power])
  assert.match(log[log.indexOf(power) + 1], /^lsblk /)
})

test("eject fails closed on bad probes, stale mounts and incomplete removal", t => {
  for (const [scenario, expected] of [
    ["lsblk", []], ["bad-tree", []], ["findmnt", []], ["empty", []], ["bad-mounts", []], ["stale", []],
    ["internal", []], ["changed", [unmount, lock]],
    ["unmount", [unmount]], ["busy", [unmount]], ["late-findmnt", [unmount]],
    ["lock", [unmount, lock]], ["late-lsblk", [unmount, lock]], ["still-unlocked", [unmount, lock]],
    ["remount", [unmount, lock]], ["retry-remount", [unmount, lock, power]]
  ]) {
    expectFailure(eject(t, scenario), expected, scenario)
  }
})
