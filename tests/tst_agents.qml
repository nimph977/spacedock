import QtQuick
import QtTest

Item {
  AgentHost { id: dock }
  TestCase {
    name: "AgentScans"
    when: windowShown

    readonly property var terminal: ({ pid: 10, address: "a", key: "kitty", ws: 1, toplevel: {} })
    readonly property var app: ({ pid: 20, address: "b", key: "T3Code", ws: 1, toplevel: {} })
    readonly property var threads: [{ id: "thread", title: "Work", run: "waiting" }]

    function power(a, b) {
      dock.monitors = { values: [
        { name: "A", lastIpcObject: { dpmsStatus: a } },
        { name: "B", lastIpcObject: { dpmsStatus: b } }
      ] }
    }
    function init() {
      power(false, true)
      dock.config = { agentStatus: true, agentIcons: true }
    }
    function cleanup() {
      dock.dockWindows = []
      dock.config = { agentStatus: false, agentIcons: false }
      dock.mappedWindows = []
      dock.agents = Object.create(null)
      dock.commands = []
      dock.focused = []
      wait(30)
    }
    function result(session = "work", pane = "w1:p1") {
      var sessions = Object.create(null)
      sessions[session] = [{ agent: "pi", agent_status: "blocked", pane_id: pane }]
      return { herdr: { 10: session }, sessions: sessions, after: 10,
        trees: { 10: { children: [11], boundaries: [] } } }
    }
    function waitUntil(fn, timeout = 2000) {
      var deadline = Date.now() + timeout
      while (!fn() && Date.now() < deadline) wait(5)
      verify(fn())
    }
    function reply(proc, value, code = 0) {
      waitUntil(function() { return proc.running }, 1500)
      proc.stdout.text = typeof value === "string" ? value : JSON.stringify(value)
      proc.running = false
      proc.exited(code, 0)
    }
    function test_churn() {
      for (var i = 0; i < 4; ++i) {
        dock.mappedWindows = [terminal, { pid: 100 + i, address: "c", key: "browser", ws: 2, toplevel: {} }]
        wait(35)
        if (i === 3) verify(dock.proc.running)
      }
      reply(dock.proc, result("__proto__"))
      compare(dock.agentInfo.a.rows[0].session, "__proto__")
      compare(dock.agentInfo.a.state, "waiting")
      waitUntil(function() { return dock.proc.running }, 1000)
      verify(dock.proc.command.indexOf("--after=10") !== -1)
      dock.mappedWindows = [terminal, { pid: 11 }]
      verify(!dock.agentInfo.a)
      reply(dock.proc, result("__proto__"))
      verify(!dock.agentInfo.a)
    }
    function test_reports() {
      dock.mappedWindows = [terminal]
      dock.reportAgent("__proto__", "working", "81,10")
      dock.reportAgent("gone", "working", "85,10")
      dock.checkAgents()
      waitUntil(function() { return dock.alive.running })
      dock.reportAgent("new", "waiting", "82,10")
      dock.reportAgent("__proto__", "done", "81,10")
      reply(dock.alive, "")
      compare(Object.keys(dock.agents).sort(), ["__proto__", "new"])
      compare(dock.agents.__proto__.state, "done")
      compare(dock.agentByWindow.a, "waiting")
      dock.reportAgent("__proto__", "end", "")
      compare(Object.keys(dock.agents), ["new"])
    }
    function test_focused_window_acknowledges_hidden_completions() {
      dock.mappedWindows = [terminal]
      dock.reportAgent("finished", "done", "81,10")
      dock.reportAgent("busy", "working", "82,10")
      compare(dock.agentByWindow.a, "working")
      dock.mappedWindows = [Object.assign({}, terminal, { focused: true })]
      dock.reportAgent("another", "done", "83,10")
      compare(Object.keys(dock.agents), ["busy"])
      dock.mappedWindows = [terminal]
      dock.reportAgent("busy", "end", "")
      verify(!dock.agentByWindow.a)
    }

    function test_focused_owner_becomes_unique_data() {
      const focused = Object.assign({}, terminal, { focused: true })
      return [
        { tag: "scratchpad", list: [{pid:10}] },
        { tag: "shared", list: [focused, {pid:10}] },
        { tag: "unknown", list: [Object.assign({}, focused, {pid:0})] }
      ]
    }
    function test_focused_owner_becomes_unique(data) {
      dock.mappedWindows = data.list
      dock.reportAgent("finished", "done", "81,10")
      verify(!!dock.agents.finished)
      verify(!dock.agentByWindow.a)
      dock.mappedWindows = [Object.assign({}, terminal, {focused:true})]
      verify(!dock.agents.finished)
    }
    function test_nested_terminal_gets_pid_after_completion() {
      const outer = Object.assign({}, terminal, {focused:true})
      const inner = Object.assign({}, terminal, {pid:20, address:"b", ws:2, toplevel:{}})
      dock.mappedWindows = [outer, Object.assign({}, inner, {pid:0})]
      dock.reportAgent("nested", "done", "81,20,10")
      dock.mappedWindows = [outer, inner]
      compare(dock.agentByWindow.b, "done")
      verify(!dock.agentByWindow.a)
    }

    function test_failed_snapshot_loses_priority_and_expires() {
      var second = Object.assign({}, terminal, { pid: 20, address: "b", toplevel: {} })
      var list = [terminal, second]
      dock.mappedWindows = list
      var r = result("A")
      r.herdr[20] = "B"
      r.trees[20] = { children: [21], boundaries: [] }
      r.sessions.B = [{ agent: "codex", agent_status: "working", pane_id: "w2:p1" }]
      reply(dock.proc, r)
      compare(dock.agentSummary(list).rows[0].session, "A")
      delete r.sessions.A
      r.deferredSessions = ["A"]
      for (var i = 0; i < 3; i++) {
        dock.runProcScan()
        reply(dock.proc, r)
        compare(dock.agentSummary(list).rows[0].session, "A")
      }
      r.deferredSessions = []
      r.sessions.B[0].agent_status = "blocked"
      dock.runProcScan()
      reply(dock.proc, r)
      compare(dock.agentInfo.a.rows[0].session, "A")
      compare(dock.agentSummary(list).rows[0].session, "B")
      // Exactly the same JSON must still advance expiration.
      dock.runProcScan()
      reply(dock.proc, r)
      verify(!dock.agentInfo.a)
      compare(dock.agentSummary(list).rows[0].session, "B")
      r.sessions.A = result("A").sessions.A
      dock.runProcScan()
      reply(dock.proc, r)
      compare(dock.agentSummary(list).rows[0].session, "A")
    }
    // The source can change silently. Only refreshMonitors updates the
    // cache, and closing an overlay must not stop wake detection.
    QtObject {
      id: output
      property bool menuOpen
      property bool folderOpen
      readonly property bool outputOff: dock.monitors.values[0]?.lastIpcObject.dpmsStatus === false
      onOutputOffChanged: if (outputOff) { menuOpen = false; folderOpen = false }
    }
    function test_monitor_refresh_data() {
      return [{tag:"menu", menu:true}, {tag:"folder", second:true}, {tag:"preview closed", asleep:true}]
    }
    function test_monitor_refresh(data) {
      power(true, !!data.second)
      dock.dockWindows = [output]
      const timer = dock.monitorTimer
      verify(!timer.running)
      timer.interval = 40
      let sourceAwake = false
      const update = () => power(sourceAwake, !!data.second)
      dock.refreshMonitors.connect(update)
      try {
        if (data.asleep) update()
        else if (data.menu) output.menuOpen = true
        else output.folderOpen = true
        waitUntil(function() { return output.outputOff }, 2500)
        verify(!output.folderOpen && !output.menuOpen && timer.running)
        compare(dock.displayAwake, !!data.second)
        sourceAwake = true
        waitUntil(function() { return !output.outputOff }, 2500)
        verify(dock.displayAwake && !timer.running)
      } finally {
        dock.refreshMonitors.disconnect(update)
        output.menuOpen = output.folderOpen = false
      }
    }
    function test_suspend_and_resume() {
      dock.mappedWindows = [terminal, app]
      dock.reportAgent("hook", "working", "81,10")
      dock.checkAgents()
      waitUntil(function() { return dock.t3.running }, 1500)
      verify(dock.proc.running && dock.alive.running && dock.watch.running)
      power(false, false)
      verify(!dock.displayAwake && !dock.watch.running && !dock.checking.running && !dock.polling.running)
      verify(!dock.proc.running && !dock.t3.running && !dock.alive.running)
      var count = dock.refreshes
      dock.reportAgent("new", "waiting", "82,10")
      compare(dock.refreshes, count)
      wait(50)
      power(true, false)
      waitUntil(function() { return dock.t3.running }, 1500)
      verify(dock.proc.running && dock.watch.running && dock.alive.running)
      verify(dock.alive.command.indexOf("82") !== -1)
      dock.config = { agentStatus: false, agentIcons: false }
      verify(!dock.checking.running && !dock.watch.running && !dock.polling.running)
      verify(!dock.proc.running && !dock.t3.running && !dock.alive.running)
      wait(50)
      dock.config = { agentStatus: true, agentIcons: false }
      waitUntil(function() { return dock.t3.running }, 1500)
      verify(dock.proc.running && dock.watch.running && dock.alive.running)
      verify(dock.proc.command.indexOf("--status-only") !== -1)
    }
    function test_sql_retry_with_watcher() {
      dock.mappedWindows = [app]
      reply(dock.t3, threads)
      waitUntil(function() { return dock.t3WatchOk }, 1500)
      for (var error of ["null", "malformed", "failed"]) {
        dock.readT3()
        reply(dock.t3, error, error === "failed" ? 1 : 0)
        compare(dock.agentInfo.b.state, "waiting")
        verify(dock.retry.running)
        dock.retry.interval = 40
        reply(dock.t3, threads)
        verify(!dock.retry.running)
      }
      dock.readT3()
      reply(dock.t3, [])
      compare(dock.t3Scan.length, 0)
      compare(dock.agentInfo.b.rows.length, 0)
    }
    function test_validate_menu() {
      dock.mappedWindows = [terminal, app]
      reply(dock.proc, result())
      reply(dock.t3, threads)
      var row = dock.agentInfo.a.rows[0]
      var thread = dock.agentInfo.b.rows[0]
      for (var data of [result("other"), result("work", "w1:p2"), {}, "invalid"]) {
        dock.openAgentRow(row, terminal, 1)
        reply(dock.action, data)
      }
      dock.openAgentRow(thread, app, 1)
      reply(dock.action, [{ id: "other", title: "Work", run: "waiting" }])
      dock.openAgentRow(row, terminal, 1)
      waitUntil(function() { return dock.action.running })
      dock.mappedWindows = [Object.assign({}, terminal, { toplevel: {} }), app]
      reply(dock.action, result())
      dock.openAgentRow(row, terminal, 1)
      verify(!dock.action.queued)
      compare(dock.focused.length, 0)
      compare(dock.commands.length, 0)
      dock.mappedWindows = [terminal, app]
      reply(dock.proc, result())
      dock.openAgentRow(row, terminal, 1)
      reply(dock.action, result())
      dock.openAgentRow(thread, app, 1)
      reply(dock.action, threads)
      compare(dock.focused, ["a", "b"])
      compare(dock.commands, [["herdr", "--session", "work", "agent", "focus", "w1:p1"]])
    }

    function test_focus_order() {
      dock.mappedWindows = [terminal, app]
      reply(dock.proc, result())
      var pane = dock.agentInfo.a.rows[0]
      // A newer dock selection wins even before the compositor reports it.
      dock.openAgentRow(pane, terminal, 1)
      waitUntil(function() { return dock.action.running })
      dock.focusWindow(app)
      reply(dock.action, result())
      compare(dock.focused, ["b"])
      compare(dock.commands.length, 0)
      // An external focus change also invalidates the action, even on return.
      dock.openAgentRow(pane, terminal, 1)
      waitUntil(function() { return dock.action.running })
      dock.mappedWindows = [terminal, Object.assign({}, app, { focused: true })]
      dock.mappedWindows = [terminal, app]
      reply(dock.action, result())
      compare(dock.focused, ["b"])
      compare(dock.commands.length, 0)
      // An unrelated window update must not discard a valid reply arriving first.
      dock.openAgentRow(pane, terminal, 1)
      dock.mappedWindows = [terminal, Object.assign({}, app, { ws: 2 })]
      reply(dock.action, result())
      dock.focusWindow(app)
      compare(dock.focused, ["b", "a", "b"])
      compare(dock.commands.length, 1)
    }

    function test_target_below_menu_limit() {
      dock.mappedWindows = [terminal, app]
      var panes = result()
      var recent = []
      for (var i = 0; i < 8; ++i) {
        if (i) panes.sessions.work.push({ agent: "pi", agent_status: "blocked", pane_id: "p" + i })
        recent.push({ id: "th" + i, run: "waiting" })
      }
      reply(dock.proc, panes)
      reply(dock.t3, recent)
      var pane = dock.agentInfo.a.rows[7]
      var thread = dock.agentInfo.b.rows[7]
      panes.sessions.work[7].agent_status = "working"
      panes.sessions.work.push({ agent: "pi", agent_status: "blocked", pane_id: "p8" })
      recent[7].run = "running"
      recent.push({ id: "th8", run: "waiting" })
      dock.runProcScan()
      reply(dock.proc, panes)
      dock.readT3()
      reply(dock.t3, recent)
      verify(!dock.agentInfo.a.rows.some(r => r.pane === pane.pane))
      verify(!dock.agentInfo.b.rows.some(r => r.id === thread.id))
      dock.openAgentRow(pane, terminal, 1)
      reply(dock.action, panes)
      verify(dock.action.command.indexOf("--pane=p7") >= 0)
      dock.openAgentRow(thread, app, 1)
      reply(dock.action, recent)
      verify(dock.action.command.indexOf('--thread="th7"') >= 0)
      compare(dock.focused, ["a", "b"])
      compare(dock.commands, [["herdr", "--session", "work", "agent", "focus", "p7"]])
    }
  }
}
