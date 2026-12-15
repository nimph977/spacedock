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

    def syncing(self):
        return any(self.file.parent.glob("*.sync.ready"))

    def reject_move(self, lua):
        if not self.syncing():
            raise ValueError("Rejected move")
        self.simulate(lua)

    def test_move_merges_independent_edits_to_either_config_inode(self):
        before = {"pins": {"1": ["foot"]}, "opacity": 90}
        for commit in (False, True):
            self.file.write_text(json.dumps(before))
            self.req["revision"] = self.read()["revision"]
            with self.file.open("r+") as writer:
                def edit(lua):
                    if self.syncing():
                        return self.simulate(lua)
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
            self.assertEqual("move " in self.log.read_text(), commit)
            self.assertFalse(self.journal.exists())

    def test_both_guest_numbers_are_reserved_even_for_pins_alone(self):
        monitors = self.layouts.parent / "monitors"
        monitors.mkdir()
        self.file.write_text('{"pins":{"1":["foot"]}}')
        original = self.read()
        self.req["revision"] = original["revision"]
        for pair in ("1\t12", "12\t1"):
            (monitors / "workspaces-merged").write_text(pair + "\tDP-2\n")
            with self.subTest(pair=pair), self.assertRaises(ValueError):
                store.process(self.req)
            self.assertEqual(self.read(), original)
            self.assertEqual(self.first.read_text(), self.layout)
            self.assertFalse(self.journal.exists() or self.second.exists())

    def test_move(self):
        with patch.object(store, "dispatch", self.simulate):
            out = store.process(self.req)
        self.assertEqual(self.log.read_text().splitlines(), ["move 1 100", "move 100 2", "2 scrolling", "1 dwindle"])
        self.assertEqual(self.second.read_text(), self.layout.replace('"1"', '"2"'))
        self.assertFalse(self.first.exists())
        self.assertEqual(self.read()["revision"], out["revision"])
        self.assertEqual(self.read()["value"], self.req["changes"])

    def test_move_without_a_settings_patch_accepts_an_independent_edit(self):
        self.file.write_text('{"opacity":50}')
        self.req.update(revision=self.read()["revision"], changes={})

        def edit(lua):
            self.simulate(lua)
            self.file.write_text('{"opacity":75}')

        with patch.object(store, "dispatch", edit):
            result = store.process(self.req)
        self.assertEqual(result, self.read())
        self.assertEqual(result["value"], {"opacity": 75})
        self.assertEqual(self.log.read_text().count("move 1 100"), 1)

    def test_move_receipt_survives_another_reader_save_and_move(self):
        self.req["moveId"] = "abc-123"
        poll = {"op": "read", "ticket": "abc-123", "ids": [1, 2]}

        def stop(lua):
            self.simulate(lua)
            raise SystemExit()

        with patch.object(store, "dispatch", stop), self.assertRaises(SystemExit):
            store.process(self.req)
        # A different reader settles the journal before the original caller.
        revision = self.read()["revision"]
        self.assertFalse(self.journal.exists())
        saved = store.process({"op": "save", "saveId": "abc-123", "revision": revision, "changes": {"opacity": 55}})
        with patch.object(store, "dispatch", self.simulate):
            store.process(dict(self.req, moveId="abc-456", ids=[3, 4], changes={}, revision=saved["revision"]))
        self.assertEqual(store.process({"op": "read", "saveId": "abc-123"})["saveId"], "abc-123")
        for _ in range(2):
            result = store.process(poll)
            self.assertTrue(result["moved"])
            self.assertEqual(result["moveId"], "abc-123")
            self.assertEqual(result["value"], {"pins": {"2": ["foot"]}, "opacity": 55})
        self.assertFalse(store.process(dict(poll, ticket="abc-999"))["moved"])
        self.assertFalse(store.process(dict(poll, ids=[1, 3]))["moved"])
        self.assertEqual(self.log.read_text().count("move 1 100"), 1)

    def test_bad_default_after_move_retries_only_the_layout_refresh(self):
        default = self.layouts / "default.lua"
        self.req["moveId"] = "abc-123"
        poll = {"op": "read", "ticket": "abc-123", "ids": [1, 2]}

        def edit(lua):
            self.simulate(lua)
            default.write_text("invalid")

        with patch.object(store, "dispatch", edit), self.assertRaises(store.PendingMove):
            store.process(self.req)
        with self.assertRaises(store.PendingMove):
            store.process(poll)
        self.assertTrue(self.journal.exists())
        self.assertEqual(json.loads(self.file.read_text())["pins"], {"2": ["foot"]})
        default.write_text('o.workspace_mode({ default = "floating" })\n')
        with patch.object(store, "dispatch", self.simulate):
            self.assertTrue(store.process(poll)["moved"])
        self.assertTrue(store.process(poll)["moved"])
        self.assertFalse(self.journal.exists())
        self.assertEqual(self.log.read_text().splitlines(), [
            "move 1 100", "move 100 2", "2 scrolling", "1 dwindle", "1 floating", "2 scrolling"])

    def test_interruption_after_move_receipt_does_not_reconcile_pins_again(self):
        self.file.write_text('{"pins":{"1":["foot"]}}')
        self.req.update(revision=self.read()["revision"], moveId="abc-123")
        remove = store.remove

        def stop(fd, name):
            if name == store.JOURNAL:
                raise SystemExit()
            remove(fd, name)

        with patch.object(store, "dispatch", self.simulate), patch.object(store, "remove", stop), \
                self.assertRaises(SystemExit):
            store.process(self.req)
        self.assertTrue(self.journal.exists())
        # A later edit deliberately restores the previous map.
        self.file.write_text('{"pins":{"1":["foot"]}}')
        result = store.process({"op": "read", "ticket": "abc-123", "ids": [1, 2]})
        self.assertTrue(result["moved"])
        self.assertEqual(result["value"], {"pins": {"1": ["foot"]}})
        self.assertFalse(self.journal.exists())
        with self.assertRaises(ValueError):
            store.process(dict(self.req, revision=result["revision"]))
        self.assertEqual(self.log.read_text().count("move 1 100"), 1)

    def read(self):
        return store.process({"op": "read"})

    def test_reload_of_installed_layouts_before_rejection(self):
        def reload_then_reject(lua):
            if not self.syncing():
                self.assertFalse(self.first.exists())
                # Omarchy loads the staged layout in the same session.
                lua = ('o.workspace_mode({ workspace = "1", mode = hl.get_config("general.layout") })\n'
                       + self.second.read_text() + 'hl.dispatch = function() end\n' + lua)
            self.simulate(lua)

        with patch.object(store, "dispatch", reload_then_reject), self.assertRaises(ValueError):
            store.process(self.req)
        self.assert_original()
        self.assertEqual(self.log.read_text().splitlines(), ["1 dwindle", "2 scrolling", "1 scrolling", "2 dwindle"])

    def test_rollback_leaves_concurrent_edit(self):
        def reject(lua):
            self.second.write_text("external edit")
            raise ValueError()
        with patch.object(store, "dispatch", reject), patch("sys.stderr"), self.assertRaises(store.PendingMove) as waiting:
            store.process(self.req)
        self.assertIsInstance(waiting.exception.__cause__, ValueError)
        self.assertEqual(str(waiting.exception), json.loads(self.journal.read_text())["token"])
        self.assertEqual(self.second.read_text(), "external edit")
        self.assertEqual(self.first.read_text(), self.layout)
        self.assertFalse(self.file.exists())
        self.assertTrue(self.journal.exists())
        self.second.unlink()
        with patch.object(store, "dispatch", self.simulate):
            self.assertEqual(self.read()["value"], {})
        self.assert_original()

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
            if not self.syncing():
                self.assertTrue(self.second.exists() and self.file.exists())
                (monitors / "workspaces-merged").write_text(pair + "\tDP-2\n")
            self.simulate(lua)

        monitors = self.layouts.parent / "monitors"
        monitors.mkdir()
        # Only id 1 has a workspace object. Both columns protect id 2.
        for pair in ("2\t11", "11\t2"):
            with self.subTest(pair=pair), patch.object(store, "dispatch", late_guest), self.assertRaises(ValueError):
                store.process(self.req)
            self.assert_original()
            self.assertEqual(self.log.read_text().splitlines(), ["1 scrolling", "2 dwindle"])
            (monitors / "workspaces-merged").unlink()
            self.log.unlink()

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
            if self.syncing():
                return self.simulate(lua)
            self.lua = lua
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", late), self.assertRaises(ValueError):
            store.process(self.req)
        self.assert_original()
        with self.assertRaises(ValueError):
            self.simulate(self.lua)
        self.assertEqual(self.log.read_text().splitlines(), ["1 scrolling", "2 dwindle"])

    def test_failed_mode_undo_and_partial_refresh_retry_only_modes(self):
        def fail(lua):
            if not self.syncing():
                # The last forward call and the first undo both fail.
                self.simulate("""
                    local apply, calls = o.workspace_mode, 0
                    o.workspace_mode = function(spec)
                      calls = calls + 1
                      if calls == 2 then error("forward") end
                      if calls == 3 then return false end
                      apply(spec)
                    end
                """ + lua)
            else:
                self.assertTrue(any(self.file.parent.glob("*.repair")))
                self.assertEqual(self.first.read_text(), self.layout)
                self.assertFalse(self.second.exists() or self.file.exists())
                self.simulate("""
                    local apply = o.workspace_mode
                    o.workspace_mode = function(spec)
                      if spec.workspace == "2" then return false end
                      apply(spec)
                    end
                """ + lua)

        with patch.object(store, "dispatch", fail), self.assertRaises(store.PendingMove) as waiting:
            store.process(self.req)
        self.assertTrue(self.journal.exists())
        before = self.log.read_text().splitlines()
        self.assertEqual([x for x in before if x.startswith("move ")],
                         ["move 1 100", "move 100 2", "move 2 100", "move 100 1"])
        self.assertEqual(before[-1], "1 scrolling")
        (self.layouts / "default.lua").write_text('o.workspace_mode({ default = "floating" })\n')
        with patch.object(store, "dispatch", self.simulate):
            result = store.process({"op": "read", "ticket": str(waiting.exception)})
        self.assertFalse(result["moved"])
        self.assertEqual(result["value"], {})
        self.assertEqual(self.log.read_text().splitlines(), before + ["1 scrolling", "2 floating"])
        self.assertEqual(list(self.file.parent.iterdir()), [])

    def test_revoked_sync_cannot_claim_retry_or_overwrite_a_newer_mode(self):
        def timeout(lua):
            if not self.syncing():
                self.simulate(lua)
                self.second.write_text(self.second.read_text().replace("scrolling", "floating"))
                return
            self.late = lua
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", timeout), self.assertRaises(store.PendingMove) as waiting:
            store.process(self.req)
        self.assertTrue(self.journal.exists())
        self.assertFalse(self.syncing())
        self.assertIn("floating", self.late)
        self.second.write_text(self.second.read_text().replace("floating", "dwindle"))
        # A later edit to pins must survive even if it matches the old map.
        self.file.write_text('{"opacity":55}')
        before = self.log.read_text()

        def retry(lua):
            self.assertTrue(self.syncing())
            with self.assertRaises(ValueError):
                self.simulate(self.late)
            self.assertEqual(self.log.read_text(), before)
            self.simulate(lua)
            raise subprocess.TimeoutExpired("lost reply", 2)

        with patch.object(store, "dispatch", retry):
            result = store.process({"op": "read", "ticket": str(waiting.exception)})
        self.assertTrue(result["moved"])
        self.assertEqual(result["value"], {"opacity": 55})
        with self.assertRaises(ValueError):
            self.simulate(self.late)
        self.assertEqual(self.log.read_text(), before + "1 dwindle\n2 dwindle\n")
        self.assertEqual(before.count("move 1 100"), 1)
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])

    def test_worker_dies_before_queued_refresh_and_files_change(self):
        def stop(lua):
            if not self.syncing():
                raise ValueError("Rejected move")
            self.late = lua
            raise SystemExit()

        with patch.object(store, "dispatch", stop), self.assertRaises(SystemExit):
            store.process(self.req)
        self.assertTrue(self.syncing())
        self.first.write_text(self.layout.replace("scrolling", "floating"))
        # No worker has revoked this ticket yet. Lua must check its version.
        with self.assertRaisesRegex(ValueError, "Workspace layouts changed"):
            self.simulate(self.late)
        self.assertFalse(self.log.exists())
        with patch.object(store, "dispatch", self.simulate):
            self.assertEqual(self.read()["value"], {})
        self.assertEqual(self.log.read_text().splitlines(), ["1 floating", "2 dwindle"])
        self.assertEqual(list(self.file.parent.iterdir()), [])

    def test_claimed_refresh_waits_and_a_stale_ack_does_not_finish_it(self):
        def claim(lua):
            if not self.syncing():
                self.simulate(lua)
                self.second.unlink()
                return
            ready, = self.file.parent.glob("*.sync.ready")
            self.running = ready.rename(ready.with_suffix(".running"))
            raise subprocess.TimeoutExpired("fake", 2)

        with patch.object(store, "dispatch", claim), self.assertRaises(store.PendingMove) as waiting:
            store.process(self.req)
        poll = {"op": "read", "ticket": str(waiting.exception)}
        with self.assertRaises(store.PendingMove) as still_waiting:
            store.process(poll)
        self.assertEqual(str(still_waiting.exception), poll["ticket"])
        self.running.rename(self.running.with_suffix(".ok"))
        # Even if the compositor accepted the snapshot, a later edit wins.
        self.first.write_text(self.layout.replace("scrolling", "floating"))
        with patch.object(store, "dispatch", self.simulate):
            self.assertTrue(store.process(poll)["moved"])
        self.assertEqual(self.log.read_text().splitlines(), [
            "move 1 100", "move 100 2", "2 scrolling", "1 dwindle", "1 floating", "2 dwindle"])
        self.assertEqual(list(self.file.parent.iterdir()), [self.file])

    def test_new_compositor_replaces_an_abandoned_refresh_claim(self):
        def claim(lua):
            if not self.syncing():
                raise ValueError("Rejected move")
            ready, = self.file.parent.glob("*.sync.ready")
            ready.rename(ready.with_suffix(".running"))
            raise SystemExit()

        with patch.object(store, "dispatch", claim), self.assertRaises(SystemExit):
            store.process(self.req)
        os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = "new-fake"
        with patch.object(store, "dispatch", self.simulate):
            self.assertEqual(self.read()["value"], {})
        self.assert_original()
        self.assertEqual(self.log.read_text().splitlines(), ["1 scrolling", "2 dwindle"])

    def test_refresh_accepts_ten_full_layouts_and_default(self):
        self.req["ids"] = list(range(1, 11))
        expected = []
        for i in self.req["ids"]:
            mode = "scrolling" if i % 2 else "floating"
            layout = f'o.workspace_mode({{ workspace = "{i}", mode = "{mode}" }})'
            (self.layouts / f"{i}.lua").write_text(layout.ljust(store.LAYOUT_LIMIT))
            expected.append(f"{i} {mode}")
        default = 'o.workspace_mode({ default = "dwindle" })'
        (self.layouts / "default.lua").write_text(default.ljust(store.LAYOUT_LIMIT))
        with patch.object(store, "dispatch", self.reject_move), self.assertRaises(ValueError):
            store.process(self.req)
        self.assertEqual(self.log.read_text().splitlines(), expected)
        self.assertEqual(list(self.file.parent.iterdir()), [])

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
            with patch.object(store, "dispatch", self.simulate):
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

        with patch.object(store, "swap", create), patch.object(store, "dispatch", self.reject_move), \
                self.assertRaises(ValueError):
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

        with patch.object(store, "remove", interrupt), patch.object(store, "dispatch", self.reject_move), \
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

        with patch.object(store, "swap", edit), patch.object(store, "dispatch", self.reject_move), \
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
