import { describe, test } from "node:test"
import assert from "node:assert/strict"
import { execFile, spawn, spawnSync } from "node:child_process"
import { once } from "node:events"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { setTimeout as delay } from "node:timers/promises"
import { fileURLToPath } from "node:url"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)
const root = fileURLToPath(new URL("../../", import.meta.url))
const commons = "/usr/share/omarchy/shell/Commons"

describe("live popups", { concurrency: 4 }, () => {
  test("Quickshell opens and releases Spacedock popups on a private Wayland display",
    t => runShell(t, "shell.qml"))

  test("Quick Look keeps text readable above a nearly full-width folder on a portrait display",
    t => runShell(t, "shell.qml", "540x960"))

  test("the full dock watches a nested folder and desktop entries through the same process",
    t => runShell(t, "services.qml"))

  test("Omarchy's grid handles a removed screen, exact desktop ids and late edits",
    t => runShell(t, "grid.qml"))

  for (const lang of ["en", "pl"])
    test(`appearance controls, About links and folder pinning in ${lang}`,
      t => runShell(t, "appearance.qml", "1280x720", lang))
})

async function runShell(t, fixture, mode = "1280x720", lang = "en") {
  for (const path of ["/usr/bin/sway", "/usr/bin/quickshell", commons]) {
    if (!existsSync(path)) return t.skip("requires " + path)
  }

  const dir = mkdtempSync(join(tmpdir(), "sd-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  copyFileSync(new URL(fixture, import.meta.url), join(dir, "shell.qml"))
  symlinkSync(commons, join(dir, "Commons"))
  mkdirSync(join(dir, "Dock"))
  for (const name of readdirSync(root).filter(name => /\.(qml|js)$/.test(name))) {
    symlinkSync(join(root, name), join(dir, "Dock", name))
  }

  // No inherited display, Hyprland signature, session bus or user config.
  // Commons.Style polls hyprctl at startup. Give it a no-op in a private PATH.
  const env = {
    HOME: dir, TMPDIR: dir, XDG_RUNTIME_DIR: dir, PATH: join(dir, "bin"), TEST_MODE: mode,
    DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus"), LANG: "C.UTF-8"
  }
  mkdirSync(env.PATH)
  for (const name of ["uname", "fc-match"]) symlinkSync("/usr/bin/" + name, join(env.PATH, name))
  symlinkSync("/usr/bin/true", join(env.PATH, "hyprctl"))
  if (fixture !== "shell.qml") {
    if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
    if (spawnSync("/usr/bin/python3", ["-I", "-c", "from gi.repository import GioUnix"], { env }).status !== 0)
      return t.skip("requires python-gobject")
    for (const name of ["scripts", "i18n", "icons"])
      symlinkSync(join(root, name), join(dir, "Dock", name))
    for (const tool of ["timeout", "cp", "mv", "bash", "sh", "inotifywait", "mkdir", "rmdir", "readlink", "python3", "sort"])
      symlinkSync("/usr/bin/" + tool, join(env.PATH, tool))
    env.XDG_DATA_HOME = join(dir, "data")
    env.XDG_DATA_DIRS = join(dir, "system")
    env.GIO_USE_VFS = "local"
    for (const folder of [".config/omarchy", "Downloads/Sub", "Other", "data/applications"])
      mkdirSync(join(dir, folder), { recursive: true })
    const app = "[Desktop Entry]\nType=Application\nName=Test\nExec=/usr/bin/true\nIcon="
    writeFileSync(join(dir, "data/applications/Fixture.desktop"), app + "original\n")
    writeFileSync(join(dir, "edited"), app + "updated\n")
    writeFileSync(join(dir, "replacement"), app + "replaced\n")
    writeFileSync(join(dir, "swapped"), app + "swapped\n")
    writeFileSync(join(dir, "Downloads/Sub/first"), "ok")
    writeFileSync(join(dir, "Other/last"), "ok")
    writeFileSync(join(dir, ".config/omarchy/spacedock.json"), JSON.stringify({
      trash: false, drives: false, tailnet: false, agentStatus: false, agentIcons: false,
      driveFolder: { sort: "kind", extra: { custom: true } },
      folders: [{ path: "~/Downloads", display: "stack" }, { path: "~/Other" }]
    }))
  }
  if (fixture === "appearance.qml") {
    symlinkSync("/usr/bin/true", join(env.PATH, "omarchy"))
    env.TEST_LANGUAGE = lang
    writeFileSync(join(dir, ".config/omarchy/language"), lang)
    writeFileSync(join(env.PATH, "xdg-open"), '#!/bin/sh\necho "$@" >> "$HOME/links"\n', { mode: 0o700 })
    mkdirSync(join(dir, "New folder "))
  }
  if (fixture === "grid.qml") {
    if (!existsSync("/usr/bin/swaymsg")) return t.skip("requires swaymsg")
    const shell = "/usr/share/omarchy/shell"
    for (const name of ["Ui", "plugins/dock/AppGrid.qml", "services/AppLibrary.qml", "services/AppSearch.js"])
      if (!existsSync(join(shell, name))) return t.skip("requires Omarchy's " + name)
    symlinkSync(join(shell, "Ui"), join(dir, "Ui"))
    env.OMARCHY_PATH = dir
    env.DBUS_SYSTEM_BUS_ADDRESS = env.DBUS_SESSION_BUS_ADDRESS
    for (const tool of ["env", "awk"]) symlinkSync("/usr/bin/" + tool, join(env.PATH, tool))
    for (const tool of ["omarchy-launch-versions", "find"])
      symlinkSync("/usr/bin/true", join(env.PATH, tool))
    mkdirSync(join(dir, "shell/services"), { recursive: true })
    writeFileSync(join(dir, "shell/services/desktop-entries.sh"), "#!/bin/sh\nexit 0\n", { mode: 0o700 })
    const app = "[Desktop Entry]\nType=Application\nExec=/usr/bin/true\nName="
    writeFileSync(join(dir, "data/applications/org.telegram.desktop.desktop"), app + "Chat\nIcon=chat\n")
    writeFileSync(join(dir, "other-app"), app + "Other\nIcon=other\n")
    const icon = join(dir, "changed.svg")
    writeFileSync(icon, '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="16"/></svg>')
    writeFileSync(join(dir, "edited"), app + "Updated\nIcon=" + icon + "\nGenericName=Painter\nKeywords=canvas;\nComment=Illustrator\n")
    writeFileSync(join(dir, "later"), app + "Renamed\nIcon=latest\n")

    // Nothing outside this artificial login profile can resolve the editor.
    env.MALLOC_CONF = "dirty_decay_ms:1000"
    mkdirSync(join(dir, "login"))
    writeFileSync(join(dir, ".bash_profile"), 'export PATH="$HOME/login:$PATH"\n')
    rmSync(join(env.PATH, "bash"))
    writeFileSync(join(env.PATH, "bash"), [
      "#!/bin/sh", '[ "$1" = -lc ] || exec /usr/bin/bash "$@"', '. "$HOME/.bash_profile"',
      "shift", 'exec /usr/bin/bash --noprofile --norc -c "$@"'
    ].join("\n"), { mode: 0o700 })
    writeFileSync(join(env.PATH, "omarchy-launch-tui"), '#!/bin/sh\nexec "$@"\n', { mode: 0o700 })
    writeFileSync(join(env.PATH, "touch"), '#!/bin/sh\n: > "$HOME/unexpected"\n', { mode: 0o700 })
    writeFileSync(join(dir, "login/editor"), [
      "#!/usr/bin/python3 -I", "import json, os, sys",
      "with open(os.environ['HOME'] + '/launched', 'a') as f:",
      "    print(json.dumps([os.getenv('MALLOC_CONF'), *sys.argv[1:]]), file=f)"
    ].join("\n"), { mode: 0o700 })
    writeFileSync(join(dir, "launched"), "")
    const tui = "[Desktop Entry]\nType=Application\nName=Editor\nTerminal=true\nExec=editor -f %F"
    writeFileSync(join(dir, "data/applications/Editor.desktop"), tui + "\n")
    writeFileSync(join(dir, "edited-tui"), tui + ' "two words" "$(touch unexpected)"\n')
  }
  writeFileSync(join(dir, "sway.conf"), "xwayland disable\nswaybg_command -\noutput * mode " + mode + "\n")
  const sway = spawn("/usr/bin/sway", ["-c", join(dir, "sway.conf")], {
    cwd: dir, timeout: 15000, env: { ...env, WLR_BACKENDS: "headless", WLR_RENDERER: "pixman",
      WLR_HEADLESS_OUTPUTS: fixture === "grid.qml" ? "2" : "1", WLR_LIBINPUT_NO_DEVICES: "1" }
  })
  let log = ""
  sway.stderr.on("data", data => { log += data })
  const exited = once(sway, "exit")
  try {
    let socket
    for (let i = 0; i < 150 && sway.exitCode === null; i++) {
      const sockets = readdirSync(dir, { withFileTypes: true }).filter(entry => entry.isSocket())
      socket = sockets.find(entry => /^wayland-\d+$/.test(entry.name))
      const ipc = sockets.find(entry => entry.name.startsWith("sway-ipc."))
      if (ipc) env.SWAYSOCK = join(dir, ipc.name)
      if (socket && (fixture !== "grid.qml" || env.SWAYSOCK)) break
      await delay(20)
    }
    assert.ok(socket, "Headless Sway failed to start\n" + log)
    if (fixture === "grid.qml") assert.ok(env.SWAYSOCK, "Missing private Sway socket")
    let status = 0, stdout = "", stderr = "", reason = ""
    try {
      ({ stdout, stderr } = await execFileAsync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
        cwd: dir, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
        env: { ...env, WAYLAND_DISPLAY: socket.name, QT_QPA_PLATFORM: "wayland",
          QT_QUICK_BACKEND: "software", QS_DISABLE_FILE_WATCHER: "1" }
      }))
    } catch (err) {
      status = err.code ?? 1
      stdout = err.stdout ?? ""
      stderr = err.stderr ?? ""
      reason = err.signal || err.message || ""
    }
    log += stdout + stderr
    assert.equal(status, 0, reason + "\n" + log)
    // Sway lacks Hyprland's focus-grab protocol. QML diagnostics are failures.
    assert.doesNotMatch(log, /(?:WARN|ERROR).*\.qml[: ]|(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/)
    assert.match(log, /SPACEDOCK_POPUPS_OK/)
    if (fixture === "appearance.qml") {
      assert.deepEqual(readFileSync(join(dir, "links"), "utf8").trim().split("\n").sort(),
        ["https://github.com/priard/spacedock", "https://x.com/priard"])
      const saved = JSON.parse(readFileSync(join(dir, ".config/omarchy/spacedock.json"), "utf8"))
      assert.equal(saved.density, "dense")
      assert.equal(saved.border, false)
      assert.deepEqual(saved.folders, [{ path: "~/Downloads", display: "stack" }, { path: "~/Other" },
        { path: join(dir, "New folder ") }])
      assert.deepEqual(readdirSync(join(dir, "New folder ")), [])
    }
    if (fixture === "grid.qml") {
      assert.match(log, /Grid drop failed .*test drop failure/)
      assert.match(log, /Grid drag cleanup failed .*test cleanup failure/)
      const saved = JSON.parse(readFileSync(join(dir, ".config/omarchy/spacedock.json"), "utf8"))
      assert.deepEqual(saved.pins, { 1: ["Fixture"] })
      const calls = readFileSync(join(dir, "launched"), "utf8").trim().split("\n").map(line => JSON.parse(line))
      assert.deepEqual(calls, [[null, "-f"], [null, "-f", "two words", "$(touch unexpected)"]])
      assert.equal(existsSync(join(dir, "unexpected")), false)
    }
    if (fixture === "services.qml") {
      const saved = JSON.parse(readFileSync(join(dir, ".config/omarchy/spacedock.json"), "utf8"))
      assert.deepEqual(saved.driveFolder, { sort: "kind", extra: { custom: true }, view: "grid" })
    }
  } finally {
    sway.kill()
    await exited
  }
}
