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
})

test("normalizeConfig reads switches, labels and folders", () => {
  const c = M.normalizeConfig({ shelf: false, collapse: false, labels: { "3": "mail!", x: "y" },
    folders: [{ path: "~/omazen/" }, { name: "no path" }, { path: "~/Videos", icon: "../x" }] })
  assert.equal(c.shelf, false)
  assert.equal(c.collapse, false)
  assert.deepEqual(c.labels, { "3": "mail" })
  assert.deepEqual(c.folders, [
    { path: "~/omazen/", name: "omazen", icon: "folder", sort: "added", view: "auto", display: "folder" },
    { path: "~/Videos", name: "Videos", icon: "folder", sort: "added", view: "auto", display: "folder" }
  ])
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
  assert.equal(M.fileIcon(list[0]), "x-office-document")
  assert.equal(M.fileIcon(list[1]), "folder")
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
