import QtQuick
import Quickshell

// The fixture supplies a private PATH, fake uwsm and synthetic desktop files.
ShellRoot {
  id: harness
  property var results: []
  property var workspaces: []
  property var files: ["/a b", "/a\nb", "/%20;#?"]
  property int expected: 0

  Component {
    id: job
    AppDrop {
      id: drop
      appsRevision: 1
      activeWs: 1
      goTo: function(ws) {
        harness.workspaces.push(ws)
        if (ws === 9) return false
        if (ws !== 10) Qt.callLater(function() { drop.activeWs = ws })
        return true
      }
      onFinished: function(ok) {
        harness.results.push([appId, ok])
        if (harness.results.length === harness.expected) {
          console.log("DROP-RESULT " + JSON.stringify([harness.results, harness.workspaces]))
          Qt.quit()
        }
      }
    }
  }

  function probe(key, ws, paths, command) {
    var props = { appId: key, paths: paths || files, workspace: ws }
    if (command) props.command = command
    return job.createObject(harness, props)
  }
  function submit(job) {
    if (!job.submit(job.appId, job.paths, job.workspace) || job.submit(job.appId, job.paths, job.workspace))
      throw Error("drop " + job.appId)
  }

  Component.onCompleted: {
    if (Quickshell.env("DROP_DESKTOP")) {
      if (Quickshell.env("DROP_HUGE")) {
        expected = 2
        var huge = probe("oversized", 3, Array(640).fill("/" + "a".repeat(3600)))
        huge.finished.connect(harness.dropDesktop)
        submit(huge)
      } else {
        expected = 1
        dropDesktop()
      }
      return
    }

    expected = 10
    probe("old", 2).destroy()
    var broken = probe("missing", 3, files, ["/nonexistent-spacedock-probe"])
    broken.finished.connect(function() { submit(probe("after", 5)) })
    submit(broken)
    var blocked = probe("missing-launcher", 6)
    blocked.launcher.command = ["/nonexistent-spacedock-launcher"]
    submit(blocked)
    submit(probe("quick", 7))
    submit(probe("denied", 1))
    submit(probe("unsupported", 9))
    submit(probe("unfocused", 10))
    submit(probe("changed", 4))
    var stale = probe("stale", 8)
    submit(stale)
    stale.appsRevision++
    var shelf = probe("shelf", -1)
    shelf.exited.connect(function() {
      if (!shelf.accepted || shelf.submit("other", files, -1) || shelf.submit("shelf", files, 7)
          || shelf.submit("shelf", ["/a b\n/a", "b", "/%20;#?"], -1)) throw Error("hover result")
      submit(shelf)
    })
  }

  function dropDesktop() {
    var app = probe("org.spacedock.DropTest", 101, JSON.parse(Quickshell.env("DROP_FILES")))
    app.exited.connect(function() {
      if (!app.accepted) throw Error("unexpected hover failure")
      submit(app)
    })
  }
}
