"""Fake GVfs listings over a temporary directory. Never connect to a Trash service."""

import importlib.util
import io
import json
import os
from pathlib import Path
import signal
import tempfile
import unittest
from unittest.mock import patch

from gi.repository import Gio


spec = importlib.util.spec_from_file_location("trash", Path(__file__).parents[1] / "scripts/trash.py")
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)


class Trash:
    def __init__(self, base):
        self.home = base / "Trash"
        self.drive = base / "disk" / f".Trash-{os.getuid()}"
        self.paths = []

    def add(self, name, drive=False):
        root = self.drive if drive else self.home
        for directory in ("files", "info"):
            (root / directory).mkdir(exist_ok=True, parents=True)
        (root / "info" / (name + ".trashinfo")).write_text("[Trash Info]\nPath=/do-not-touch\n")
        target = root / "files" / name
        target.write_text("original")
        self.paths.append(target)
        return target

    def enumerate_children(self, attrs, flags, cancellable):
        self.entries = iter(self.paths)
        self.attrs = attrs
        self.flags = flags
        return self

    def next_file(self, cancellable):
        path = next(self.entries, None)
        if path is not None:
            file = Gio.File.new_for_path(str(path))
            item = file.query_info(self.attrs, self.flags, None)
            item.set_attribute_string("standard::target-uri", file.get_uri())
            return item

    def close(self, cancellable):
        pass


