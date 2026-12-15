"""Fake GVfs listings over a temporary directory. Never connect to a Trash service."""

import importlib.util
import io
import os
from pathlib import Path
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
                          self.trash.home.parent, Path("/mnt/.Trash/123/files/doc")):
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
