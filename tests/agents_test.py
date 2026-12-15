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
                self.assertEqual(result["sessions"]["slow"], [])
                self.assertEqual(result["sessions"]["fast"][0]["agent_status"], status)
        self.assertEqual(self.snapshot.call_count, 4)

    def test_herdr_client_and_bounded_menu(self):
        for pid in (10, 20):
            self.proc(pid, "ghostty", [pid + 1])
            self.proc(pid + 1, "herdr", argv=["/bin/herdr", "--session", "work"])
        rows = [{"agent": "cursor", "agent_status": "idle", "cwd": "/private/site", "pane_id": "w1:p1"},
                {"agent": "pi", "terminal_title_stripped": "a" * 10000, "pane_id": "--bad"}] * 5
        rows.append({"agent": "claude", "agent_status": "blocked", "cwd": "/private/hidden"})
        self.snapshot.return_value = json.dumps({"result": {"snapshot": {"agents": rows}}}).encode()
        result = self.output("10", "20")
        self.assertEqual(result["herdr"], {"10": "work", "20": "work"})
        self.snapshot.assert_called_once()
        self.assertEqual(self.snapshot.call_args.args[0], ["herdr", "--session", "work", "api", "snapshot"])
        menu = result["sessions"]["work"]
        self.assertEqual(menu[0]["title"], "site")
        self.assertEqual(menu[0]["pane_id"], "w1:p1")
        self.assertEqual(menu[1]["pane_id"], "")
        self.assertEqual(len(menu[1]["title"]), 128)
        self.assertEqual(menu[-1], {"agent": "claude", "agent_status": "blocked"})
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


class SnapshotLimit(unittest.TestCase):
    def test_output_is_capped_before_parsing(self):
        small = [sys.executable, "-S", "-c", "print('{}')"]
        self.assertEqual(agents.read_snapshot(small, time.monotonic() + 2), b"{}\n")
        cmd = [sys.executable, "-S", "-c", "print('x' * 100000)"]
        with patch.object(agents, "SNAPSHOT_CAP", 1024):
            self.assertIsNone(agents.read_snapshot(cmd, time.monotonic() + 2))


if __name__ == "__main__":
    unittest.main()
