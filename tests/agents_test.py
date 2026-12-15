"""Synthetic procfs, herdr and T3 fixtures. Never query the running desktop."""
import io
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

sys.path.insert(0, "scripts")
import agents


class Scanner(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.enterContext(patch.object(agents, "PROC", self.root))
        self.enterContext(patch.dict(os.environ, T3CODE_HOME=str(self.root)))
        self.snapshot = self.enterContext(patch.object(agents, "read_snapshot", return_value=b"{}"))
        self.read = self.enterContext(patch.object(agents, "read", wraps=agents.read))

    def proc(self, pid, comm, children=(), argv=(), worker=None):
        d = self.root / str(pid)
        task = d / "task" / str(worker or pid)
        task.mkdir(parents=True)
        (task / "children").write_text(" ".join(map(str, children)) + " ")
        (d / "comm").write_text(comm + "\n")
        (d / "cmdline").write_bytes(b"".join(a.encode() + b"\0" for a in argv))

    def output(self, *args):
        buf = io.StringIO()
        with redirect_stdout(buf):
            agents.main(args)
        return json.loads(buf.getvalue())

    def test_scoped_walk_including_workers_interpreters_and_disappearing_pids(self):
        self.proc(10, "ghostty", [11, 12, 13, 14, 99], worker=101)
        self.proc(11, "bash", [10, 15, 15])
        self.proc(12, "nvim", argv=["nvim", "pi"])
        self.proc(13, "sleep", argv=["sleep", "private"])
        self.proc(14, "node", argv=["node", "/usr/bin/other", "private"])
        self.proc(15, "claude", argv=["/home/u/.local/bin/claude", "--resume", "private"])
        self.proc(20, "ghostty", [21])
        self.proc(21, "node", argv=["node", "/usr/bin/copilot", "private"])
        self.proc(30, "ghostty", [31])
        self.proc(31, "python3", argv=["/usr/bin/python3", "/usr/bin/hermes"])
        self.proc(40, "ghostty", [41])
        self.proc(41, "codex-x86_64-un", argv=["/usr/bin/codex", "private"])
        self.proc(90, "unrelated", [91])
        self.proc(91, "pi")
        result = self.output("10", "20", "30", "40", "10")
        self.assertEqual(result["procs"], {"10": "claude", "20": "copilot", "30": "hermes", "40": "codex"})
        self.assertNotIn("private", json.dumps(result))
        files = [Path(c.args[0]) for c in self.read.call_args_list]
        self.assertFalse(any(f.relative_to(self.root).parts[0] in ("90", "91") for f in files))
        self.assertEqual([f.parent.name for f in files if f.name == "cmdline"], ["14", "21", "31", "41"])
        self.assertEqual(files.count(self.root / "15/comm"), 1)
        self.read.reset_mock()
        self.assertFalse(self.output("--status-only", "10", "20")["procs"])
        scripts = [Path(c.args[0]).parent.name for c in self.read.call_args_list if c.args[0].endswith("cmdline")]
        self.assertEqual(scripts, ["14", "21"])

    def test_unrelated_windows_and_deep_processes_are_not_scanned(self):
        self.proc(10, "firefox", [11])
        self.proc(11, "codex")
        self.proc(20, "kitty", [21])
        self.proc(21, "bash", [22])
        self.proc(22, "claude")
        with patch.object(agents, "MAX_DEPTH", 1):
            self.assertEqual(self.output("10", "20")["procs"], {})
        self.assertEqual(self.output("10", "20")["procs"], {"20": "claude"})
        self.assertFalse(any("/11/" in c.args[0] for c in self.read.call_args_list))

    def test_nested_and_excluded_window_boundaries(self):
        self.proc(10, "ghostty", [20, 30])
        self.proc(20, "ghostty", [21])
        self.proc(21, "codex")
        self.proc(30, "shared", [31])
        self.proc(31, "claude")
        self.assertEqual(self.output("10", "20", "--skip", "30")["procs"], {"20": "codex"})
        self.assertFalse(any("/30/" in c.args[0] for c in self.read.call_args_list))

    def test_complete_versioned_agent_names_and_subtree_dependencies(self):
        self.proc(10, "ghostty", [11, 12, 13, 14])
        self.proc(11, "cursor-agent-1.", argv=["/bin/cursor-agent"])
        self.proc(12, "cursor-1.0", argv=["/bin/cursor-agent"])
        self.proc(13, "cursor-agentx-1", argv=["/bin/cursor-agent"])
        result = self.output("10", "--skip", "14")
        self.assertEqual(result["procs"], {"10": "cursor-agent"})
        self.assertEqual(result["trees"]["10"], {"children": [11, 12, 13], "boundaries": [14]})
        self.assertEqual([Path(c.args[0]).parent.name for c in self.read.call_args_list
                          if c.args[0].endswith("cmdline")], ["11"])

    def test_unrelated_windows_do_not_consume_the_host_limit(self):
        browsers = list(range(10, 10 + agents.MAX_WINDOWS))
        for pid in browsers:
            self.proc(pid, "firefox")
        self.proc(1000, "kitty", [1001])
        self.proc(1001, "claude")
        result = self.output(*map(str, browsers), "1000")
        self.assertEqual(result["procs"], {"1000": "claude"})
        self.assertEqual(result["deferred"], [])

    def test_both_limits_rotate_even_with_duplicate_clients_and_pid_churn(self):
        hosts = [10 * (i + 1) for i in range(25)]
        for pid in hosts:
            self.proc(pid, "foot", [pid + 1, pid + 2])
            self.proc(pid + 1, "herdr", argv=["herdr", "--session", str(pid % 180)])
            self.proc(pid + 2, "codex")
        self.snapshot.return_value = b'{"result":{"snapshot":{"agents":[]}}}'
        after = 0
        windows, sessions = set(), set()
        with patch.object(agents, "MAX_WINDOWS", 19):
            for i in range(3):
                result = self.output(*map(str, hosts), str(1000 + i), f"--after={after}")
                self.assertEqual(len(result["deferred"]), 6)
                self.assertEqual(len(result["procs"]), 19)
                self.assertEqual(len(result["sessions"]), min(16, len(set(result["herdr"].values()))))
                windows.update(result["procs"])
                sessions.update(result["sessions"])
                after = result["after"]
        self.assertEqual(windows, set(map(str, hosts)))
        self.assertEqual(sessions, {str(pid % 180) for pid in hosts})

    def test_rotation_when_only_the_window_limit_is_reached(self):
        for pid in (10, 20, 30):
            self.proc(pid, "foot", [pid + 1])
            self.proc(pid + 1, "pi")
        with patch.object(agents, "MAX_WINDOWS", 2):
            first = self.output("10", "20", "30")
            second = self.output("10", "20", "30", "--after=" + str(first["after"]))
        self.assertEqual(first["deferred"], [30])
        self.assertEqual(second["deferred"], [20])
        self.assertIn("30", second["procs"])

    def test_agent_tools_are_skipped_but_sibling_sessions_are_visible(self):
        self.proc(10, "ghostty", [11, 12])
        self.proc(11, "codex", [13])
        self.proc(12, "bash", [14])
        self.proc(13, "herdr", argv=["herdr", "--session", "tool"])
        self.proc(14, "herdr", argv=["herdr", "--session", "client"])
        result = self.output("10")
        self.assertEqual(result["procs"], {"10": "codex"})
        self.assertEqual(result["herdr"], {"10": "client"})
        self.assertFalse(any("/13/" in c.args[0] for c in self.read.call_args_list))

    def test_scripts_and_herdr_commands_always_stop_the_walk(self):
        self.proc(10, "ghostty", [11, 12, 13, 14, 15, 16])
        self.proc(11, "claude")
        self.proc(12, "node", [22], ["node", "/usr/bin/copilot"])
        self.proc(13, "python3", [23], ["python3", "/usr/bin/hermes"])
        self.proc(14, "herdr", [24], ["herdr", "--session", "wrong", "pane", "list"])
        self.proc(15, "herdr", [25], ["herdr", "server"])
        self.proc(16, "bash", [26])
        for pid in (22, 23, 24, 25):
            self.proc(pid, "herdr", argv=["herdr", "--session", "tool"])
        self.proc(26, "herdr", argv=["herdr", "session", "attach", "work"])
        for flags in ([], ["--status-only"], ["--icons-only"]):
            result = self.output(*flags, "10")
            self.assertEqual(result["herdr"], {"10": "work"})
            self.assertEqual(result["procs"], {} if "--status-only" in flags else {"10": "claude"})
        self.assertFalse(any(Path(c.args[0]).parent.name in ("22", "23", "24", "25")
                             for c in self.read.call_args_list))

    def test_slow_session_cannot_starve_later_clients(self):
        for pid, name in ((10, "slow"), (20, "fast"), (30, "fast")):
            self.proc(pid, "ghostty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["herdr", "--session", name])
        now = 100

        def capture(cmd, deadline):
            nonlocal now
            if cmd[2] == "slow":
                now = deadline  # A hung server uses its entire slice.
                return None
            self.assertGreater(deadline, now)
            self.assertLessEqual(deadline, start + 2)
            return json.dumps({"result": {"snapshot": {"agents": [{"agent": "pi", "agent_status": status}]}}})

        self.snapshot.side_effect = capture
        with patch.object(agents.time, "monotonic", lambda: now):
            for status in ("working", "blocked"):
                start = now
                result = self.output("10", "20", "30")
                self.assertNotIn("slow", result["sessions"])
                self.assertEqual(result["sessions"]["fast"][0]["agent_status"], status)
                self.assertLessEqual(now, start + 2)
        self.assertEqual(self.snapshot.call_count, 6)
        # A short timeout queues a long turn. Failure on that turn must be
        # reported as a failure, without starving the other client.
        self.assertEqual(result["deferredSessions"], ["slow"])
        start = now
        with patch.object(agents.time, "monotonic", lambda: now):
            retry = self.output("10", "20", "30", "--after=" + str(result["after"]))
        self.assertEqual(retry["deferredSessions"], [])
        self.assertEqual(list(retry["sessions"]), ["fast"])

    def test_slow_sessions_use_the_surplus_and_the_seventeenth_gets_a_turn(self):
        pids = list(range(10, 180, 10))
        for pid in pids:
            self.proc(pid, "kitty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["herdr", "--session", str(pid)])
        now = 100

        def capture(cmd, deadline):
            nonlocal now
            elapsed = 0.22 if cmd[2] in ("10", "20") else 0.01
            if now + elapsed > deadline:
                now = deadline
                return None
            now += elapsed
            return b'{"result":{"snapshot":{"agents":[{"agent":"pi","agent_status":"blocked"}]}}}'

        self.snapshot.side_effect = capture
        with patch.object(agents.time, "monotonic", lambda: now):
            first = self.output(*map(str, pids))
            self.assertEqual(first["sessions"]["10"][0]["agent_status"], "blocked")
            self.assertEqual(first["sessions"]["20"][0]["agent_status"], "blocked")
            self.assertNotIn("170", first["sessions"])
            self.assertEqual(first["deferredSessions"], ["170"])
            self.assertEqual(self.snapshot.call_count, 17)
            self.assertLessEqual(now, 102)
            second = self.output(*map(str, pids), "--after=" + str(first["after"]))
        self.assertIn("170", second["sessions"])
        self.assertEqual(len(second["sessions"]), 16)

    def test_a_full_queue_of_slow_servers_still_makes_progress(self):
        pids = list(range(10, 170, 10))
        for pid in pids:
            self.proc(pid, "kitty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["herdr", "--session", str(pid)])
        now = 100

        def capture(cmd, deadline):
            nonlocal now
            if now + 0.22 > deadline:
                now = deadline
                return None
            now += 0.22
            return b'{"result":{"snapshot":{"agents":[]}}}'

        self.snapshot.side_effect = capture
        after = 0
        seen = set()
        with patch.object(agents.time, "monotonic", lambda: now):
            for _ in pids:
                start = now
                result = self.output(*map(str, pids), "--after=" + str(after))
                self.assertLessEqual(now, start + 2)
                seen.update(result["sessions"])
                after = result["after"]
        self.assertEqual(seen, set(map(str, pids)))

    def test_long_turn_recovers_a_session_that_cannot_finish_in_two_short_slices(self):
        costs = dict(zip("ABCDEFGH", (0.45, 0.03, 0.03, 0.03, 0.03, 0.03, 0.76, 0.12)))
        pids = list(range(10, 90, 10))
        for pid, name in zip(pids, costs):
            self.proc(pid, "kitty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["herdr", "--session", name])
        now = 0

        def capture(cmd, deadline):
            nonlocal now
            self.assertLessEqual(deadline, start + 2)
            end = now + costs[cmd[2]]
            now = min(deadline, end)
            if end <= deadline:
                return b'{"result":{"snapshot":{"agents":[]}}}'

        self.snapshot.side_effect = capture
        after = 0
        with patch.object(agents.time, "monotonic", lambda: now):
            for _ in range(4):
                seen = set()
                for _ in pids:
                    start = now
                    result = self.output(*map(str, pids), "--after=" + str(after))
                    seen.update(result["sessions"])
                    after = result["after"]
                self.assertEqual(seen, set(costs))

    def test_menu_target_survives_ranking_changes_but_not_removal(self):
        self.proc(10, "foot", [11])
        self.proc(11, "herdr", argv=["herdr"])
        rows = [{"agent": "pi", "pane_id": f"w1:p{i}"} for i in range(9)]

        def panes(*args):
            self.snapshot.return_value = json.dumps({"result": {"snapshot": {"agents": rows}}})
            return [r["pane_id"] for r in self.output("--status-only", "10", *args)["sessions"]["default"]]

        self.assertEqual(panes()[7], "w1:p7")
        rows[8]["agent_status"] = "blocked"
        self.assertNotIn("w1:p7", panes())
        self.assertEqual(panes("--pane=w1:p7"), ["w1:p7"])
        rows.pop(7)
        self.assertEqual(panes("--pane=w1:p7"), [])

    def test_herdr_client_and_bounded_menu(self):
        for pid in (10, 20):
            self.proc(pid, "ghostty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["/bin/herdr", "--session", "work"])
        rows = [{"agent": "cursor", "agent_status": "idle", "cwd": "/private/site", "pane_id": "w1:p1"},
                {"agent": "pi", "terminal_title_stripped": "a" * 10000, "pane_id": "--bad"}] * 5
        rows.append({"agent": "claude", "agent_status": "blocked", "cwd": "/private/hidden", "pane_id": "w2:p9"})
        self.snapshot.return_value = json.dumps({"result": {"snapshot": {"agents": rows}}}).encode()
        result = self.output("10", "20")
        self.assertEqual(result["herdr"], {"10": "work", "20": "work"})
        self.snapshot.assert_called_once()
        self.assertEqual(self.snapshot.call_args.args[0], ["herdr", "--session", "work", "api", "snapshot"])
        menu = result["sessions"]["work"]
        self.assertEqual(len(menu), 8)
        self.assertEqual(menu[0], {"agent": "claude", "agent_status": "blocked", "title": "hidden", "pane_id": "w2:p9"})
        self.assertEqual(menu[1]["title"], "site")
        self.assertEqual(menu[1]["pane_id"], "w1:p1")
        self.assertEqual(menu[2]["pane_id"], "")
        self.assertEqual(len(menu[2]["title"]), 128)
        self.assertNotIn("private", json.dumps(result))
        self.assertNotIn("title", self.output("--icons-only", "10")["sessions"]["work"][0])
        for arg in ("--machine=remote", "--remote", "--session=../bad", "server", "api", "agent",
                    "pane", "tab", "workspace", "notification", "status", "--help", "--version"):
            self.assertIsNone(agents.herdr_session(["herdr", "--session", "work", arg]))
        for args in (["pane", "list"], ["session", "list"], ["--session"], ["--session=../bad"],
                     ["session", "attach", "--bad"], ["--socket", "/tmp/example"]):
            self.assertIsNone(agents.herdr_session(["herdr", *args]))
        self.assertEqual(agents.herdr_session(["herdr"]), "default")
        self.assertEqual(agents.herdr_session(["herdr", "--handoff", "--session=work"]), "work")

    def test_work_and_argument_limits(self):
        self.proc(10, "foot", [11, 12])
        self.proc(11, "herdr", argv=["herdr", "a" * 5000, "--remote"])
        self.proc(12, "codex")
        with patch.object(agents, "PROCS_PER_WINDOW", 1):
            result = self.output("10")
        self.assertEqual(result["procs"], {})
        self.snapshot.assert_not_called()
        self.assertEqual(self.read.call_args_list[-1].args[1], 4097)

    def t3_database(self):
        dbdir = self.root / "userdata"
        dbdir.mkdir()
        path = dbdir / "statev2.sqlite"
        db = sqlite3.connect(path)
        db.executescript("""
          CREATE TABLE orchestration_v2_projection_threads
            (thread_id, title, payload_json, updated_at TEXT, archived_at, deleted_at);
          CREATE TABLE orchestration_v2_projection_runs
            (run_id, thread_id, status, completed_at, ordinal);
          CREATE TABLE orchestration_v2_projection_runtime_requests
            (thread_id, status, kind);
          INSERT INTO orchestration_v2_projection_threads VALUES
            (40, 'hidden', '{"lineage":{"parentThreadId":1}}', 40, NULL, NULL),
            (41, 'archived', '{}', 41, 1, NULL);
        """)
        db.executemany("INSERT INTO orchestration_v2_projection_threads VALUES (?, ?, '{}', ?, NULL, NULL)",
                       [(i, str(i) * 1000, f"2026-12-{i + 1:02d}") for i in range(20)])
        self.addCleanup(db.close)
        return db, path

    def test_t3_query_uses_a_bounded_read_only_projection(self):
        db, path = self.t3_database()
        db.executescript("""
          INSERT INTO orchestration_v2_projection_runs VALUES (1, 0, 'completed', '1', 1), (2, 0, 'running', NULL, 2);
          INSERT INTO orchestration_v2_projection_runtime_requests VALUES (0, 'pending', 'question'), (1, 'pending', 'auth_refresh');
        """)
        db.commit()
        before = path.read_bytes()
        rows = self.output("--t3-only")
        self.assertEqual(len(rows), 12)
        self.assertEqual((rows[0]["run"], rows[0]["pending"]), ("running", 1))
        self.assertEqual(rows[1]["title"], "19" * 64)
        self.assertEqual(path.read_bytes(), before)
        self.read.assert_not_called()
        self.snapshot.assert_not_called()

    def test_t3_target_uses_the_thread_id_even_beyond_the_query_limit(self):
        db, _ = self.t3_database()
        db.commit()
        self.assertEqual(self.output("--t3-only")[7]["id"], 12)
        db.execute("INSERT INTO orchestration_v2_projection_runs VALUES (1, 0, 'waiting', NULL, 1)")
        db.commit()
        self.assertEqual(self.output("--t3-only")[8]["id"], 12)
        self.assertEqual(self.output("--t3-only", "--thread=12"), [{"id": 12}])
        db.execute("UPDATE orchestration_v2_projection_threads SET updated_at='0' WHERE thread_id=12")
        db.commit()
        self.assertNotIn(12, [r["id"] for r in self.output("--t3-only")])
        self.assertEqual(self.output("--t3-only", "--thread=12"), [{"id": 12}])
        db.execute("UPDATE orchestration_v2_projection_threads SET deleted_at=1 WHERE thread_id=12")
        db.execute("UPDATE orchestration_v2_projection_threads SET thread_id='th-2' WHERE thread_id=2")
        db.commit()
        self.assertEqual(self.output("--t3-only", '--thread="th-2"'), [{"id": "th-2"}])
        for target in (12, 40, 41, "missing", "' OR 1=1 --"):
            self.assertEqual(self.output("--t3-only", "--thread=" + json.dumps(target)), [])
        self.read.assert_not_called()
        self.snapshot.assert_not_called()

    def test_t3_badge_includes_threads_outside_the_recent_menu(self):
        db, _ = self.t3_database()
        db.executemany("INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, 'running', NULL, 1)",
                       [(i, i) for i in range(13)])
        db.executemany("INSERT INTO orchestration_v2_projection_runtime_requests VALUES (?, 'pending', 'approval')",
                       [(0,), (40,), (41,)])
        db.commit()
        rows = self.output("--t3-only")
        self.assertEqual(len(rows), 12)
        self.assertEqual(rows[0]["pending"], 1)
        self.assertEqual((rows[0]["strongest"], rows[0]["workingCount"]), (3, 12))
        db.execute("DELETE FROM orchestration_v2_projection_runtime_requests WHERE thread_id = 0")
        db.commit()
        totals = self.output("--t3-only")[0]
        self.assertEqual((totals["strongest"], totals["workingCount"]), (2, 13))

        db.execute("DELETE FROM orchestration_v2_projection_runs")
        db.execute("INSERT INTO orchestration_v2_projection_runs VALUES (1, 0, 'failed', '2020', 2)")
        db.commit()
        rows = self.output("--t3-only")
        self.assertEqual(rows[0]["run"], "failed")
        self.assertEqual(rows[0]["strongest"], 3)
        db.execute("UPDATE orchestration_v2_projection_runs SET status = 'completed'")
        db.commit()
        self.assertEqual(self.output("--t3-only")[0]["strongest"], 1)
        db.execute("""UPDATE orchestration_v2_projection_threads
                      SET payload_json = '{"lastVisitedAt":"2021"}' WHERE thread_id = 0""")
        db.commit()
        self.assertEqual(self.output("--t3-only")[0]["strongest"], 0)

    def test_t3_decisions_precede_newer_errors_even_without_indexes(self):
        db, _ = self.t3_database()
        db.executemany("INSERT INTO orchestration_v2_projection_threads VALUES (?, 'extra', '{}', '1', NULL, NULL)",
                       [(i,) for i in range(100, 3400)])
        db.executemany("INSERT INTO orchestration_v2_projection_runtime_requests VALUES (?, 'closed', 'approval')",
                       [(i,) for i in range(27000)])
        db.executemany("INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, 'failed', '2027', 1)",
                       [(i, i) for i in range(2, 20)])
        db.execute("INSERT INTO orchestration_v2_projection_runs VALUES (1, 1, 'waiting', NULL, 1)")
        db.execute("INSERT INTO orchestration_v2_projection_runtime_requests VALUES (0, 'pending', 'approval')")
        db.commit()
        rows = self.output("--t3-only")
        self.assertEqual([r["id"] for r in rows[:2]], [1, 0])
        self.assertTrue(all(r["run"] == "failed" for r in rows[2:]))
        self.assertEqual(rows[0]["strongest"], 3)

    def test_t3_distinguishes_sql_errors_from_empty_results(self):
        db, _ = self.t3_database()
        db.execute("DELETE FROM orchestration_v2_projection_threads")
        db.commit()
        self.assertEqual(self.output("--t3-only"), [])
        db.execute("DROP TABLE orchestration_v2_projection_runs")
        self.assertIsNone(self.output("--t3-only"))


class SnapshotLimit(unittest.TestCase):
    def test_output_is_capped_before_parsing(self):
        small = [sys.executable, "-S", "-c", "print('{}')"]
        self.assertEqual(agents.read_snapshot(small, time.monotonic() + 2), b"{}\n")
        cmd = [sys.executable, "-S", "-c", "print('x' * 100000)"]
        with patch.object(agents, "SNAPSHOT_CAP", 1024):
            self.assertIsNone(agents.read_snapshot(cmd, time.monotonic() + 2))


if __name__ == "__main__":
    unittest.main()
