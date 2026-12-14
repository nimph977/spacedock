import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

// Model.js is a QML library; drop its pragma and load it as CommonJS.
const src = readFileSync(new URL("../Model.js", import.meta.url), "utf8").replace(".pragma library", "")
const module = { exports: {} }
new Function("module", src)(module)
const M = module.exports

const win = (key, ws, extra = {}) => ({ key, ws, address: key + ws, focused: false, ...extra })

test("normalizeConfig keeps one pin per app and drops bad targets", () => {
  const c = M.normalizeConfig({ pins: { shelf: ["zen", "zen", 3], "3": ["zen", "mail"], "0": ["x"], bad: ["y"] } })
  assert.deepEqual(c.pins, { shelf: ["zen"], "3": ["mail"] })
  assert.equal(c.shelf, true)
  assert.equal(c.collapse, true)
  assert.equal(c.defaultSpaces, true)
  assert.equal(M.normalizeConfig({ defaultSpaces: false }).defaultSpaces, false)
  assert.equal(c.shelfCollapse, true)
  assert.equal(M.normalizeConfig({ shelfCollapse: false }).shelfCollapse, false)
  assert.equal(c.collapseSingle, false)
  assert.equal(M.normalizeConfig({ collapseSingle: true }).collapseSingle, true)
  assert.equal(c.folders[0].path, "~/Downloads")
  assert.equal(c.agentStatus, true)
  assert.equal(M.normalizeConfig({ agentIcons: false }).agentIcons, false)
})

test("normalizeConfig reads switches and folders", () => {
  const c = M.normalizeConfig({ shelf: false, collapse: false, layoutIcons: true,
    folders: [{ path: "~/omazen/" }, { name: "no path" }, { path: "~/Videos", icon: "../x" }] })
  assert.equal(c.shelf, false)
  assert.equal(c.collapse, false)
  assert.equal(c.layoutIcons, true)
  assert.equal(M.normalizeConfig({}).layoutIcons, false)
  assert.deepEqual(c.folders, [
    { path: "~/omazen/", name: "omazen", icon: "folder", sort: "added", view: "auto", display: "folder" },
    { path: "~/Videos", name: "Videos", icon: "folder", sort: "added", view: "auto", display: "folder" }
  ])
})

test("parseLayouts reads each workspace's mode and skips the rest", () => {
  assert.deepEqual(M.parseLayouts("1 dwindle\n3 scrolling\n4 floating\nx dwindle\n5 \n6 monocle\n"),
    { "1": "dwindle", "3": "scrolling", "4": "floating" })
  assert.deepEqual(M.parseLayouts(""), {})
  assert.match(M.layoutMark("scrolling", "#fff"), /<circle /)
  assert.match(M.layoutMark("floating", "#fff"), /<path d="M12 1.6L23 21.4H1Z"/)
  assert.match(M.layoutMark(undefined, "#f00"), /<rect .*fill="#f00" stroke="#f00"/)
})

test("layoutColor takes the layout's theme colour and keeps it readable", () => {
  const colors = { blue: "#009eda", green: "#4bb249", magenta: "#0a0a0a" }
  const dark = { r: 0.2, g: 0.17, b: 0.12 }
  assert.equal(M.layoutColor("dwindle", colors, dark), "#009eda")
  assert.equal(M.layoutColor("scrolling", colors, dark), "#4bb249")
  // Too dark to read on the dock: lifted until it does.
  const floating = M.layoutColor("floating", colors, dark)
  assert.notEqual(floating, "#0a0a0a")
  assert.ok(M.contrast(M.parseCss(floating), dark) >= 3)
  assert.equal(M.layoutColor("dwindle", {}, dark), "")
})

test("placePin moves an app to one place and unpins it", () => {
  const pins = { shelf: ["zen", "folio"], "3": ["mail"] }
  assert.deepEqual(M.placePin(pins, "zen", "3"), { shelf: ["folio"], "3": ["mail", "zen"] })
  assert.deepEqual(M.placePin(pins, "mail", ""), { shelf: ["zen", "folio"] })
  assert.equal(M.pinTarget(pins, "mail"), "3")
  assert.equal(M.pinTarget(pins, "nope"), "")
})

test("placePin puts an app before a given pin, counting it where it was", () => {
  const pins = { shelf: ["a", "b", "c"], "2": ["x"] }
  assert.deepEqual(M.placePin(pins, "x", "shelf", 1).shelf, ["a", "x", "b", "c"])
  assert.deepEqual(M.placePin(pins, "a", "shelf", 2).shelf, ["b", "a", "c"])
  assert.deepEqual(M.placePin(pins, "c", "shelf", 0).shelf, ["c", "a", "b"])
  assert.deepEqual(M.placePin(pins, "a", "shelf", -1).shelf, ["b", "c", "a"])
  assert.deepEqual(M.placePin(pins, "n", "3", 0)["3"], ["n"])
})

