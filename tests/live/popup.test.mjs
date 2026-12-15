import { test } from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { once } from "node:events"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { setTimeout as delay } from "node:timers/promises"
import { fileURLToPath } from "node:url"

const root = fileURLToPath(new URL("../../", import.meta.url))
const commons = "/usr/share/omarchy/shell/Commons"

test("Quickshell opens and releases Spacedock popups on a private Wayland display",
  t => runShell(t, "shell.qml"))

test("the full dock watches a nested folder and desktop entries through the same process",
  t => runShell(t, "services.qml"))

async function runShell(t, fixture) {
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
    HOME: dir, TMPDIR: dir, XDG_RUNTIME_DIR: dir, PATH: join(dir, "bin"),
    DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus"), LANG: "C.UTF-8"
  }
  mkdirSync(env.PATH)
  for (const name of ["uname", "fc-match"]) symlinkSync("/usr/bin/" + name, join(env.PATH, name))
  symlinkSync("/usr/bin/true", join(env.PATH, "hyprctl"))
  if (fixture === "services.qml") {
    if (!existsSync("/usr/bin/inotifywait")) return t.skip("requires inotifywait")
    if (spawnSync("/usr/bin/python3", ["-I", "-c", "from gi.repository import GioUnix"], { env }).status !== 0)
      return t.skip("requires python-gobject")
    for (const name of ["scripts", "i18n", "icons"])
      symlinkSync(join(root, name), join(dir, "Dock", name))
    for (const tool of ["timeout", "cp", "bash", "sh", "inotifywait", "mkdir", "readlink", "python3", "sort"])
      symlinkSync("/usr/bin/" + tool, join(env.PATH, tool))
    env.XDG_DATA_HOME = join(dir, "data")
    env.XDG_DATA_DIRS = join(dir, "system")
    env.GIO_USE_VFS = "local"
    for (const folder of [".config/omarchy", "Downloads/Sub", "Other", "data/applications"])
      mkdirSync(join(dir, folder), { recursive: true })
    const app = "[Desktop Entry]\nType=Application\nName=Test\nExec=/usr/bin/true\nIcon="
    writeFileSync(join(dir, "data/applications/Fixture.desktop"), app + "original\n")
    writeFileSync(join(dir, "edited"), app + "updated\n")
    writeFileSync(join(dir, "Downloads/Sub/first"), "ok")
    writeFileSync(join(dir, "Other/last"), "ok")
    writeFileSync(join(dir, ".config/omarchy/spacedock.json"), JSON.stringify({
      trash: false, drives: false, tailnet: false, agentStatus: false, agentIcons: false,
      folders: [{ path: "~/Downloads", display: "stack" }, { path: "~/Other" }]
    }))
  }
  writeFileSync(join(dir, "sway.conf"), "xwayland disable\nswaybg_command -\noutput * mode 1280x720\n")
  const sway = spawn("/usr/bin/sway", ["-c", join(dir, "sway.conf")], {
    cwd: dir, timeout: 15000, env: { ...env, WLR_BACKENDS: "headless", WLR_RENDERER: "pixman",
      WLR_HEADLESS_OUTPUTS: "1", WLR_LIBINPUT_NO_DEVICES: "1" }
  })
  let log = ""
  sway.stderr.on("data", data => { log += data })
  const exited = once(sway, "exit")
  try {
    let socket
    for (let i = 0; i < 150 && sway.exitCode === null; i++) {
      socket = readdirSync(dir, { withFileTypes: true })
        .find(entry => entry.isSocket() && /^wayland-\d+$/.test(entry.name))
      if (socket) break
      await delay(20)
    }
    assert.ok(socket, "Headless Sway failed to start\n" + log)
    const result = spawnSync("/usr/bin/quickshell", ["--no-color", "-p", dir], {
      cwd: dir, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
      env: { ...env, WAYLAND_DISPLAY: socket.name, QT_QPA_PLATFORM: "wayland",
        QT_QUICK_BACKEND: "software", QS_DISABLE_FILE_WATCHER: "1" }
    })
    log += result.stdout + result.stderr
    assert.equal(result.status, 0, (result.error || result.signal || "") + "\n" + log)
    // Sway lacks Hyprland's focus-grab protocol. QML diagnostics are failures.
    assert.doesNotMatch(log, /(?:WARN|ERROR).*\.qml[: ]|(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/)
    assert.match(log, /SPACEDOCK_POPUPS_OK/)
  } finally {
    sway.kill()
    await exited
  }
}
