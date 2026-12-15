"""Filesystem tests use a private HOME and a simulated compositor."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("store", Path(__file__).resolve().parents[1] / "scripts/state.py")
store = importlib.util.module_from_spec(spec)
spec.loader.exec_module(store)


class StateTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        home = Path(tmp.name)
        env = patch.dict(os.environ, HOME=tmp.name, XDG_STATE_HOME=str(home / "state"),
                         HYPRLAND_INSTANCE_SIGNATURE="fake", XDG_RUNTIME_DIR=tmp.name)
        self.log = home / "events"
        self.journal = home / ".config/omarchy" / store.JOURNAL
        guard = patch.object(store, "dispatch", side_effect=AssertionError("Unexpected IPC"))
        guard.start()
        self.addCleanup(guard.stop)
        env.start()
        self.addCleanup(env.stop)
        self.file = home / ".config/omarchy/spacedock.json"
        self.file.parent.mkdir(parents=True)
        self.layouts = home / "state/omarchy/workspace-layouts"
        self.layouts.mkdir(parents=True)
        self.first = self.layouts / "1.lua"
        self.second = self.layouts / "2.lua"
        self.layout = 'o.workspace_mode({ workspace = "1", mode = "scrolling" })\n'
        self.first.write_text(self.layout)
        self.req = {"op": "move", "revision": "missing", "ids": [1, 2], "changes": {"pins": {"2": ["foot"]}}}

    def simulate(self, lua):
        # Run the real encoded command. No client, socket or live compositor.
        fixture = """
        local ws = { [1]={id=1, monitor={name="DP-1"}} }
        local function event(message)
          local file = assert(io.open(os.getenv("HOME") .. "/events", "a"))
          file:write(message, "\\n")
          file:close()
        end
        hl = {
          dsp={workspace={change_id=function(spec) return spec end}},
          get_workspace=function(id) return ws[id] end,
          get_windows=function() return {} end,
          get_config=function() return "dwindle" end,
          dispatch=function(spec)
            local from = tonumber(spec.workspace)
            event("move " .. from .. " " .. spec.id)
            ws[spec.id], ws[from] = ws[from], nil
            ws[spec.id].id = spec.id
          end
        }
        o = { workspace_mode = function(s) event(s.workspace .. " " .. s.mode) end }
        """
        result = subprocess.run(["lua", "-"], input=fixture + lua, text=True, capture_output=True, timeout=1)
        if result.returncode:
            raise ValueError(result.stderr)

    def test_move_merges_independent_edits_to_either_config_inode(self):
        before = {"pins": {"1": ["foot"]}, "opacity": 90}
        for commit in (False, True):
            self.file.write_text(json.dumps(before))
            self.req["revision"] = self.read()["revision"]
            with self.file.open("r+") as writer:
                def edit(lua):
                    if commit:
                        writer.write(json.dumps({**before, "opacity": 55}))
                        writer.truncate()
                        writer.flush()
                        self.simulate(lua)
                    else:
                        current = json.loads(self.file.read_text())
                        self.file.write_text(json.dumps({**current, "opacity": 55}))
                        raise ValueError()

                with patch.object(store, "dispatch", edit):
                    if commit:
                        result = store.process(self.req)
                        self.assertEqual(result, self.read())
                    else:
                        with self.assertRaises(ValueError):
                            store.process(self.req)
            self.assertEqual(self.read()["value"], {"pins": {"2" if commit else "1": ["foot"]}, "opacity": 55})
            self.assertEqual(self.first.exists(), not commit)
            self.assertEqual(self.second.exists(), commit)
            self.assertEqual(self.log.exists(), commit)
            self.assertFalse(self.journal.exists())

    def test_original_guest_number_is_reserved(self):
        monitors = self.layouts.parent / "monitors"
        monitors.mkdir()
        (monitors / "workspaces-merged").write_text("12\t1\tDP-2\n")
        with self.assertRaises(ValueError):
            store.process(self.req)
        self.assert_original()

    def test_move(self):
        with patch.object(store, "dispatch", self.simulate):
            out = store.process(self.req)
        self.assertEqual(self.log.read_text().splitlines(), ["move 1 100", "move 100 2", "2 scrolling", "1 dwindle"])
        self.assertEqual(self.second.read_text(), self.layout.replace('"1"', '"2"'))
        self.assertFalse(self.first.exists())
        self.assertEqual(self.read()["revision"], out["revision"])
        self.assertEqual(self.read()["value"], self.req["changes"])

    def read(self):
        return store.process({"op": "read"})

    def test_compositor_rejection(self):
        with patch.object(store, "dispatch", side_effect=ValueError):
            with self.assertRaises(ValueError):
                store.process(self.req)
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.second.exists())
        self.assertFalse(self.file.exists())

    def test_rollback_leaves_concurrent_edit(self):
        def reject(lua):
            self.second.write_text("external edit")
            raise ValueError()
        with patch.object(store, "dispatch", reject), patch("sys.stderr"), self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.second.read_text(), "external edit")
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.file.exists())

    def test_unknown_layout_and_borrowed_workspace(self):
        self.first.write_text('error("never execute")')
        with patch.object(store, "dispatch") as dispatch:
            with self.assertRaises(ValueError):
                store.process(self.req)
            self.first.write_text(self.layout)
            monitors = self.layouts.parent / "monitors"
            monitors.mkdir()
            (monitors / "workspaces-merged").write_text("1\t10\tDP-2\n")
            with self.assertRaises(ValueError):
                store.process(self.req)
            dispatch.assert_not_called()
        self.assertFalse(self.file.exists())

    def test_edit_preserves_keys_and_detects_conflict(self):
        self.file.write_text('{"custom": 123, "iconSize": 29}')
        request = {"op": "save", "revision": self.read()["revision"], "changes": {"iconSize": 40}}
        store.process(request)
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.read()["value"], {"custom": 123, "iconSize": 40})
        request["revision"] = self.read()["revision"]
        self.file.write_text('{"custom": 222, "iconSize": 25}')
        with self.assertRaises(ValueError):
            store.process(request)
        self.assertEqual(self.read()["value"]["custom"], 222)

    def assert_original(self):
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.second.exists())
        self.assertFalse(self.file.exists())
        self.assertFalse(self.journal.exists())
        self.assertEqual(list(self.file.parent.iterdir()), [])
        self.assertEqual(list(self.layouts.iterdir()), [self.first])

    def test_hotplug_after_staging(self):
        def late_guest(lua):
            self.assertTrue(self.second.exists() and self.file.exists())
            monitors = self.layouts.parent / "monitors"
            monitors.mkdir()
            (monitors / "workspaces-merged").write_text("2\t11\tDP-2\n")
            self.simulate(lua)

        with patch.object(store, "dispatch", late_guest), self.assertRaises(ValueError):
            store.process(self.req)
        self.assert_original()
        self.assertFalse(self.log.exists())

    def test_lost_reply_after_rotation(self):
        def lost(lua):
            self.simulate(lua)
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", lost):
            result = store.process(self.req)
        self.assertEqual(self.log.read_text().count("move 1 100"), 1)
        self.assertEqual(self.read()["revision"], result["revision"])
        self.assertEqual(self.read()["value"], self.req["changes"])
        self.assertTrue(self.second.exists())
        self.assertFalse(self.first.exists() or self.journal.exists())

    def test_late_command_cannot_run_after_timeout(self):
        def late(lua):
            self.lua = lua
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", late), self.assertRaises(ValueError):
            store.process(self.req)
        self.assert_original()
        with self.assertRaises(ValueError):
            self.simulate(self.lua)
        self.assertFalse(self.log.exists())

    def test_worker_stopped_after_rotation(self):
        def stop(lua):
            self.simulate(lua)
            raise SystemExit()

        with patch.object(store, "dispatch", stop), self.assertRaises(SystemExit):
            store.process(self.req)
        self.assertTrue(self.journal.exists())
        self.assertEqual(self.read()["value"], self.req["changes"])
        self.assertFalse(self.first.exists() or self.journal.exists())
        self.assertEqual(list(self.layouts.iterdir()), [self.second])

    def test_running_ticket_is_neither_replayed_nor_undone(self):
        def claim(lua):
            ready, = self.file.parent.glob("*.ready")
            self.running = ready.rename(ready.with_suffix(".running"))
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", claim), self.assertRaises(BlockingIOError):
            store.process(self.req)
        with self.assertRaises(BlockingIOError):
            self.read()
        self.assertTrue(self.journal.exists() and self.second.exists() and self.file.exists())
        self.running.rename(self.running.with_suffix(".ok"))
        self.assertEqual(self.read()["value"], self.req["changes"])
        self.assertFalse(self.journal.exists())

    def test_new_compositor_recovers_abandoned_claim(self):
        def claim(lua):
            ready, = self.file.parent.glob("*.ready")
            ready.rename(ready.with_suffix(".running"))
            raise SystemExit()

        with patch.object(store, "dispatch", claim), self.assertRaises(SystemExit):
            store.process(self.req)
        os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = "new-fake"
        with patch.object(store, "dispatch", self.simulate):
            self.assertEqual(self.read()["value"], {})
        self.assert_original()
        self.assertEqual(self.log.read_text().splitlines(), ["1 scrolling", "2 dwindle"])

    def test_interrupted_install_and_rollback(self):
        swap = store.swap
        for stop_at in range(1, 7):
            count = 0

            def interrupt(*args):
                nonlocal count
                swap(*args)
                count += 1
                if count == stop_at:
                    raise SystemExit()

            with self.subTest(stop_at=stop_at), patch.object(store, "swap", interrupt), \
                    patch.object(store, "dispatch", side_effect=ValueError), self.assertRaises(SystemExit):
                store.process(self.req)
            self.assertTrue(self.journal.exists())
            self.assertEqual(self.read()["value"], {})
            self.assert_original()

    def test_edit_between_check_and_replace(self):
        self.file.write_text('{"before":true}')
        req = {"op": "save", "revision": self.read()["revision"], "changes": {"opacity": 60}}
        swap = store.swap

        def edit(*args):
            if self.file.read_text() == '{"before":true}':
                self.file.write_text('{"external":true}')
            swap(*args)

        with patch.object(store, "swap", edit), self.assertRaises(ValueError):
            store.process(req)
        self.assertEqual(self.read()["value"], {"external": True})
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])

    def test_writer_holding_old_descriptor_across_exchange(self):
        self.file.write_text('{"before":true}')
        req = {"op": "save", "revision": self.read()["revision"], "changes": {"opacity": 60}}
        install = store.install
        with self.file.open("r+") as writer:
            def edit(*args):
                install(*args)
                writer.write('{"external":true}')
                writer.truncate()
                writer.flush()

            with patch.object(store, "install", edit), self.assertRaises(ValueError):
                store.process(req)
        self.assertEqual(self.read()["value"], {"external": True})
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])

    def test_edit_between_check_and_delete(self):
        swap = store.swap
        external = self.layout.replace("scrolling", "floating")

        def edit(fd, name, tmp, old, new):
            if name == "1.lua" and new == "missing":
                self.first.write_text(external)
            swap(fd, name, tmp, old, new)

        with patch.object(store, "swap", edit), patch.object(store, "dispatch", self.simulate), self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.first.read_text(), external)
        self.assertFalse(self.second.exists() or self.file.exists())
        self.assertEqual(self.log.read_text().splitlines(), ["1 floating", "2 dwindle"])

    def test_create_during_rollback_of_a_deletion(self):
        swap = store.swap
        external = self.layout.replace("scrolling", "floating")

        def create(fd, name, tmp, old, new):
            if name == "1.lua" and old == "missing":
                self.first.write_text(external)
            swap(fd, name, tmp, old, new)

        def reject(lua):
            if lua.endswith(",false)"):
                self.simulate(lua)
            else:
                raise ValueError()

        with patch.object(store, "swap", create), patch.object(store, "dispatch", reject), self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.first.read_text(), external)
        self.assertFalse(self.second.exists() or self.file.exists() or self.journal.exists())
        self.assertEqual(self.log.read_text().splitlines(), ["1 floating", "2 dwindle"])

    def test_concurrent_file_created_during_install(self):
        swap = store.swap

        def create(fd, name, tmp, old, new):
            if name == store.CONFIG:
                self.file.write_text('{"external":true}')
            swap(fd, name, tmp, old, new)

        with patch.object(store, "swap", create), self.assertRaises(FileExistsError):
            store.process(self.req)
        self.assertEqual(self.read()["value"], {"external": True})
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])
        self.assertEqual(list(self.layouts.iterdir()), [self.first])

    def test_restart_after_rollback_cleanup(self):
        self.file.write_text('{"before":true}')
        self.req["revision"] = self.read()["revision"]
        remove = store.remove

        def interrupt(fd, path):
            if path == store.JOURNAL:
                raise SystemExit()
            remove(fd, path)

        with patch.object(store, "remove", interrupt), patch.object(store, "dispatch", side_effect=ValueError), \
                self.assertRaises(SystemExit):
            store.process(self.req)
        self.assertTrue(self.journal.exists())
        self.assertEqual(self.read()["revision"], self.req["revision"])
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])

    def test_edit_between_rollback_check_and_swap(self):
        self.file.write_text('{"before":true}')
        self.req["revision"] = self.read()["revision"]
        swap = store.swap
        count = 0

        def edit(fd, name, tmp, old, new):
            nonlocal count
            if name == store.CONFIG:
                count += 1
                if count == 2:
                    self.file.write_text('{"external":true}')
            swap(fd, name, tmp, old, new)

        with patch.object(store, "swap", edit), patch.object(store, "dispatch", side_effect=ValueError), \
                self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.read()["value"], {"external": True})
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.second.exists())

    def test_concurrent_layout_and_default_after_install(self):
        def edit(lua):
            if not self.log.exists():
                self.second.write_text(self.second.read_text().replace("scrolling", "floating"))
                (self.layouts / "default.lua").write_text('o.workspace_mode({ default = "scrolling" })\n')
            self.simulate(lua)

        with patch.object(store, "dispatch", edit):
            store.process(self.req)
        events = self.log.read_text().splitlines()
        self.assertEqual(events.count("move 1 100"), 1)
        self.assertEqual(events[-2:], ["1 scrolling", "2 floating"])
        self.assertIn("floating", self.second.read_text())
        self.assertEqual(self.read()["value"], self.req["changes"])

    def test_default_changed_before_dispatch(self):
        install = store.install

        def edit(*args):
            install(*args)
            (self.layouts / "default.lua").write_text('o.workspace_mode({ default = "floating" })\n')

        with patch.object(store, "install", edit), patch.object(store, "dispatch", self.simulate), self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.log.read_text().splitlines(), ["1 scrolling", "2 floating"])
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.second.exists() or self.file.exists())

    def test_transient_and_permanent_lock(self):
        with patch.object(store.time, "sleep"), patch.object(store.fcntl, "flock", side_effect=[BlockingIOError, None]):
            self.assertEqual(self.read()["value"], {})
        with patch.object(store.time, "sleep"), patch.object(store.fcntl, "flock", side_effect=BlockingIOError) as lock:
            with self.assertRaises(BlockingIOError):
                self.read()
            self.assertEqual(lock.call_count, 6)

    def test_reject_bad_config(self):
        for raw in ("", "[]", "false", "{", '{"size": 1e9999}', " " * store.LIMIT + "{}", json.dumps({"folders": [{}]*65})):
            self.file.write_text(raw)
            with self.assertRaises(ValueError):
                self.read()
        self.file.unlink()
        self.file.symlink_to(self.first)
        with self.assertRaises(OSError):
            self.read()
        self.file.unlink()
        os.mkfifo(self.file)
        with self.assertRaises(ValueError):
            self.read()
        self.assertEqual(self.first.read_text(), self.layout)

    def test_failed_write(self):
        self.file.write_text('{"opacity": 60}')
        request = {"op": "save", "revision": self.read()["revision"], "changes": {"opacity": 70}}
        with patch.object(store.os, "replace", side_effect=OSError), self.assertRaises(OSError):
            store.process(request)
        self.assertEqual(self.read()["value"]["opacity"], 60)
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])


if __name__ == "__main__":
    unittest.main()