test("sections: pinned and running workspaces plus the active one, in order", () => {
  const pins = { shelf: ["zen"], "9": ["spotify"], "3": ["mail", "chat"] }
  const windows = [win("zen", 1), win("foot", 1), win("chat", 3), win("foot", 4)]
  const s = M.buildSections(pins, windows, 2)
  assert.deepEqual(s.map(x => x.id), [1, 2, 3, 4, 9])
  assert.equal(s[1].active, true)
  assert.equal(s[1].items.length, 0)
  const three = s[2]
  assert.deepEqual(three.items.map(i => [i.key, i.pinned, i.windows.length]), [["mail", true, 0], ["chat", true, 1]])
  assert.equal(three.running, true)
  assert.equal(s[4].running, false)
  // Omarchy's default workspaces show even when empty.
  assert.deepEqual(M.buildSections(pins, windows, 2, 5).map(x => x.id), [1, 2, 3, 4, 5, 9])
  // The shelf's app shows in the section where its window is, unpinned.
  assert.deepEqual(s[0].items.map(i => [i.key, i.pinned]), [["zen", false], ["foot", false]])
})

test("shelf items know their windows anywhere and here", () => {
  const items = M.shelfItems({ shelf: ["zen"] }, [win("zen", 1), win("zen", 4)], 4)
  assert.equal(items[0].windows.length, 2)
  assert.deepEqual(items[0].here.map(w => w.ws), [4])
})

test("nextWindow cycles from the focused window", () => {
  const list = [win("a", 1), win("a", 1, { focused: true, address: "f" }), win("a", 1, { address: "z" })]
  assert.equal(M.nextWindow(list).address, "z")
  assert.equal(M.nextWindow([list[0]]).address, "a1")
  assert.equal(M.nextWindow([]), null)
})

test("monitorArea is logical and follows rotation", () => {
  assert.deepEqual(M.monitorArea({ x: 0, y: 0, width: 7680, height: 2160, scale: 1.5, transform: 0 }),
    { x: 0, y: 0, width: 5120, height: 1440 })
  assert.deepEqual(M.monitorArea({ x: 10, y: 0, width: 1920, height: 1080, scale: 1, transform: 1 }),
    { x: 10, y: 0, width: 1080, height: 1920 })
})

test("previewLayout scales windows into the box, latest focus on top", () => {
  const area = { x: 100, y: 0, width: 1000, height: 500 }
  const out = M.previewLayout([
    { address: "a", at: [100, 0], size: [500, 500], focusHistory: 1 },
    { address: "b", at: [600, 250], size: [500, 250], focusHistory: 0 },
    { address: "c", at: null, size: [1, 1] }
  ], area, 200, 100)
  assert.deepEqual(out, [
    { address: "a", x: 0, y: 0, width: 100, height: 100, z: -1 },
    { address: "b", x: 100, y: 50, width: 100, height: 50, z: -0 }
  ])
  const inset = M.previewLayout([{ address: "a", at: [100, 0], size: [500, 500], focusHistory: 0 }], area, 200, 100, 3)
  assert.deepEqual(inset[0], { address: "a", x: 3, y: 3, width: 94, height: 94, z: -0 })
})

test("agents land on the nearest window up their process tree", () => {
  const windows = [{ address: "term", pid: 50 }, { address: "outer", pid: 10 }]
  const agents = {
    s1: { state: "working", pids: [70, 60, 50, 10] },
    s2: { state: "waiting", pids: [80, 50] },
    s3: { state: "done", pids: [90, 10] },
    s4: { state: "working", pids: [99] }
  }
  const byWindow = M.agentWindows(agents, windows)
  assert.deepEqual(byWindow, { term: "waiting", outer: "done" })
  assert.equal(M.agentStateOf([{ address: "outer" }, { address: "term" }], byWindow), "waiting")
  assert.equal(M.agentStateOf([], byWindow), "")
})

test("agentOfProcs knows Omarchy's agents by command, and scripts by name", () => {
  assert.equal(M.agentOfProcs([["bash", "/bin/bash", ""], ["claude", "/home/u/.local/state/omarchy/agent-accounts/bin/claude", "--resume"]]), "claude")
  assert.equal(M.agentOfProcs([["node", "node", "/usr/bin/copilot"]]), "copilot")
  assert.equal(M.agentOfProcs([["python3", "/usr/bin/python3", "/usr/bin/hermes"]]), "hermes")
  // A file named like an agent is not one.
  assert.equal(M.agentOfProcs([["nvim", "nvim", "pi"]]), "")
  assert.equal(M.agentOfProcs([]), "")
})

