import { test } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

const source = readFileSync(new URL("../AppResolver.js", import.meta.url), "utf8").replace(".pragma library", "")
const module = { exports: {} }
new Function("module", source)(module)
const { create } = module.exports

function resolver(entries, heuristicLookup = () => null) {
  return create({ applications: { values: entries }, heuristicLookup })
}

test("grid removal targets the file with the confirmed label even for ids ending in .desktop", () => {
  const host = readFileSync(new URL("../AppGridHost.qml", import.meta.url), "utf8")
  const body = host.match(/function remove\(id, name\) \{[^}]+\}/)[0]
  const chat = ["org.telegram.desktop.desktop", "Chat"]
  const other = ["org.telegram.desktop", "Other"]
  const tool = ["My Tool.desktop", "Tool"]
  for (const entries of [[chat], [other], [tool], [chat, other, tool]]) {
    const calls = []
    const sourceLibrary = {
      remove(id, name) {
        // Omarchy adds the suffix only when it is absent.
        const file = id.endsWith(".desktop") ? id : id + ".desktop"
        assert.equal(new Map(entries).get(file), name)
        calls.push([file, name])
      }
    }
    const remove = new Function("host", "return " + body)({ sourceLibrary })
    for (const [file, name] of entries) remove(file.slice(0, -8), name)
    assert.deepEqual(calls, entries)
  }
})

function appEnvironment(dir) {
  return {
    HOME: dir, TMPDIR: dir, XDG_RUNTIME_DIR: dir, XDG_CONFIG_HOME: dir, XDG_CACHE_HOME: dir,
    XDG_DATA_HOME: dir, XDG_DATA_DIRS: join(dir, "system"), PATH: "/usr/bin", LANG: "C.UTF-8",
    GIO_USE_VFS: "local", DBUS_SESSION_BUS_ADDRESS: "unix:path=" + join(dir, "no-bus"),
    QT_QPA_PLATFORM: "offscreen", QS_NO_CRASH_HANDLER: "1", QS_DISABLE_FILE_WATCHER: "1"
  }
}

