import QtQuick
import Quickshell
import Quickshell.Wayland
import "Dock" as Dock

ShellRoot {
  id: harness
  readonly property string home: Quickshell.env("HOME")
  Dock.Spacedock {
    id: dock
    shell: QtObject {
      property QtObject appLibrary: QtObject { function iconSource(icon) { return "" } }
    }
  }

  function find(item, match) {
    if (match(item)) return item
    for (const child of item.children) {
      const result = find(child, match)
      if (result) return result
    }
    return null
  }
  function check(ok, label) { if (!ok) throw Error(label) }

  Timer {
    running: true
    repeat: true
    interval: 50
    property int step: 0
    onTriggered: {
      const w = dock.dockWindows[0]
      if (!w || dock.config.folders.length < 2) return
      const zone = find(w.contentItem, i => i.objectName === "pinFolder")
      if (step === 0) {
        dock.setOption("opacity", 36)
        dock.setOption("blur", true)
        dock.setOption("shadow", true)
        dock.setOption("border", true)
        dock.setOption("background", "none")
        dock.settingsOpen = true
        step++
      } else if (step === 1) {
        const panel = dock.children.find(i => i instanceof Loader && i.item instanceof Dock.SettingsPanel)?.item
        const saved = dock.children.find(i => i instanceof Dock.ConfigStore).saved
        if (!panel || !panel.visible || saved.background !== "none") return
        function row(name) { return find(panel.contentItem, i => i.option === name) }
        function backgroundControls(on) {
          for (const name of ["opacity", "blur", "shadow", "border"]) check(row(name).visible === on, name)
          for (const name of ["density", "corners"]) check(row(name).visible, name)
        }
        backgroundControls(false)
        check(dock.fill.a === 0 && !dock.blurWanted, "invisible strip")
        check(row("corners").label === dock.t("settings.workspaceCorners"), "indicator label")
        check(saved.border === false && !dock.config.border, "border switched off")
        check(row("corners").hint === dock.t("settings.workspaceCornersHint"), "indicator hint")
        dock.setOption("background", "theme")
        backgroundControls(true)
        check(!dock.config.border && !row("border").checked, "border stays off")
        check(dock.config.opacity === 36 && dock.blurWanted && dock.config.shadow, "restored background")
        const body = w.workspaceDrag.parent
        const blur = w.BackgroundEffect.blurRegion
        // Quickshell truncates fractional coordinates during the slide-in.
        check(blur && ["x", "y", "width", "height"].every(k => blur[k] === Math.trunc(body[k])),
          "blur covers the dock")
        dock.setOption("blur", false)
        check(!w.BackgroundEffect.blurRegion, "blur disabled")
        dock.setOption("blur", true)
        check(w.BackgroundEffect.blurRegion === blur, "blur restored")
        find(row("density"), i => i.modelData === "compact").clicked()
        check(dock.config.density === "compact" && !w.iconGap, "compact slots")
        const compact = { width: w.fit.width, height: w.dockHeight, size: w.iconSize }
        find(row("density"), i => i.modelData === "dense").clicked()
        check(w.fit.width < compact.width && w.dockHeight < compact.height &&
          w.iconSize === compact.size, "extra compact reduces both dimensions")
        panel.page = "about"
        step++
      } else if (step === 2) {
        const panel = dock.children.find(i => i instanceof Loader && i.item instanceof Dock.SettingsPanel).item
        const pl = Quickshell.env("TEST_LANGUAGE") === "pl"
        const repo = find(panel.contentItem, i => i.text === (pl ? "Kod źródłowy ↗" : "Source code ↗"))
        const profile = find(panel.contentItem, i => i.text === (pl ? "@priard na X ↗" : "@priard on X ↗"))
        check(repo && profile && repo.visible && profile.visible, "translated About links")
        check(repo.parent === profile.parent && repo.y === profile.y && repo.x + repo.width < profile.x,
          "side by side")
        check(profile.x + profile.width <= profile.parent.parent.width, "links fit")
        for (const link of [repo, profile]) find(link, i => i instanceof MouseArea).clicked(null)
        dock.settingsOpen = false
        w.dropPaths = [home + "/Downloads"]
        check(!w.pinPath, "duplicate folder")
        w.clearFileDrop()
        w.dropPaths = [home + "/Other/last"]
        step++
      } else if (step === 3) {
        check(!zone.visible, "regular file offered as folder")
        w.clearFileDrop()
        w.dropPaths = [home + "/New folder "]
        step++
      } else if (step === 4 && zone.visible) {
        const at = zone.mapToItem(w.contentItem, zone.width / 2, zone.height / 2)
        w.trackFileDrop(at, w.dropPaths)
        check(w.dropOwner === zone && zone.submit(w.dropPaths), "pin target")
        w.clearFileDrop()
        step++
      } else if (step === 5 && dock.children.find(i => i instanceof Dock.ConfigStore).saved.folders.length === 3) {
        check(!zone.visible, "pin target not dismissed")
        console.log("SPACEDOCK_POPUPS_OK")
        Qt.quit()
      }
    }
  }
}