test("herdr's states read as badges", () => {
  assert.equal(M.herdrState("working"), "working")
  assert.equal(M.herdrState("blocked"), "waiting")
  assert.equal(M.herdrState("done"), "done")
  assert.equal(M.herdrState("idle"), "")
})

test("t3ThreadState follows T3's awareness", () => {
  const t = (o) => M.t3ThreadState({ run: "completed", pending: 0, completedAt: "2026-12-11T10:00:00Z", lastVisitedAt: "2026-12-11T09:00:00Z", settledAt: null, ...o })
  assert.equal(t({ run: "running" }), "working")
  assert.equal(t({ run: "running", pending: 1 }), "waiting")
  assert.equal(t({}), "done")
  assert.equal(t({ lastVisitedAt: "2026-12-11T10:00:01Z" }), "")
  assert.equal(t({ settledAt: "2026-12-11T10:05:00Z" }), "")
  assert.equal(t({ run: "failed" }), "waiting")
  assert.equal(t({ run: "interrupted" }), "")
  assert.equal(t({ run: null, completedAt: null }), "")
})

test("agentInfo joins hooks, processes, herdr and T3 Code per window", () => {
  const windows = [
    { address: "a", pid: 10, key: "Alacritty" },
    { address: "h", pid: 20, key: "Alacritty" },
    { address: "t", pid: 30, key: "com.t3tools.T3Code" },
    { address: "x", pid: 40, key: "firefox" }]
  const scan = M.parseAgentScan(JSON.stringify({
    procs: { 10: [["codex", "codex", ""]], 30: [["claude", "claude", ""]], 40: [["claude", "claude", ""]] },
    herdr: { 20: "default" },
    sessions: { default: [
      { agent: "claude", agent_status: "idle", terminal_title_stripped: "Fix the bar", pane_id: "w1:p1" },
      { agent: "antigravity-cli", agent_status: "blocked", cwd: "/home/u/site", pane_id: "w2:p1" }] },
    t3: [
      { id: "1", title: "Ship it", run: "running", pending: 0 },
      { id: "2", title: "Ask", run: "running", pending: 1 },
      { id: "3", title: "Old", run: "completed", completedAt: "b", lastVisitedAt: "c" }]
  }))
  const info = M.agentInfo(scan, windows, { a: "working" })
  assert.deepEqual(info.a, { agent: "codex", state: "working", count: 0, rows: [] })
  assert.equal(info.h.agent, "agy")
  assert.equal(info.h.state, "waiting")
  assert.deepEqual(info.h.rows.map(r => [r.text, r.state, r.pane]), [["Fix the bar", "", "w1:p1"], ["site", "waiting", "w2:p1"]])
  assert.equal(info.t.state, "waiting")
  assert.equal(info.t.agent, "")
  assert.equal(info.t.count, 1)
  assert.deepEqual(info.t.rows.map(r => r.state), ["working", "waiting", ""])
  assert.equal(info.x.agent, "claude")
  assert.equal(info.h.rows[0].address, "h")
  const both = M.agentSummary([windows[0], windows[1]], info)
  assert.deepEqual([both.agent, both.state, both.rows.length], ["agy", "waiting", 2])
  assert.deepEqual(M.agentSummary([windows[3]], {}), { agent: "", state: "", count: 0, rows: [] })
  assert.equal(M.parseAgentScan("nope"), null)
  assert.deepEqual(M.agentInfo(null, windows, {}), {})
})

test("parseAgentReport validates what the hook sends", () => {
  assert.deepEqual(M.parseAgentReport("abc-1", "working", "70,60,x,1"), { session: "abc-1", state: "working", pids: [70, 60] })
  assert.deepEqual(M.parseAgentReport("abc", "end", ""), { session: "abc", state: "end", pids: [] })
  assert.equal(M.parseAgentReport("a b", "working", "5"), null)
  assert.equal(M.parseAgentReport("abc", "dance", "5"), null)
  assert.equal(M.parseAgentReport("abc", "done", ""), null)
})