test("a stack keeps a failed refresh only for the same app", t => {
  if (!existsSync("/usr/bin/quickshell")) return t.skip("requires quickshell")
  const dir = mkdtempSync(join(tmpdir(), "spacedock-icons-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  for (const file of ["IconStack.qml", "SmoothIcon.qml", "Bounce.qml"])
    copyFileSync(new URL("../" + file, import.meta.url), join(dir, file))
  copyFileSync(new URL("icons.qml", import.meta.url), join(dir, "shell.qml"))
  mkdirSync(join(dir, "Commons"))
  writeFileSync(join(dir, "Commons/qmldir"), "module qs.Commons\nsingleton Style 1.0 Style.qml\n")
  writeFileSync(join(dir, "Commons/Style.qml"), "pragma Singleton\nimport QtQuick\nQtObject { property var spacing: ({ sm: 2 }) }")
  writeFileSync(join(dir, "AgentBadge.qml"), "import QtQuick\nItem { property bool motion; property int size; property int pulseMargin: 0 }")
  writeFileSync(join(dir, "A.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="16"/></svg>')
  const result = spawnSync("quickshell", ["--no-color", "--path", dir], {
    cwd: dir, env: appEnvironment(dir), timeout: 5000, encoding: "utf8"
  })
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.doesNotMatch(log, /(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/)
  assert.match(log, /STACK-OK/)
})

test("live desktop metadata follows edits, executable installs, XDG fallback and directory replacement", t => {
  for (const bin of ["quickshell", "inotifywait", "python3"])
    if (!existsSync("/usr/bin/" + bin)) return t.skip("requires " + bin)
  const dir = mkdtempSync(join(tmpdir(), "spacedock-apps-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const env = appEnvironment(dir)
  if (spawnSync("/usr/bin/python3", ["-I", "-c", "from gi.repository import GioUnix"], { env }).status !== 0)
    return t.skip("requires python-gobject")
  mkdirSync(join(dir, "scripts"))
  for (const file of ["AppCatalog.qml", "AppResolver.js", "AppDrop.qml", "LatestProcess.qml", "scripts/desktop-entries.py"])
    copyFileSync(new URL("../" + file, import.meta.url), join(dir, file))
  copyFileSync(new URL("apps.qml", import.meta.url), join(dir, "shell.qml"))
  const name = "org.spacedock.CatalogTest.desktop"
  function write(path, value) {
    writeFileSync(path, [
      "[Desktop Entry]", "Type=Application", "Name=" + value, "Icon=" + value,
      "Exec=/usr/bin/false --app-id=app-" + value, "StartupWMClass=chrome-" + value + "__home-Default", ""
    ].join("\n"))
  }
  for (const root of [dir, env.XDG_DATA_DIRS]) mkdirSync(join(root, "applications"), { recursive: true })
  write(join(dir, "applications", name), "old")
  write(join(env.XDG_DATA_DIRS, "applications", name), "fallback")
  for (const value of ["modified", "replaced", "after"]) write(join(dir, value), value)
  mkdirSync(join(dir, "replacement"))
  write(join(dir, "replacement", name), "swapped")
  write(join(dir, "replacement", "Added.desktop"), "added")
  mkdirSync(join(dir, "bin"))
  const tui = [
    "[Desktop Entry]", "Type=Application", "Name=Viewer", "Terminal=true", "StartupWMClass=MyViewer",
    'Exec=/usr/bin/false 25%% --open=%f --name=%c %U "two words" "$(touch unexpected)"', "Icon=initial", ""
  ].join("\n")
  writeFileSync(join(dir, "applications/Viewer.desktop"), tui)
  writeFileSync(join(dir, "icon"), tui.replace("initial", "other"))
  writeFileSync(join(dir, "unavailable"), tui.replace("/usr/bin/false", join(dir, "bin/new-executable")))
  writeFileSync(join(dir, "bin/stub"), "#!/bin/sh\nexit 1\n", { mode: 0o700 })
  const local = "[Desktop Entry]\nType=Application\nName=Local\nTerminal=true\nExec=fixture-login-editor --before\n"
  writeFileSync(join(dir, "applications/Editor.desktop"), local)
  writeFileSync(join(dir, "edited-editor"), local.replace("--before", "--after"))
  writeFileSync(join(env.XDG_DATA_DIRS, "applications/Editor.desktop"),
    local.replace("Local", "System").replace("fixture-login-editor", "/usr/bin/true"))
  const result = spawnSync("quickshell", ["--no-color", "--path", dir], {
    cwd: dir, env, timeout: 12000, encoding: "utf8"
  })
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.doesNotMatch(log, /(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:/)
  assert.equal(existsSync(join(dir, "unexpected")), false)
  assert.match(log, /APP-RESTORED/)
  const samples = [...log.matchAll(/APP-RESULT (\d+) (\w+) (\w+) (\d+)/g)]
  assert.deepEqual(samples.map(([, , label, icon]) => [label, icon]), [
    ["old", "old"], ["modified", "modified"], ["replaced", "replaced"], ["fallback", "fallback"],
    ["swapped", "swapped"], ["after", "after"]
  ], log)
  for (let i = 1; i < samples.length; ++i) assert.ok(+samples[i][4] > +samples[i - 1][4], log)
})

test("edited classes match case-insensitively without keeping a stale or ambiguous claim", () => {
  const old = { id: "Viewer", startupClass: "MyViewer", command: ["viewer"] }
  const desktop = { applications: { values: [old] }, heuristicLookup: () => old }
  const changed = { ...old, startupClass: "OtherClass", command: ["new"] }
  const key = create(desktop, { Viewer: changed })
  assert.equal(key("myviewer"), "myviewer")
  assert.equal(key("OTHERclass"), "Viewer")
  desktop.heuristicLookup = () => null
  assert.equal(create(desktop, { Viewer: changed })("otherclass"), "Viewer")
  const second = { ...changed, id: "Duplicate", startupClass: "otherclass" }
  assert.equal(create(desktop, { Viewer: changed, Duplicate: second })("otherclass"), "otherclass")
})

test("the TUI launcher passes the same literal argv before and after a desktop edit", () => {
  const dock = readFileSync(new URL("../Spacedock.qml", import.meta.url), "utf8")
  const body = dock.match(/  function launch\(key\) \{[\s\S]*?\n  \}/)[0]
  const command = ["viewer", "25%", "--open=", "--name=", "%f", "$(touch unexpected)", "two words"]
  const original = { id: "Viewer", runInTerminal: true, command }
  const calls = []
  for (const app of [original, { ...original, revision: 1 }]) {
    const launch = new Function("root", "Util", "DesktopEntries", "return " + body)(
      { entry: () => app }, { execArgv: argv => calls.push(argv) }, { byId: () => original })
    launch("Viewer")
  }
  assert.deepEqual(calls, Array(2).fill(["omarchy-launch-tui", ...command]))
})

test("Quickshell owns exact classes, including shared web hosts and JetBrains IDEs", () => {
  const gmail = { id: "Gmail", startupClass: "chrome-mail.google.com__-Default" }
  const work = { id: "Work", startupClass: "chrome-mail.google.com__mail_u_1-Default" }
  const idea = { id: "jetbrains-idea-ce", startupClass: "jetbrains-idea" }
  const goland = { id: "jetbrains-goland", startupClass: "jetbrains-goland" }
  const entries = [work, gmail, goland, idea]
  const key = resolver(entries, id => entries.find(e => e.startupClass === id))
  assert.equal(key(gmail.startupClass), "Gmail")
  assert.equal(key(idea.startupClass), "jetbrains-idea-ce")
  assert.equal(key("jetbrains"), "jetbrains")
  assert.equal(key("chrome-mail.google.com__compose-Default"), "chrome-mail.google.com__compose-Default")
})

test("only a unique launcher on the entire web host owns another path", () => {
  const zoom = { id: "Zoom", startupClass: "chrome-app.zoom.us__wc_home-Default" }
  const meeting = "chrome-app.zoom.us__wc_join_123-Default"
  const key = resolver([zoom, { id: "Browser", command: ["browser", "https://app.zoom.us"] }])
  assert.equal(key(meeting), "Zoom")
  for (const id of ["chrome-zoom.us__wc-Default", "chrome-app.zoom.us.example__-Default",
    "chrome-app.zoom.us", "app.zoom.us", "google-chrome", "chrome-__wc-Default"])
    assert.equal(key(id), id)

  const malformed = resolver([{ id: "Broken", startupClass: "chrome-https___app.zoom.us-Default" }])
  assert.equal(malformed("chrome-https___mail.example-Default"), "chrome-https___mail.example-Default")

  const other = { id: "Personal", startupClass: "chrome-app.zoom.us__personal-Default" }
  const third = { id: "Work", startupClass: "chrome-app.zoom.us__work-Default" }
  for (const entries of [[zoom, other], [other, zoom], [other, zoom, third]])
    assert.equal(resolver(entries)(meeting), meeting)
})

test("single-label web hosts require a valid and unambiguous Chromium class", () => {
  const site = { id: "Work", startupClass: "chrome-intranet__home-Default" }
  const other = { id: "HR", startupClass: "chrome-intranet__hr-Default" }
  const meeting = "chrome-INTRANET__meeting-Default"
  assert.equal(resolver([site])(meeting), "Work")
  assert.equal(resolver([site, other])(meeting), meeting)
  for (const host of ["", "-host", "host-", "a..b", "host_name", "https_", "http_", ".local"]) {
    const id = "chrome-" + host + "__page-Default"
    assert.equal(resolver([{ ...site, startupClass: "chrome-" + host + "__home-Default" }])(id), id)
  }
})

test("Omarchy terminal commands use the basename and exact app-id flags take priority", () => {
  const nvim = { id: "Neovim", command: ["/usr/bin/nvim", "-f"], runInTerminal: true }
  const cli = { id: "CLI", command: ["xdg-terminal-exec", "--app-id=org.omarchy.nvim", "-e", "nvim"] }
  const key = resolver([nvim, { id: "GUI", command: ["nvim"], runInTerminal: false },
    { id: "Other", command: ["terminal", "--app-id", "org.example.Tool"] },
    { id: "Echo", command: ["echo", "message --app-id=demo"] }])
  assert.equal(key("org.omarchy.nvim"), "Neovim")
  assert.equal(key("org.example.Tool"), "Other")
  for (const id of ["nvim", "org.omarchy.nvi", "org.example.Toolbox", "demo"])
    assert.equal(key(id), id)
  assert.equal(resolver([nvim, cli])("org.omarchy.nvim"), "CLI")
  assert.equal(resolver([cli], () => nvim)("org.omarchy.nvim"), "Neovim")
  assert.equal(resolver([cli, { ...cli, id: "Other CLI" }, nvim])("org.omarchy.nvim"), "org.omarchy.nvim")
  assert.equal(resolver([nvim, { ...nvim, id: "Vim" }])("org.omarchy.nvim"), "org.omarchy.nvim")
})

test("Steam shortcuts match the full game number from a launch argument, id or icon", () => {
  const key = resolver([
    { id: "Portal", command: ["steam", "steam://rungameid/400"], icon: "steam_icon_99" },
    { id: "Portal 2", command: ["flatpak", "run", "com.valvesoftware.Steam", "steam://run/620//"] },
    { id: "Dota", command: ["/usr/bin/steam", "-applaunch", "570"] },
    { id: "Counter-Strike", icon: "/games/steam_icon_730.png" },
    { id: "steam_icon_440" },
    { id: "Invalid", command: ["steam", "steam://run/123oops"] },
    { id: "Unknown", icon: "unrelated_steam_icon_23" }
  ])
  assert.equal(key("steam_app_400"), "Portal")
  assert.equal(key("steam_icon_620"), "Portal 2")
  assert.equal(key("steam_app_570"), "Dota")
  assert.equal(key("steam_app_730"), "Counter-Strike")
  assert.equal(key("steam_app_440"), "steam_icon_440")
  for (const id of ["steam_app_40", "steam_app_99", "steam_app_123", "steam_app_23", "steam_app_730x"])
    assert.equal(key(id), id)
})

test("Flatpak -applaunch belongs only to a game launched by Steam itself", () => {
  const command = ["flatpak", "run", "com.valvesoftware.Steam", "-applaunch", "400"]
  const game = { id: "Portal", command }
  const client = { id: "com.valvesoftware.Steam" }
  assert.equal(resolver([game], () => client)("steam_app_400"), "Portal")
  assert.equal(resolver([game], () => game)("steam"), "steam")
  assert.equal(resolver([{ ...client, command }])("steam_app_400"), "steam_app_400")
  const options = ["--branch=stable", "--arch=x86_64", "--command=/app/bin/steam", "--file-forwarding"]
  for (const flags of [options, ["--arch", "x86_64", "--command", "steam", "--branch", "stable"]]) {
    const args = ["/usr/bin/flatpak", "run", ...flags, ...command.slice(2)]
    assert.equal(resolver([{ ...game, command: args }])("steam_app_400"), "Portal")
  }
  for (const args of [command.with(0, "myflatpak"), command.with(1, "list"),
    command.with(2, "com.valvesoftware.Steam.Other"), command.with(4, "400x"),
    ["flatpak", "run", ...options, "org.example.Other", ...command.slice(2)],
    ["flatpak", "run", ...options, ...command.with(2, "com.valvesoftware.Steam.Other").slice(2)],
    ["flatpak", "run", "--command", ...command.slice(2)],
    ["flatpak", "run", "--unknown=steam", ...command.slice(2)],
    [...command.slice(0, 3), "unrelated", ...command.slice(3)]])
    assert.equal(resolver([{ ...game, command: args }])("steam_app_400"), "steam_app_400")
})

test("Steam games and the client cannot claim one another, even via a misleading class", () => {
  const game = { id: "Portal", icon: "steam_icon_400" }
  for (const client of [{ id: "steam" }, { id: "com.valvesoftware.Steam" }]) {
    const key = resolver([client, game], id => id === "steam" ? game : client)
    assert.equal(key("steam"), "steam")
    assert.equal(key("steam_app_400"), "Portal")
    assert.equal(key("steam_app_620"), "steam_app_620")
    assert.equal(resolver([client, game], () => client)("steam"), client.id)
    assert.equal(resolver([{ ...client, icon: game.icon }])("steam_app_400"), "steam_app_400")
  }
  assert.equal(resolver([game], () => game)("steam_app_620"), "steam_app_620")
  assert.equal(resolver([game, { ...game, id: "Duplicate" }])("steam_app_400"), "steam_app_400")
})

test("one lazy index per revision, including bounded misses and same-size replacements", () => {
  let scans = 0, lookups = 0
  let entries = [{ id: "Mail", startupClass: "chrome-mail.example__-Default" }]
  const desktop = {
    applications: { get values() { scans++; return entries } },
    heuristicLookup(id) { lookups++; return entries.find(e => e.startupClass === id) }
  }
  const inbox = "chrome-mail.example__-Default"
  const compose = "chrome-mail.example__compose-Default"
  const key = create(desktop)
  assert.equal(key(inbox), "Mail")
  assert.equal(key(inbox), "Mail")
  assert.equal(scans, 0)
  for (let n = 0; n < 100; n++) {
    assert.equal(key(compose), "Mail")
    assert.equal(key("org.omarchy.nvim"), "org.omarchy.nvim")
    assert.equal(key("constructor"), "constructor")
  }
  assert.equal(lookups, 4)
  assert.equal(scans, 1)
  // One-off window classes must not accumulate for the lifetime of the shell.
  for (let n = 0; n < 600; n++) key("temporary-" + n)
  assert.equal(key("temporary-599"), "temporary-599")
  assert.equal(lookups, 604)
  assert.equal(key(compose), "Mail")
  assert.equal(lookups, 605)
  assert.equal(scans, 1)
  entries = [{ id: "Neovim", command: ["nvim"], runInTerminal: true }]
  const refreshed = create(desktop)
  assert.equal(refreshed(inbox), inbox)
  assert.equal(refreshed(compose), compose)
  assert.equal(refreshed("org.omarchy.nvim"), "Neovim")
  assert.equal(scans, 2)
})