class Empty(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.trash = Trash(Path(self.temp.name))
        directories = patch.object(helper.GLib, "get_user_data_dir", return_value=self.temp.name)
        directories.start()
        self.addCleanup(directories.stop)

    def confirm(self):
        return helper.snapshot(self.trash, len(self.trash.paths))[0]

    def records(self):
        return list((Path(self.temp.name) / "spacedock").glob("trash-pending*"))

    def archives(self):
        return list((Path(self.temp.name) / "spacedock").glob("trash-unresolved-*.json"))

    def interrupt(self, source, before=False, recovering=False):
        # Kill only our child. Build the fake listing up front so the
        # forked worker runs no GIO or service code.
        if not recovering:
            snapshot = helper.snapshot(self.trash, len(self.trash.paths))
        rename = helper.rename

        def stop(parent, name, target):
            match = (target if recovering else name) == source
            if not (match and before):
                rename(parent, name, target)
            if match:
                os.kill(os.getpid(), signal.SIGKILL)

        pid = os.fork()
        if pid == 0:
            try:
                with patch.object(helper, "rename", stop):
                    if recovering:
                        helper.main(["recover"])
                    else:
                        with patch.object(helper, "snapshot", return_value=snapshot):
                            helper.empty(self.trash, len(self.trash.paths), snapshot[0])
            finally:
                os._exit(1)
        _, status = os.waitpid(pid, 0)
        self.assertEqual(os.waitstatus_to_exitcode(status), -signal.SIGKILL)

    def recover(self):
        # No GVfs listing is needed, even for an apparently empty Trash.
        with patch.object(helper.Gio, "File") as file:
            self.assertEqual(helper.main(["recover"]), 0)
            file.new_for_uri.assert_not_called()
        self.assertFalse((Path(self.temp.name) / "spacedock" / helper.PENDING).exists())
        self.assertEqual(self.records(), [])

    def test_move_out_after_first_unlink_stops_even_through_open_subdirectory(self):
        path = self.trash.add("photos")
        path.unlink()
        (path / "sub").mkdir(parents=True)
        for i in range(10):
            (path / "sub" / str(i)).write_text(str(i))
        meta = self.trash.home / "info/photos.trashinfo"
        backup = meta.read_bytes()
        rescued = self.trash.home.parent / "rescued"
        digest = self.confirm()
        unlink = os.unlink
        progress = []

        def rescue(name, **kwargs):
            unlink(name, **kwargs)
            if not rescued.exists():
                reserved, = path.parent.iterdir()
                reserved.rename(rescued)

        with patch.object(helper.os, "unlink", rescue), self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, digest, lambda done, total: progress.append((done, total)))
        self.assertEqual(progress, [(1, 12)])
        sub, = rescued.iterdir()
        self.assertEqual({p.name: p.read_text() for p in sub.iterdir()}, {str(i): str(i) for i in range(1, 10)})
        with self.assertRaises(helper.Changed):
            helper.main(["recover"])
        self.assertEqual(meta.read_bytes(), backup)
        self.assertEqual(len(self.records()), 1)
        rescued.rename(path)
        self.recover()
        self.assertEqual(len(list((path / "sub").iterdir())), 9)

    def test_replaced_files_directory_after_claim_never_loses_the_child(self):
        path = self.trash.add("folder")
        path.unlink()
        path.mkdir()
        (path / "child").write_text("keep")
        rescued = self.trash.home.parent / "rescued"
        digest = self.confirm()
        rename = helper.rename

        def move_files(parent, name, reserved):
            rename(parent, name, reserved)
            if name == "child":
                path.parent.rename(rescued)
                path.parent.mkdir()

        with patch.object(helper, "rename", move_files), self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, digest)
        folder, = rescued.iterdir()
        child, = folder.iterdir()
        self.assertEqual(child.read_text(), "keep")
        self.assertTrue((self.trash.home / "info/folder.trashinfo").exists())
        path.parent.rmdir()
        rescued.rename(path.parent)
        self.recover()
        self.assertEqual((path / "child").read_text(), "keep")

    def test_move_before_first_claim_keeps_metadata_and_backup(self):
        path = self.trash.add("photos")
        renamed = path.with_name("renamed")
        meta = self.trash.home / "info/photos.trashinfo"
        backup = meta.read_bytes()
        digest = self.confirm()
        claim = helper.claim

        def move_first(parent, name, *args):
            if name == "photos":
                path.rename(renamed)
            return claim(parent, name, *args)

        with patch.object(helper, "claim", move_first), self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, digest)
        self.assertEqual(renamed.read_text(), "original")
        self.assertEqual(meta.read_bytes(), backup)
        self.assertEqual(len(self.records()), 1)
        meta.unlink()
        with self.assertRaises(helper.Changed):
            helper.main(["recover"])
        renamed.rename(path)
        self.recover()
        self.assertEqual(meta.read_bytes(), backup)
        self.assertEqual(path.read_text(), "original")

    def test_kill_between_unlink_and_receipt_keeps_backup_and_requires_fresh_confirmation(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        original = info.read_bytes()
        old = self.confirm()
        self.interrupt(helper.PENDING + ".claimed", before=True)
        self.assertFalse(path.exists())
        self.assertEqual(list(path.parent.iterdir()), [])
        record, = self.records()
        backup = record.read_bytes()
        self.trash.paths.clear()
        new = self.trash.add("new")
        self.recover()
        self.recover()
        archive, = self.archives()
        self.assertEqual(archive.read_bytes(), backup)
        self.assertEqual(bytes.fromhex(json.loads(backup)[4]), original)
        self.assertEqual(info.read_bytes(), original)
        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, old)
        self.assertEqual(new.read_text(), "original")
        with helper.journal() as state:
            fresh, _ = helper.checked_snapshot(state, self.trash, 1)
        helper.empty(self.trash, 1, fresh)
        self.assertFalse(new.exists())
        self.assertEqual(archive.read_bytes(), backup)
        self.assertEqual(info.read_bytes(), original)

    def test_missing_metadata_does_not_authorize_discarding_an_ambiguous_claim(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        other = self.trash.home / "other"
        other.write_text("foreign")
        self.interrupt(helper.PENDING + ".claimed", before=True)
        info.unlink()
        record, = self.records()
        raw = record.read_bytes()
        reserved = json.loads(raw)[2][3]
        for target in (path.parent / reserved, info.parent / (reserved + ".trashinfo")):
            other.rename(target)
            with self.assertRaises(helper.Changed):
                helper.main(["recover"])
            self.assertEqual(record.read_bytes(), raw)
            self.assertEqual(target.read_text(), "foreign")
            target.rename(other)
        incomplete = json.loads(raw)
        incomplete[4] = ""
        record.write_text(json.dumps(incomplete))
        with self.assertRaises(helper.Changed):
            helper.main(["recover"])
        record.write_bytes(raw)
        self.recover()
        archive, = self.archives()
        self.assertEqual(archive.read_bytes(), raw)
        self.assertFalse(info.exists())

    def test_kill_after_rmdir_and_during_archive_checks_volume_and_keeps_reused_name(self):
        path = self.trash.add("folder", drive=True)
        path.unlink()
        path.mkdir()
        (path / "child").touch()
        other = self.trash.drive / "other"
        other.write_text("new")
        info = self.trash.drive / "info/folder.trashinfo"
        original = info.read_bytes()
        self.interrupt(helper.journal_name(self.trash.drive) + ".claimed", before=True)
        record, = self.records()
        raw = record.read_bytes()
        reserved = json.loads(raw)[2][3]
        info.unlink()
        other.rename(path)
        info.write_text("new metadata")
        marker = self.trash.drive / helper.VOLUME_ID
        token = marker.read_bytes()
        marker.write_bytes(b"0" * 32 if token != b"0" * 32 else b"1" * 32)
        with self.assertRaises(helper.Changed):
            helper.main(["recover"])
        self.assertEqual(record.read_bytes(), raw)
        self.assertEqual(self.archives(), [])
        marker.write_bytes(token)
        self.interrupt(f"trash-unresolved-{reserved[-32:]}.json", recovering=True)
        self.recover()
        archive, = self.archives()
        self.assertEqual(archive.read_bytes(), raw)
        self.assertEqual(bytes.fromhex(json.loads(raw)[4]), original)
        self.assertEqual(path.read_text(), "new")
        self.assertEqual(info.read_text(), "new metadata")

    def test_failed_deletion_receipt_still_reports_completed_unlink(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        original = info.read_bytes()
        snapshot = helper.snapshot(self.trash, 1)
        output = io.StringIO()
        rename = helper.rename

        def fail_receipt(parent, name, target):
            if target == helper.PENDING + ".deleted":
                raise OSError
            rename(parent, name, target)

        with (patch.object(helper.Gio, "File"), patch.object(helper, "rename", fail_receipt),
              patch.object(helper, "snapshot", return_value=snapshot),
              patch.object(helper.sys, "stdin") as stream, patch.object(helper.sys, "stdout", output),
              patch.object(helper.signal, "signal")):
            stream.buffer = io.BytesIO((snapshot[0] + "\n").encode())
            self.assertEqual(helper.main(["empty", "1"]), 3)
        self.assertEqual(output.getvalue(), "1 1\n")
        self.assertFalse(path.exists())
        self.assertEqual(info.read_bytes(), original)
        self.recover()
        archive, = self.archives()
        self.assertEqual(bytes.fromhex(json.loads(archive.read_bytes())[4]), original)

    def test_recovery_checks_descendants_of_manually_restored_directories(self):
        path = self.trash.add("folder")
        path.unlink()
        (path / "sub").mkdir(parents=True)
        leaf = path / "sub/child"
        leaf.write_text("safe")
        self.interrupt("child")
        reserved, = path.parent.iterdir()
        reserved.rename(path)
        sub, = path.iterdir()
        sub.rename(path / "sub")
        self.interrupt("child", recovering=True)
        self.recover()
        self.assertEqual(leaf.read_text(), "safe")
        self.assertEqual(list(leaf.parent.iterdir()), [leaf])
        self.assertTrue((self.trash.home / "info/folder.trashinfo").exists())

    def test_kill_inside_tree_and_again_during_recovery(self):
        path = self.trash.add("nested # Ł", drive=True)
        path.unlink()
        (path / "sub").mkdir(parents=True)
        leaf = path / "sub/child"
        leaf.write_text("safe")
        info = self.trash.drive / "info" / (path.name + ".trashinfo")
        metadata = info.read_bytes()
        self.interrupt("child")
        self.assertFalse(path.exists())
        info.unlink()  # Restore from the saved copy even if metadata vanished.
        self.interrupt("child", recovering=True)
        self.recover()
        self.recover()
        self.assertEqual(leaf.read_text(), "safe")
        self.assertEqual(info.read_bytes(), metadata)
        self.assertEqual(list(path.parent.iterdir()), [path])

    def test_kill_with_reused_parent_child_and_metadata_preserves_both(self):
        path = self.trash.add("folder")
        path.unlink()
        path.mkdir()
        (path / "child").write_text("old")
        info = self.trash.home / "info"
        meta = info / "folder.trashinfo"
        original = meta.read_bytes()
        self.interrupt("child")
        reserved, = path.parent.iterdir()
        (reserved / "child").write_text("new child")
        path.write_text("new")
        meta.write_text("[Trash Info]\nPath=/different\n")
        self.recover()
        self.assertEqual(path.read_text(), "new")
        self.assertEqual(meta.read_text(), "[Trash Info]\nPath=/different\n")
        folder, = (p for p in path.parent.iterdir() if p != path)
        self.assertEqual((info / (folder.name + ".trashinfo")).read_bytes(), original)
        self.assertEqual((folder / "child").read_text(), "new child")
        recovered, = folder.glob("child.recovered-*")
        self.assertEqual(recovered.read_text(), "old")

    def test_collision_publishes_metadata_before_new_name_and_recovers_either_side_of_rename(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        original = info.read_bytes()
        self.interrupt("item")
        reserved, = path.parent.iterdir()
        info.unlink()
        path.write_text("new")
        info.write_text("new metadata")
        recovered = reserved.with_name(reserved.name + ".recovered")
        destination = info.with_name(recovered.name + ".trashinfo")
        self.interrupt(recovered.name, before=True, recovering=True)
        self.assertEqual(destination.read_bytes(), original)
        self.assertFalse(recovered.exists())
        self.assertEqual(reserved.read_text(), "original")
        self.interrupt(recovered.name, recovering=True)
        self.recover()
        self.recover()
        self.assertEqual(set(path.parent.iterdir()), {path, recovered})
        self.assertEqual(set(info.parent.iterdir()), {info, destination})
        self.assertEqual(recovered.read_text(), "original")
        self.assertEqual(destination.read_bytes(), original)
        self.assertEqual(path.read_text(), "new")
        self.assertEqual(info.read_text(), "new metadata")

    def test_recovery_refuses_foreign_collision_targets(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        original = info.read_bytes()
        self.interrupt("item")
        reserved, = path.parent.iterdir()
        path.write_text("new")
        recovered = reserved.with_name(reserved.name + ".recovered")
        destination = info.with_name(recovered.name + ".trashinfo")
        for target in (recovered, destination):
            target.write_text("foreign")
            with self.assertRaises(helper.Changed):
                helper.main(["recover"])
            self.assertEqual(target.read_text(), "foreign")
            self.assertEqual(info.read_bytes(), original)
            self.assertEqual(reserved.read_text(), "original")
            self.assertEqual(path.read_text(), "new")
            target.unlink()
        self.interrupt(recovered.name, before=True, recovering=True)
        self.assertEqual(destination.read_bytes(), original)
        self.recover()
        self.assertEqual(recovered.read_text(), "original")
        self.assertEqual(path.read_text(), "new")

    def test_interruption_after_recreating_metadata_keeps_one_pair(self):
        path = self.trash.add("item")
        info = self.trash.home / "info/item.trashinfo"
        original = info.read_bytes()
        self.interrupt("item")
        info.unlink()
        self.interrupt("item", before=True, recovering=True)
        self.recover()
        self.assertEqual(list(path.parent.iterdir()), [path])
        self.assertEqual(list(info.parent.iterdir()), [info])
        self.assertEqual(info.read_bytes(), original)

    def test_busy_or_unwritable_journal_refuses_before_claim(self):
        path = self.trash.add("item")
        confirmed = self.confirm()
        with helper.journal(), self.assertRaises(BlockingIOError):
            helper.empty(self.trash, 1, confirmed)
        with patch.object(helper.os, "fsync", side_effect=OSError), self.assertRaises(OSError):
            helper.empty(self.trash, 1, confirmed)
        self.assertEqual(path.read_text(), "original")
        self.assertEqual(list(path.parent.iterdir()), [path])
        self.assertTrue((self.trash.home / "info/item.trashinfo").exists())

    def test_kill_with_missing_drive_and_wrong_directory_retains_pending_repair(self):
        path = self.trash.add("item", drive=True)
        self.interrupt("item")
        saved = self.trash.drive / "disconnected"
        path.parent.rename(saved)
        with self.assertRaises(FileNotFoundError):
            helper.main(["recover"])
        path.parent.mkdir()
        replacement = path.parent / next(saved.iterdir()).name
        replacement.write_text("different")
        with self.assertRaises(helper.Changed):
            helper.main(["recover"])
        self.assertEqual(replacement.read_text(), "different")
        path.parent.rename(self.trash.drive / "other")
        saved.rename(path.parent)
        self.recover()
        self.assertEqual(path.read_text(), "original")

    def test_disconnected_volume_allows_local_repair_snapshot_and_empty(self):
        remote = self.trash.add("external", drive=True)
        self.interrupt("external")
        parked = self.trash.drive.with_name("parked")
        self.trash.drive.rename(parked)
        self.trash.paths.clear()
        local = self.trash.add("local")
        self.interrupt("local")
        self.assertEqual(len(self.records()), 2)
        with self.assertRaises(FileNotFoundError):
            helper.main(["recover"])
        self.assertEqual(local.read_text(), "original")
        remote_log, = self.records()
        before = remote_log.read_bytes()
        uri = helper.Gio.File.new_for_uri
        out = io.StringIO()
        with (patch.object(helper.Gio.File, "new_for_uri", lambda s: self.trash if s == "trash:///" else uri(s)),
              patch.object(helper.sys, "stdout", out)):
            self.assertEqual(helper.main(["snapshot", "1"]), 0)
        helper.empty(self.trash, 1, out.getvalue().strip())
        self.assertFalse(local.exists())
        self.assertFalse((self.trash.home / "info/local.trashinfo").exists())
        self.assertEqual(remote_log.read_bytes(), before)
        parked.rename(self.trash.drive)
        self.recover()
        self.assertEqual(remote.read_text(), "original")

    def test_changed_device_requires_matching_volume_marker_before_recovery(self):
        remote = self.trash.add("external", drive=True)
        remote.unlink()
        remote.mkdir()
        (remote / "child").write_text("safe")
        self.interrupt("child")
        marker = self.trash.drive / helper.VOLUME_ID
        token = marker.read_bytes()
        version = helper.version

        def remounted(st):
            return (st.st_dev + 16, *version(st)[1:])

        with patch.object(helper, "version", remounted):
            marker.write_bytes(b"0" * 32 if token != b"0" * 32 else b"1" * 32)
            with self.assertRaises(helper.Changed):
                helper.main(["recover"])
            self.assertFalse(remote.exists())
            self.assertEqual(len(self.records()), 1)
            marker.write_bytes(token)
            self.recover()
        self.assertEqual((remote / "child").read_text(), "safe")
        self.assertTrue((self.trash.drive / "info/external.trashinfo").exists())

    def test_unrecovered_listed_volume_blocks_deletion_before_first_item(self):
        remote = self.trash.add("external", drive=True)
        self.interrupt("external")
        reserved, = remote.parent.iterdir()
        reserved.rename(remote)
        local = self.trash.add("local")
        self.trash.paths.reverse()
        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 2, self.confirm())
        self.assertEqual(local.read_text(), "original")
        self.assertEqual(remote.read_text(), "original")
        self.recover()

    def test_legacy_offline_drive_journal_does_not_block_local_trash(self):
        remote = self.trash.add("external", drive=True)
        self.interrupt("external")
        current, = self.records()
        legacy = current.with_name(helper.PENDING)
        legacy.write_text(json.dumps(json.loads(current.read_bytes())[:5]))
        current.unlink()
        parked = self.trash.drive.with_name("parked")
        self.trash.drive.rename(parked)
        self.trash.paths.clear()
        local = self.trash.add("local")
        helper.empty(self.trash, 1, self.confirm())
        self.assertFalse(local.exists())
        self.assertEqual(len(self.records()), 1)
        parked.rename(self.trash.drive)
        self.recover()
        self.assertEqual(remote.read_text(), "original")

    def test_kill_before_or_after_claiming_metadata_never_leaves_an_orphan(self):
        for before in (True, False):
            path = self.trash.add("item")
            self.interrupt("item.trashinfo", before=before)
            self.assertFalse(path.exists())
            self.recover()
            self.assertEqual(list((self.trash.home / "info").iterdir()), [])
            self.trash.paths.clear()

    def test_kill_after_claiming_metadata_then_name_reused(self):
        path = self.trash.add("item")
        self.interrupt("item.trashinfo")
        path.write_text("new")
        info = self.trash.home / "info/item.trashinfo"
        info.write_text("new metadata")
        self.recover()
        self.assertEqual(path.read_text(), "new")
        self.assertEqual(info.read_text(), "new metadata")
        self.assertEqual(list(info.parent.iterdir()), [info])

    def test_changed_second_item_reports_only_completed_deletions(self):
        first = self.trash.add("first")
        second = self.trash.add("second")
        digest, items = helper.snapshot(self.trash, 2)
        output = io.StringIO()
        with (patch.object(helper.Gio, "File"),
              patch.object(helper, "snapshot", return_value=(digest, items)),
              patch.object(helper.sys, "stdin") as stream,
              patch.object(helper.sys, "stdout", output),
              patch.object(helper.signal, "signal")):
            stream.buffer = io.BytesIO(b"wrong\n")
            with self.assertRaises(helper.Changed):
                helper.main(["empty", "2"])
            self.assertEqual(output.getvalue(), "")
            self.assertTrue(first.exists())
            stream.buffer = io.BytesIO((digest + "\n").encode())
            second.write_text("edited after verification")
            self.assertEqual(helper.main(["empty", "2"]), 3)
        self.assertEqual(output.getvalue(), "1 2\n")
        self.assertFalse(first.exists())
        self.assertFalse((self.trash.home / "info/first.trashinfo").exists())
        self.assertEqual(second.read_text(), "edited after verification")
        self.assertTrue((self.trash.home / "info/second.trashinfo").exists())

    def test_partial_folder_reports_deleted_children(self):
        path = self.trash.add("folder")
        path.unlink()
        path.mkdir()
        for name in ("a", "b"):
            (path / name).write_text(name)
        confirmed = self.confirm()
        progress = []

        def edit_next(done, total):
            progress.append((done, total))
            reserved, = path.parent.iterdir()
            (reserved / "b").write_text("changed")

        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed, edit_next)
        self.assertEqual(progress, [(1, 3)])
        self.assertFalse((path / "a").exists())
        self.assertEqual((path / "b").read_text(), "changed")
        self.assertTrue((self.trash.home / "info/folder.trashinfo").exists())

    def test_exact_set_including_drive_folder_and_symlink(self):
        folder = self.trash.add("folder")
        folder.unlink()
        folder.mkdir()
        (folder / "child").write_text("child")
        outside = self.trash.home / "outside"
        outside.write_text("keep")
        (folder / "link").symlink_to(outside)
        link = self.trash.add("test \n # Ł", drive=True)
        link.unlink()
        link.symlink_to(outside)
        confirmed = self.confirm()
        self.trash.paths.reverse()
        helper.empty(self.trash, 2, confirmed)
        for root in (self.trash.home, self.trash.drive):
            for directory in ("files", "info"):
                self.assertEqual(list((root / directory).iterdir()), [])
        self.assertEqual(outside.read_text(), "keep")

    def test_added_before_confirmation_or_replaced_at_same_count(self):
        first = self.trash.add("one")
        confirmed = self.confirm()
        other = self.trash.add("two")
        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed)
        self.assertTrue(first.exists())
        self.trash.paths.remove(first)
        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed)
        self.assertTrue(other.exists())

    def test_ambiguous_hard_links_and_writable_trash_are_rejected_before_removal(self):
        first = self.trash.add("one")
        second = self.trash.add("two")
        second.unlink()
        second.hardlink_to(first)
        with self.assertRaises(ValueError):
            self.confirm()
        self.assertTrue(first.exists() and second.exists())
        second.unlink()
        second.touch()
        first.parent.chmod(0o770)
        with self.assertRaises(ValueError):
            self.confirm()

    def test_reuse_identical_uri(self):
        path = self.trash.add("same")
        confirmed = self.confirm()
        replacement = self.trash.home / "replacement"
        replacement.write_text("different")
        replacement.replace(path)
        with self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed)
        self.assertEqual(path.read_text(), "different")

    def test_late_arrival_after_verification(self):
        item = self.trash.add("one")
        confirmed = self.confirm()
        rename = helper.rename

        def add_during_claim(parent, name, reserved):
            if name == "one":
                self.trash.add("new")
            rename(parent, name, reserved)

        with patch.object(helper, "rename", add_during_claim):
            helper.empty(self.trash, 1, confirmed)
        self.assertFalse(item.exists())
        self.assertTrue((item.parent / "new").exists())
        self.assertTrue((self.trash.home / "info/new.trashinfo").exists())

    def test_swap_between_last_stat_and_rename(self):
        path = self.trash.add("swap")
        confirmed = self.confirm()
        replacement = self.trash.home / "replacement"
        replacement.write_text("new")
        rename = helper.rename

        def swap(parent, name, reserved):
            if name == "swap":
                replacement.replace(path)
            rename(parent, name, reserved)

        with patch.object(helper, "rename", swap), self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed)
        self.assertEqual(path.read_text(), "new")
        self.assertTrue((self.trash.home / "info/swap.trashinfo").exists())

    def test_write_to_same_inode_during_claim(self):
        path = self.trash.add("one")
        confirmed = self.confirm()
        rename = helper.rename

        def append(parent, name, reserved):
            if name == "one":
                with path.open("a") as out:
                    out.write(" edit")
            rename(parent, name, reserved)

        with patch.object(helper, "rename", append), self.assertRaises(helper.Changed):
            helper.empty(self.trash, 1, confirmed)
        self.assertEqual(path.read_text(), "original edit")

    def test_trash_paths_reject_the_whole_selection(self):
        path = self.trash.add("one")
        other = self.trash.add("two", drive=True)
        link = self.trash.home.parent / "alias"
        link.symlink_to(path.parent)
        with patch.object(helper.Gio, "File") as file:
            for entry in (path, other, link / "one", self.trash.home / "info",
                          self.trash.home.parent / "spacedock" / helper.PENDING,
                          self.trash.home.parent, self.trash.drive.parent / ".Trash/123/files/doc"):
                with self.assertRaises(ValueError):
                    helper.move(["/ordinary", str(entry)])
            file.new_for_path.assert_not_called()

    def test_late_directory_child_is_never_removed(self):
        path = self.trash.add("dir")
        path.unlink()
        path.mkdir()
        confirmed = self.confirm()
        rename = helper.rename

        def add_child(parent, name, reserved):
            if name == "dir":
                (path / "late").write_text("new")
            rename(parent, name, reserved)

        with patch.object(helper, "rename", add_child), self.assertRaises((helper.Changed, OSError)):
            helper.empty(self.trash, 1, confirmed)
        self.assertEqual((path / "late").read_text(), "new")

    def test_cancellation_restores_a_claimed_folder(self):
        path = self.trash.add("dir")
        path.unlink()
        path.mkdir()
        (path / "child").write_text("keep")
        confirmed = self.confirm()
        rename = helper.rename

        def cancel_on_rename(parent, name, reserved):
            rename(parent, name, reserved)
            if name == "dir":
                helper.cancel()

        with patch.object(helper, "cancelled", False), patch.object(helper, "rename", cancel_on_rename):
            with self.assertRaises(InterruptedError):
                helper.empty(self.trash, 1, confirmed)
        self.assertEqual((path / "child").read_text(), "keep")
        self.assertTrue((self.trash.home / "info/dir.trashinfo").exists())

    def test_missing_metadata_and_limits_fail_closed(self):
        item = self.trash.add("one")
        with self.assertRaises(ValueError):
            helper.snapshot(self.trash, helper.MAX_ITEMS + 1)
        item.unlink()
        item.mkdir()
        (item / "child").touch()
        with patch.object(helper, "MAX_ITEMS", 1), self.assertRaises(ValueError):
            self.confirm()
        (self.trash.home / "info/one.trashinfo").unlink()
        with self.assertRaises(OSError):
            self.confirm()
        self.assertTrue((item / "child").exists())

    def test_move_rejects_bad_selections_before_any_call(self):
        with patch.object(helper.Gio, "File") as file:
            for bad in ["/", "/a/..", "relative", "/bad\0path"]:
                with self.assertRaises(ValueError):
                    helper.move(["/a", bad])
            with self.assertRaises(ValueError):
                helper.move(["/fake"] * (helper.MAX_ITEMS + 1))
            stdin = io.BytesIO(b"[" * (helper.MAX_INPUT + 1) + b"\n")
            with patch.object(helper.sys, "stdin") as stream, self.assertRaises(ValueError):
                stream.buffer = stdin
                helper.main(["move"])
            file.new_for_path.assert_not_called()
            file.new_for_path.return_value.trash.return_value = False
            self.assertEqual(helper.move(["/fake"]), 1)
            file.new_for_path.return_value.trash.return_value = True
            self.assertEqual(helper.move(["/next"]), 0)


if __name__ == "__main__":
    unittest.main()