test("normalizeConfig clamps appearance and falls back on unknown choices", () => {
  const d = M.normalizeConfig({})
  assert.equal(d.background, "theme")
  assert.equal(d.opacity, 100)
  assert.equal(d.autohide, "off")
  assert.equal(d.iconSet, "")
  const c = M.normalizeConfig({ background: "pink", opacity: 140, radius: -3, iconSize: 40.4,
    hover: "glow", attention: "nope", autohide: "smart", iconSet: "../etc", blur: true })
  assert.equal(c.background, "theme")
  assert.equal(c.opacity, 100)
  assert.equal(c.radius, 0)
  assert.equal(c.iconSize, 40)
  assert.equal(c.hover, "glow")
  assert.equal(c.attention, "bounce")
  assert.equal(c.autohide, "smart")
  assert.equal(c.iconSet, "")
  assert.equal(c.blur, true)
  assert.equal(d.motion, "theme")
  assert.equal(M.normalizeConfig({ motion: "fast" }).motion, "theme")
  assert.equal(M.normalizeConfig({ motion: "reduced" }).motion, "reduced")
})

test("motionDuration follows Omarchy only in theme mode", () => {
  assert.equal(M.motionDuration("theme", 180, false), 180)
  assert.equal(M.motionDuration("theme", 180, true), 0)
  assert.equal(M.motionDuration("reduced", 180, false), 90)
  assert.equal(M.motionDuration("reduced", 180, true), 90)
  assert.equal(M.motionDuration("off", 180, false), 0)
})

test("coversBottom sees only windows that reach the strip", () => {
  const area = { x: 100, y: 0, width: 1000, height: 800 }
  assert.equal(M.coversBottom([{ at: [100, 0], size: [500, 700] }], area, 80), false)
  assert.equal(M.coversBottom([{ at: [100, 0], size: [500, 760] }], area, 80), true)
  assert.equal(M.coversBottom([{ at: [1200, 0], size: [500, 800] }], area, 80), false)
  assert.equal(M.coversBottom([{ at: null, size: null }], area, 80), false)
})

test("folder listings parse, sort and pick a view", () => {
  const text = [
    "f\t300.5\t400\t0\t10\tb.PDF",
    "d\t100\t500\t90\t0\tdocs",
    "f\t200\t100\t50\t20\ta 10.txt",
    "f\t250\t150\t60\t20\ta 9.txt",
    "garbage"
  ].join("\n")
  const list = M.parseListing(text, "/home/x/Downloads/")
  assert.equal(list.length, 4)
  assert.deepEqual(list[0], { name: "b.PDF", path: "/home/x/Downloads/b.PDF", dir: false,
    modified: 300.5, added: 400, created: 300.5, size: 10, ext: "pdf" })
  const names = sort => M.sortEntries(list, sort).map(e => e.name)
  assert.deepEqual(names("added"), ["docs", "b.PDF", "a 9.txt", "a 10.txt"])
  assert.deepEqual(names("modified"), ["b.PDF", "a 9.txt", "a 10.txt", "docs"])
  assert.deepEqual(names("name"), ["a 9.txt", "a 10.txt", "b.PDF", "docs"])
  assert.deepEqual(names("kind"), ["docs", "b.PDF", "a 9.txt", "a 10.txt"])
  assert.equal(M.folderView("auto", 10), "fan")
  assert.equal(M.folderView("auto", 11), "grid")
  assert.equal(M.folderView("list", 3), "list")
  assert.equal(M.folderView("fan", 3, true), "grid")
  assert.equal(M.folderView("auto", 3, true), "grid")
  assert.equal(M.folderView("list", 3, true), "list")
  assert.equal(M.fileKind(list[0]), "pdf")
  assert.equal(M.fileKind(list[1]), "folder")
  assert.equal(M.thumbKind(list[0]), "image")
  assert.equal(M.thumbKind(list[1]), "")
  assert.equal(M.thumbKind({ dir: false, ext: "heic" }), "image")
  assert.equal(M.thumbKind({ dir: false, ext: "mkv" }), "video")
  assert.equal(M.thumbKind({ dir: false, ext: "zip" }), "")
})

test("dropped files go to apps that take their types", () => {
  const mimes = M.parseAppMimes("imv\timage/png;image/jpeg;\nmpv\tvideo/*;audio/mpeg\nbad line\nnone\t")
  assert.deepEqual(mimes, { imv: ["image/png", "image/jpeg"], mpv: ["video/*", "audio/mpeg"] })
  assert.equal(M.acceptsAll(mimes.imv, ["image/png", "image/jpeg"]), true)
  assert.equal(M.acceptsAll(mimes.imv, ["image/png", "text/plain"]), false)
  assert.equal(M.acceptsAll(mimes.mpv, ["video/mp4"]), true)
  assert.equal(M.acceptsAll(undefined, ["video/mp4"]), false)
  assert.equal(M.acceptsAll(mimes.mpv, []), false)
})

