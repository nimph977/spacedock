import { test } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

// Run the actual Rows, delegates and popup offscreen. The shell modules are
// inert: no compositor, processes, file operations or desktop session.
test("Qt Quick lays out the dock within the plan", t => {
  const dir = mkdtempSync(join(tmpdir(), "spacedock-fit-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const read = file => readFileSync(new URL("../" + file, import.meta.url), "utf8")
  const write = (file, s) => writeFileSync(join(dir, file), s)
  function mock(uri, types) {
    const path = uri.replaceAll(".", "/")
    mkdirSync(join(dir, path), { recursive: true })
    const definitions = ["module " + uri]
    for (const [type, source] of Object.entries(types)) {
      const singleton = source.startsWith("QtObject")
      definitions.push((singleton ? "singleton " : "") + type + " 1.0 " + type + ".qml")
      write(path + "/" + type + ".qml", (singleton ? "pragma Singleton\n" : "") + "import QtQuick\n" + source)
    }
    write(path + "/qmldir", definitions.join("\n") + "\n")
  }
  mock("Quickshell", {
    Quickshell: "QtObject { property var screens: [] }",
    PanelWindow: `Item {
      id: win
      property Item contentItem: win
      property int screenHeight: 480
      property var screen: ({ name: "test", height: screenHeight, width: width })
      width: screen.width
      property var mask
      property color color
      property int exclusiveZone
      property int exclusionMode
    }`,
    Region: "Item { property Item item; property real radius }",
    ExclusionMode: "QtObject { enum Mode { Normal, Ignore } }"
  })
  mock("Quickshell.Wayland", {
    ScreencopyView: "Item { property var captureSource; property bool live; property bool hasContent; property size constraintSize; property size sourceSize }"
  })
  mock("Quickshell.Hyprland", {
    Hyprland: "QtObject { property var toplevels: ({values: []}); property var monitors: toplevels; property var workspaces: toplevels; function refreshToplevels() {} }",
    HyprlandFocusGrab: "Item { property bool active; property var windows; signal cleared() }"
  })
  mock("Quickshell.Io", {
    Process: "Item { property bool running; property var command; property var stdout; signal started(); signal exited(int code, int status) }",
    SplitParser: "Item { signal read(string line) }",
    StdioCollector: "Item { property string text; signal streamFinished() }"
  })
  mock("qs.Commons", {
    Style: `QtObject {
      property real fontScale: 1
      property int cornerRadius: 8
      property int normalBorderWidth: 1
      property color normalBorderColor: "black"
      property color selectedAccentFill: "blue"
      property color hoverFill: "gray"
      property var spacing: ({ xs:3, sm:4, md:6, lg:8, popupRowHeight:28, dropdownWidth:240, rowPaddingX:12 })
    }`,
    Color: `QtObject {
      property color accent: "blue"
      property color warning: "yellow"
      property color urgent: "red"
      property var menu: ({background:"black", text:"white", border:"gray", selectedBackground:"gray", selectedText:"white"})
      property var popups: menu
      property var tooltip: menu
    }`,
    I18n: "QtObject { function formatNumber(n) { return String(n) } }",
    Util: "QtObject { function alpha(c, a) { return c } }"
  })

  for (const name of ["DockWindow", "Section", "IconStack", "KeyedModel", "WorkspaceDrag", "DropGap",
    "TailnetGroup", "AppIcon", "TrashIcon", "FolderIcon", "SmoothIcon", "Bounce", "AgentBadge", "FileThumb",
    "RoundedMask", "DockOverlay", "OverflowMenu", "FolderPopup", "QuickLook", "LatestProcess", "FolderListing", "Poof", "Preview"]) {
    // Layer-shell anchors and attached properties do not exist on an Item.
    let source = read(name + ".qml").replace(/^  (WlrLayershell\.|anchors \{ bottom: true;).*/gm, "")
      // Qt's internal Drag carries its source, without platform MIME data.
      .replace(/\b(drag|event)\.urls\b/g, "$1.source.urls")
    if (name === "DockWindow") {
      source = source.replace("BackgroundEffect.blurRegion:", "readonly property var blurRegion:")
      // Assert production debounce/hide timers, then shorten them for the offscreen harness.
      for (const [pattern, replacement] of [
        ["id: hideTimer; interval: 600", "id: hideTimer; interval: 80"],
        ["id: settle\n    interval: 350", "id: settle\n    interval: 160"],
        ["id: spring\n    property Item item: null\n    interval: 400", "id: spring\n    property Item item: null\n    interval: 80"]
      ]) {
        assert.ok(source.includes(pattern), "missing " + pattern)
        source = source.replace(pattern, replacement)
      }
    }
    write(name + ".qml", source)
  }
  for (const file of ["Model.js", "DockFit.js"]) write(file, read(file))
  write("tst_dock.qml", read("tests/tst_dock.qml"))
  // An unversioned qmltestrunner may still be Qt 5.
  const runner = ["/usr/lib/qt6/bin/qmltestrunner", "/usr/lib64/qt6/bin/qmltestrunner"].find(existsSync) || "qmltestrunner6"
  const result = spawnSync(runner, ["-o", "-,txt", "-input", dir, "-import", dir], {
    cwd: dir, timeout: 30000, encoding: "utf8",
    env: { PATH: process.env.PATH, LANG: "C.UTF-8", QT_FORCE_STDERR_LOGGING: "1", QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software", QML_DISABLE_DISK_CACHE: "1",
      HOME: dir, XDG_CACHE_HOME: dir, XDG_CONFIG_HOME: dir, XDG_RUNTIME_DIR: dir }
  })
  if (result.error?.code === "ENOENT") return t.skip("requires Qt 6 qmltestrunner")
  const log = result.stdout + result.stderr
  assert.equal(result.status, 0, log)
  assert.doesNotMatch(log, /QWARN|Binding loop|TypeError|ReferenceError|Unable to assign/, log)
})
