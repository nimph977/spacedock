import QtQuick
import Quickshell
import "Dock" as Dock

// No polling while idle. The runner samples the process tree at each marker.
ShellRoot {
  id: bench
  property var win
  property var folder
  property double started: 0
  property int opened: 0

  Dock.Spacedock {
    id: dock
    shell: QtObject {
      property QtObject appLibrary: QtObject {
        function iconSource(icon) { return "" }
        function refreshIcons() {}
      }
    }
  }

  Timer {
    running: true
    repeat: true
    interval: 50
    onTriggered: {
      const w = Object.values(dock.dockWindows)[0]
      if (!w || !dock.fsWatchOk || dock.shelf.length !== 12) return
      const icon = w.overflowFolder({ kind: "folder", index: 0 })
      if (icon?.listing?.items.length !== 3 || icon.listing.count !== 5000) return
      stop()
      bench.win = w
      bench.folder = icon
      settle.start()
    }
  }

  Timer {
    id: settle
    interval: 2500
    onTriggered: {
      console.log("SD_BENCH idle")
      pause.start()
    }
  }

  Timer {
    id: pause
    interval: 6000
    onTriggered: {
      console.log("SD_BENCH ready")
      open.start()
    }
  }

  Timer {
    id: open
    interval: 100
    onTriggered: {
      if (!dock.fsWatchOk || bench.folder.entries.length !== 3) throw Error("stack not ready")
      bench.started = Date.now()
      bench.win.toggleFolder(bench.folder)
    }
  }

  Connections {
    target: bench.folder || null
    function onListingChanged() {
      const listing = bench.folder.listing
      if (!bench.started || !listing || listing.sample) return
      if (listing.count !== 5000 || listing.partial || listing.items.length !== 120)
        throw Error("incomplete listing")
      console.log("SD_BENCH open", Date.now() - bench.started)
      bench.started = 0
      close.start()
    }
  }

  Timer {
    id: close
    interval: 160
    onTriggered: {
      const overlay = bench.win.contentItem.children.find(c => c instanceof Loader && c.item instanceof Dock.DockOverlay)
      const popup = overlay?.item.contentItem.children.find(c => c instanceof Loader && c.item instanceof Dock.FolderPopup)
      if (popup?.item.entries.length !== 120) throw Error("folder popup did not load")
      bench.win.closeFolder()
      if (++bench.opened % 10 === 0) unload.start()
      else open.start()
    }
  }

  Timer {
    id: unload
    interval: 2400
    onTriggered: {
      if (bench.win.overlayLoaded || bench.win.folderOpen) throw Error("overlay still loaded")
      console.log("SD_BENCH settled")
      if (bench.opened < Number(Quickshell.env("SD_BATCHES")) * 10) open.start()
      else quitLater.start()
    }
  }
  Timer { id: quitLater; interval: 300; onTriggered: Qt.quit() }
}