test("Exec lines open files as the desktop spec says", () => {
  assert.deepEqual(M.splitExec('env "A B" sh -c "echo \\"hi\\"" %F'), ["env", "A B", "sh", "-c", 'echo "hi"', "%F"])
  assert.deepEqual(M.execWithFiles("imv %F", ["/a b.png", "/c.png"]), [["imv", "/a b.png", "/c.png"]])
  assert.deepEqual(M.execWithFiles("loupe %u --x", ["/a", "/b"]), [["loupe", "/a", "--x"], ["loupe", "/b", "--x"]])
  assert.deepEqual(M.execWithFiles("app --icon %i %c", ["/a"]), [["app", "--icon", "/a"]])
  assert.deepEqual(M.execWithFiles("t3code %%x", ["/a"]), [["t3code", "%x", "/a"]])
  assert.deepEqual(M.droppedPaths(["file:///home/x/a%20b.png", "https://x", "file://host/tmp/c"]), ["/home/x/a b.png", "/tmp/c"])
})

test("omarchyDockMode restores a saved mode and refuses anything else", () => {
  assert.equal(M.omarchyDockMode(false, "always"), "off")
  assert.equal(M.omarchyDockMode(true, "always"), "always")
  assert.equal(M.omarchyDockMode(true, ""), "first-app")
  assert.equal(M.omarchyDockMode(true, "off; rm -rf ~"), "first-app")
})

test("files and folders are drawn as Files draws them, in the theme's colours", () => {
  assert.equal(M.fileKind({ dir: false, ext: "mkv" }), "video")
  assert.equal(M.fileKind({ dir: false, ext: "xyz" }), "file")
  assert.equal(M.kindColorName("archive"), "yellow")
  const colors = M.parseThemeColors('# c\nred = "#d12625"\nyellow = "#f1cb29"\nbad = "red"\n')
  assert.deepEqual(colors, { red: "#d12625", yellow: "#f1cb29" })
  const pal = { background: "#000", lighter: "#111", dark: "#222", foreground: "#fff", muted: "#888", accent: "#f00", colors, radius: 0, font: "monospace" }
  const zip = M.kindArt("archive", "zip", "a.zip", pal)
  assert.match(zip, /^<svg [^>]*viewBox="0 0 128 92"[^>]*>.*<\/svg>$/)
  assert.ok(zip.includes(">ZIP</text>") && zip.includes('fill="#f1cb29"'))
  assert.ok(M.kindArt("file", "", "x", pal).includes('fill="#888"'))
  assert.equal(M.placeGlyph("folder-download"), "downloads")
  assert.equal(M.placeGlyph("folder"), "")
  assert.ok(M.folderArt("downloads", pal).includes("<g "))
  assert.ok(!M.folderArt("", pal).includes("<g "))
})

test("an app unpinned while it runs stays in its workspace, unpinned", () => {
  const pins = M.placePin({ shelf: ["zen"], "2": ["mail"] }, "zen", "")
  const s2 = M.buildSections(M.placePin(pins, "mail", ""), [win("zen", 2), win("mail", 2)], 2, 0)
  assert.deepEqual(s2[0].items.map(i => [i.key, i.pinned]), [["zen", false], ["mail", false]])
})

test("an app's icon is looked for under the names icon sets give it", () => {
  assert.deepEqual(M.iconNames("/x/T3.png", "com.t3tools.T3Code"), ["/x/T3.png", "com.t3tools.T3Code", "t3code", "com.t3tools.t3code"])
  assert.deepEqual(M.iconNames("", "unlost"), ["unlost"])
  assert.deepEqual(M.iconNames("Spotify", "Spotify"), ["Spotify", "spotify"])
})

test("readable keeps a colour that reads and nudges one that does not", () => {
  const rgb = hex => ({ r: parseInt(hex.slice(1, 3), 16) / 255, g: parseInt(hex.slice(3, 5), 16) / 255, b: parseInt(hex.slice(5, 7), 16) / 255 })
  const white = { r: 1, g: 1, b: 1 }, black = { r: 0, g: 0, b: 0 }
  assert.equal(Math.round(M.contrast(white, black)), 21)
  // Already readable: unchanged.
  const beige = rgb("#d3ccb9"), keycap = rgb("#312b20")
  assert.deepEqual(M.readable(beige, keycap, 4.5), beige)
  // A yellow accent on a pale ground goes darker, just enough.
  const yellow = rgb("#f1cb29"), pale = rgb("#f0ead6")
  const dark = M.readable(yellow, pale, 3)
  assert.ok(M.contrast(dark, pale) >= 3 && M.contrast(dark, pale) < 3.1)
  assert.ok(dark.r < yellow.r && dark.r > dark.b, "keeps its hue")
  // On a dark ground the same nudge goes lighter.
  const grey = rgb("#444444")
  assert.ok(M.readable(grey, keycap, 4.5).r > grey.r)
  // A see-through fill shows what is under it.
  assert.deepEqual(M.over({ r: 1, g: 0, b: 0, a: 0.25 }, black), { r: 0.25, g: 0, b: 0 })
  assert.deepEqual(M.over({ r: 1, g: 0, b: 0 }, black), { r: 1, g: 0, b: 0 })
})

test("fitPalette lifts the paper off its surface and the colours off the paper", () => {
  const surface = M.parseCss("#312b20")
  const pal = { background: "#312b20", lighter: "#494335", dark: "#251d0e", accent: "rgb(73,67,53)", muted: "#948d73",
    colors: { yellow: "#f1cb29", blue: "#3a3a4a" }, radius: 4 }
  const out = M.fitPalette(pal, surface)
  const paper = M.parseCss(out.lighter)
  // Within what rounding to 8-bit channels takes off.
  const near = (c, bg, ratio) => M.contrast(M.parseCss(c), bg) > ratio - 0.05 && M.contrast(M.parseCss(c), bg) < ratio + 0.05
  assert.ok(near(out.lighter, surface, 2))
  assert.ok(near(out.dark, surface, 2))
  assert.ok(near(out.accent, paper, 3))
  assert.ok(near(out.colors.blue, paper, 3))
  assert.equal(out.colors.yellow, "#f1cb29", "a colour that reads is left alone")
  assert.equal(out.background, pal.background)
  assert.equal(pal.lighter, "#494335", "the palette given is not touched")
})

test("fitSolidPalette keeps solid dock icons and their glyphs legible on any backdrop", () => {
  // Medium-warm backdrop where fitPalette would push lighter bright and accent dark-on-dark.
  const backdrop = M.parseCss("#8f5d32")
  const pal = { background: "#2c2525", lighter: "#494335", accent: "#f38d70", radius: 0 }
  const out = M.fitSolidPalette(pal, backdrop)
  const fill = M.parseCss(out.accent)
  const glyph = M.parseCss(out.background)
  assert.ok(M.contrast(fill, backdrop) >= 2.95)
  assert.ok(M.contrast(glyph, fill) >= 2.95)
  // On a pale backdrop, the solid fill darkens and the glyph lifts so it never blends in.
  const pale = M.parseCss("#f4f4f4")
  const onPale = M.fitSolidPalette({ background: "#111111", accent: "#d0d0d0", radius: 0 }, pale)
  assert.ok(M.contrast(M.parseCss(onPale.accent), pale) >= 2.95)
  assert.ok(M.contrast(M.parseCss(onPale.background), M.parseCss(onPale.accent)) >= 2.95)
})

test("svgBadge keeps extension text readable even on a darkened badge", () => {
  const pal = { background: "#1a1a1a", lighter: "#eeeeee", dark: "#222222", foreground: "#111111",
    muted: "#444444", accent: "#333333", colors: { red: "#3a1010" }, radius: 0, font: "monospace" }
  const svg = M.kindArt("pdf", "pdf", "a.pdf", pal)
  const match = svg.match(/<text[^>]*fill="(#[0-9a-f]{6})">PDF<\/text>/)
  assert.ok(match)
  assert.ok(M.contrast(M.parseCss(match[1]), M.parseCss("#3a1010")) >= 4.4)
})

test("blurIgnoreAlpha stays below the dock fill while clipping outer corner fringe", () => {
  assert.equal(M.blurIgnoreAlpha(0), 0.05)
  assert.equal(M.blurIgnoreAlpha(0.08), 0.05)
  assert.equal(M.blurIgnoreAlpha(0.36), 0.18)
  assert.equal(M.blurIgnoreAlpha(1), 0.45)
})

test("parseTailnet keeps online machines by name, and who takes Taildrop", () => {
  const peer = (HostName, extra = {}) => ({ HostName, DNSName: HostName.toLowerCase().replace(/ /g, "-") + ".tail.ts.net.",
    OS: "linux", Online: true, TaildropTarget: 1, TailscaleIPs: ["100.1.2.3", "fd7a:115c:a1e0::1"], ...extra })
  const status = {
    BackendState: "Running",
    Self: { UserID: 7, CapMap: { "https://tailscale.com/cap/file-sharing": null } },
    Peer: {
      a: peer("WM-DATA"),
      b: peer("Mac Studio", { OS: "macOS" }),
      c: peer("old", { Online: false }),
      d: peer("se-got", { DNSName: "se-got.mullvad.ts.net." }),
      e: peer("shared", { TaildropTarget: 5 }),
      f: peer("localhost", { DNSName: "phone.tail.ts.net.", TaildropTarget: 0, UserID: 7 })
    }
  }
  const t = M.parseTailnet(JSON.stringify(status))
  assert.equal(t.fileSharing, true)
  assert.deepEqual(t.devices.map(d => [d.name, d.canSend]), [["Mac Studio", true], ["phone", true], ["shared", false], ["WM-DATA", true]])
  assert.deepEqual(t.devices[0], { id: "b", name: "Mac Studio", dns: "mac-studio.tail.ts.net", ipv4: "100.1.2.3",
    ipv6: "fd7a:115c:a1e0::1", os: "macos", canSend: true })
  // Taildrop off for the tailnet: nothing takes files.
  delete status.Self.CapMap
  assert.ok(M.parseTailnet(JSON.stringify(status)).devices.every(d => !d.canSend))
  assert.deepEqual(M.parseTailnet(JSON.stringify({ ...status, BackendState: "Stopped" })).devices, [])
  assert.deepEqual(M.parseTailnet("not json").devices, [])
})

test("tailnet group folds as set", () => {
  assert.equal(M.normalizeConfig({}).tailnet, true)
  assert.equal(M.normalizeConfig({}).tailnetFold, "auto")
  assert.equal(M.normalizeConfig({ tailnetFold: "nope" }).tailnetFold, "auto")
  assert.equal(M.tailnetFolded("auto", 3), false)
  assert.equal(M.tailnetFolded("auto", 4), true)
  assert.equal(M.tailnetFolded("open", 9), false)
  assert.equal(M.tailnetFolded("folded", 1), true)
})

test("deviceArt draws the screen in the accent with the OS glyph cut in", () => {
  const svg = M.deviceArt(M.osGlyph("macos"), { accent: "#d4a", background: "#111", radius: 6, glyphFont: "Nerd" })
  assert.match(svg, /fill="#d4a"/)
  assert.match(svg, /font-family="Nerd"[^>]*fill="#111">󰀵<\/text>/)
})

test("corner squares everything when Hyprland rounding is off", () => {
  assert.equal(M.corner(0, 8), 0)
  assert.equal(M.corner(4, 8), 8)
  assert.equal(M.corner(14, 8), 14)
})

test("innerRadius keeps corners concentric, square once the inset eats them", () => {
  assert.equal(M.innerRadius(12, 4), 8)
  assert.equal(M.innerRadius(4, 4), 0)
  assert.equal(M.innerRadius(0, 4), 0)
})

test("dockRadius follows Omarchy on Theme, the slider on Rounded", () => {
  const c = M.normalizeConfig({})
  assert.equal(c.corners, "theme")
  assert.equal(M.dockRadius(c, 0), 0)
  assert.equal(M.dockRadius(c, 10), 10)
  assert.equal(M.dockRadius(M.normalizeConfig({ corners: "rounded", radius: 20 }), 0), 20)
  assert.equal(M.dockRadius(M.normalizeConfig({ corners: "square", radius: 20 }), 10), 0)
  assert.equal(M.normalizeConfig({ corners: "bogus" }).corners, "theme")
})

test("parseDrives lists the mounted filesystems of hot-plugged disks", () => {
  const raw = JSON.stringify({ blockdevices: [
    { path: "/dev/sda", pkname: null, type: "disk", label: null, mountpoint: null, hotplug: true },
    { path: "/dev/sda1", pkname: "/dev/sda", type: "part", label: "A&Ł all", mountpoint: "/run/media/u/A&Ł all", hotplug: true },
    { path: "/dev/sda2", pkname: "/dev/sda", type: "part", label: null, mountpoint: null, hotplug: true },
    { path: "/dev/sdb", pkname: null, type: "disk", label: null, mountpoint: null, hotplug: true },
    { path: "/dev/sdb1", pkname: "/dev/sdb", type: "part", label: null, mountpoint: null, hotplug: true },
    // An unlocked LUKS stick: the cleartext device is not marked hot-plugged.
    { path: "/dev/mapper/luks-1", pkname: "/dev/sdb1", type: "crypt", label: null, mountpoint: "/run/media/u/secret", hotplug: false },
    { path: "/dev/zram0", pkname: null, type: "disk", label: "zram0", mountpoint: "[SWAP]", hotplug: false },
    { path: "/dev/nvme0n1p1", pkname: "/dev/nvme0n1", type: "part", label: null, mountpoint: "/boot", hotplug: false },
    { path: "/dev/nvme0n1", pkname: null, type: "disk", label: null, mountpoint: null, hotplug: false }
  ] })
  assert.deepEqual(M.parseDrives(raw), [
    { dev: "/dev/sda1", disk: "/dev/sda", path: "/run/media/u/A&Ł all", name: "A&Ł all" },
    { dev: "/dev/mapper/luks-1", disk: "/dev/sdb", path: "/run/media/u/secret", name: "secret" }
  ])
  assert.deepEqual(M.parseDrives(""), [])
  assert.deepEqual(M.parseDrives("{}"), [])
})

test("drives are on by default and share one set of folder options", () => {
  const c = M.normalizeConfig({})
  assert.equal(c.drives, true)
  assert.deepEqual(c.driveFolder, { sort: "added", view: "auto", display: "folder" })
  assert.deepEqual(M.normalizeConfig({ drives: false, driveFolder: { sort: "name", view: "bad" } }).driveFolder,
    { sort: "name", view: "auto", display: "folder" })
  assert.match(M.driveArt({ accent: "#d4a", background: "#111", radius: 6 }), /fill="#d4a"/)
})

test("itemsAgentState and itemsUrgent scan items without intermediate arrays", () => {
  const items = [
    { key: "a", windows: [{ address: "0x1" }, { address: "0x2" }] },
    { key: "b", windows: [] },
    { key: "c", windows: [{ address: "0x3" }] }
  ]
  const info = { "0x1": { state: "done" }, "0x3": { state: "working" } }
  assert.equal(M.itemsAgentState(items, info), "working")
  assert.equal(M.itemsAgentState(items, { "0x1": { state: "waiting" }, "0x3": { state: "working" } }), "waiting")
  assert.equal(M.itemsAgentState([], info), "")
  assert.equal(M.itemsUrgent(items, { "0x2": true }), true)
  assert.equal(M.itemsUrgent(items, { "0x9": true }), false)
  assert.equal(M.itemsUrgent([], { "0x2": true }), false)
})

test("agentSpinnerSvg draws a rounded quarter arc in the given colour", () => {
  const svg = M.agentSpinnerSvg("#4bb249")
  assert.match(svg, /^<svg [^>]*viewBox="0 0 24 24"[^>]*><path [^>]*stroke="#4bb249"[^>]*\/><\/svg>$/)
})

test("dragging a workspace inserts it and carries all pins, including hidden ones", () => {
  const pins = { shelf: ["files"], 1: ["web"], 3: ["mail"], 4: ["music", "uninstalled"], 5: ["notes"] }
  const ids = [1, 2, 3, 4, 5]
  const path = M.workspacePath(ids, 3, 0)
  assert.deepEqual(path, [4, 3, 2, 1])
  const after = M.rotateSlots(pins, path)
  assert.deepEqual(after, { shelf: ["files"], 1: ["music", "uninstalled"], 2: ["web"], 4: ["mail"], 5: ["notes"] })
  assert.deepEqual(M.rotateSlots(after, M.workspacePath(ids, 0, 3)), pins)
  assert.deepEqual(ids, [1, 2, 3, 4, 5])
  assert.deepEqual(M.rotateSlots({ 1: ["a"], 2: ["hidden"], 7: ["b"] }, M.workspacePath([1, 4, 7], 0, 2)),
    { 2: ["hidden"], 4: ["b"], 7: ["a"] })
})

test("workspace drops stay on numbered slots of the same monitor", () => {
  for (const ids of [[10, 11], [1, 1], [1, -1], [2, 1], [1, "2;"], [99, 100]])
    assert.deepEqual(M.workspacePath(ids, 0, 1), [])
  assert.deepEqual(M.workspacePath([1, 2], 1, 1), [])
  assert.deepEqual(M.workspacePath([1, 2], 1, -1), [])
  assert.deepEqual(M.workspacePath([1, 10, 11, 20], 2, 3), [11, 20])
})

test("insertion follows the handle across narrow and wide neighbours in either direction", () => {
  const gap = dx => M.workspaceGap([96, 26, 160, 46, 26], 4, 2, dx)
  assert.equal(gap(-14).to, 2)
  assert.deepEqual(gap(-16), { to: 1, offset: -30 })
  assert.deepEqual(gap(-81), { to: 0, offset: -130 })
  assert.deepEqual(gap(24), { to: 2, offset: 0 })
  assert.deepEqual(gap(26), { to: 3, offset: 50 })
  assert.deepEqual(gap(1000), { to: 4, offset: 80 })
})
