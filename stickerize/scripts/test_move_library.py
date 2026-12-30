"""Run with python3 -B scripts/test_move_library.py. No Xcode or connected phone needed."""

import base64
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile


spec = importlib.util.spec_from_file_location("move_library", Path(__file__).with_name("move-library.py"))
move = importlib.util.module_from_spec(spec)
spec.loader.exec_module(move)

# Plain 300 x 300 canvases at the minimum valid sticker size. No image library needed.
PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAASwAAAEsAQAAAABRBrPYAAAAIklEQVR42u3BMQEAAADCoPVPbQo/oAAAAAAAAAAAAAAAeBkt"
    "tAABAZVTBAAAAABJRU5ErkJggg==")
GIF = base64.b64decode(
    "R0lGODdhLAEsAYAAAAAAAAAAACH5BAQAAAAALAAAAAAsASwBAAL/hI+py+0Po5y02ouz3rz7D4biSJbmiabqyrbuC8fyTNf2"
    "jef6zvf+DwwKh8Si8YhMKpfMpvMJjUqn1Kr1is1qt9yu9wsOi8fksvmMTqvX7Lb7DY/L5/S6/Y7P6/f8vv8PGCg4SFhoeIiY"
    "qLjI2Oj4CBkpOUlZaXmJmam5ydnp+QkaKjpKWmp6ipqqusra6voKGys7S1tre4ubq7vL2+v7CxwsPExcbHyMnKy8zNzs/Awd"
    "LT1NXW19jZ2tvc3d7f0NHi4+Tl5ufo6err7O3u7+Dh8vP09fb3+Pn6+/z9/v/w8woMCBBAsaPIgwocKFDBs6fAgxosSJFCta"
    "vIgxo8aNpRw7evwIMqTIkSRLmjyJMqXKlSxbunwJM6bMmTRr2ryJM6fOnTx7+vwJNKjQoUSLGj2KNKnSpUybOn0KNarUqVSr"
    "Wr2KNavWrVy7ev0KNqzYsWTLmj2LNq3atWzbun0LN67cuXTr2r2LN6/evXz7+v0LOLDgwYQLGz6MOLHixYwbO34MObLkyZQr"
    "W76MObPmzZw7e/4MOrTo0aRLmz6NOrXq1UgLAAA7")
STILL = "00000000-0000-4000-8000-00000000000A"
ANIMATED = "00000000-0000-4000-8000-00000000000B"
FOLDER = "00000000-0000-4000-8000-00000000000C"


class ExportTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.backup = self.root / "Backup with spaces" / "Stickers"
        self.backup.mkdir(parents=True)
        self.output = self.root / "exports"
        self.still = dict(id=STILL, name="Cat", byteCount=len(PNG), createdAt="2026-11-02T12:00:00Z",
                          pixelWidth=300, pixelHeight=300)
        animated = dict(self.still, id=ANIMATED, name="海", emoji="🌊", folderID=FOLDER, format="gif", byteCount=len(GIF))
        self.manifest = dict(version=2, stickers=[self.still, animated], folders=[dict(id=FOLDER, name="Travel / Sea")])
        self.files = {"manifest.json": json.dumps(self.manifest, ensure_ascii=False).encode(),
                      STILL + ".png": PNG, ANIMATED + ".gif": GIF}
        for name, data in self.files.items():
            (self.backup / name).write_bytes(data)
        reject_process = patch.object(move, "run", side_effect=AssertionError("unexpected external command"))
        reject_process.start()
        self.addCleanup(reject_process.stop)

    def export(self, *options):
        argv = ["move-library.py", "--export-zip", "--backup-dir", str(self.output), *options]
        with patch.object(sys, "argv", argv), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            move.main()

    def assert_zip(self, index, expected):
        with zipfile.ZipFile(self.output / f"Stickerize-{index}.zip") as archive:
            self.assertEqual(archive.namelist(), list(expected))
            self.assertEqual({name: archive.read(name) for name in archive.namelist()}, expected)

    def test_offline_current_and_legacy(self):
        for name in ("cache.jpg", FOLDER + ".png", "manifest-broken.json", "personal.txt"):
            (self.backup / name).write_bytes(b"private")
        (self.backup / "Cache").mkdir()
        old = self.root / "older"
        old.mkdir()
        legacy = {"manifest.json": json.dumps(dict(stickers=[self.still])).encode(), STILL + ".png": PNG}
        for name, data in legacy.items():
            (old / name).write_bytes(data)
        before = {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        self.export("--add-library", str(self.backup), "--add-library", str(old))
        self.assert_zip(1, self.files)
        self.assert_zip(2, legacy)
        self.assertEqual(before, {p: p.read_bytes() for p in before})
        with self.assertRaises(move.Failure):
            self.export("--add-library", str(old))  # cannot overwrite an existing output
        self.assert_zip(1, self.files)

    def test_phone_reads_only_expected_files(self):
        old_group = "group.org.example.stickerize"
        new_group = "group.com.example.stickerize"
        apps = [
            dict(bundleIdentifier="org.example.stickerize", appGroupIdentifiers=[old_group]),
            dict(bundleIdentifier="net.example.stickerize", appGroupIdentifiers=[old_group]),
            dict(bundleIdentifier="com.example.stickerize", appGroupIdentifiers=[new_group]),
            dict(bundleIdentifier="private.stickerize", appGroupIdentifiers=[]),
            dict(bundleIdentifier=move.BETA_ID, appGroupIdentifiers=["group." + move.BETA_ID]),
            dict(bundleIdentifier="other.app", appGroupIdentifiers=["group.other.app"]),
        ]
        reads = []

        def fake_ctl(*args):
            if args == ("list", "devices"):
                return {"devices": [dict(identifier="phone", hardwareProperties=dict(reality="physical"))]}
            if args == ("device", "info", "apps", "--device", "phone", "--include-app-group-identifiers"):
                return {"apps": apps}
            self.assertEqual(args[:3], ("device", "copy", "from"))
            options = dict(zip(args[3::2], args[4::2]))
            source = Path(options["--source"])
            self.assertEqual(str(source.parent), move.LIBRARY_PATH)
            reads.append((options["--domain-type"], options["--domain-identifier"], source.name))
            path = Path(options["--destination"])
            if options["--domain-identifier"] == old_group:
                path.mkdir()  # devicectl may copy into a directory of that name
                path = path / source.name
            path.write_bytes(self.files[source.name])

        with patch.object(move, "devicectl", side_effect=fake_ctl):
            self.export()
        domains = [("appGroupDataContainer", old_group), ("appGroupDataContainer", new_group),
                   ("appDataContainer", "private.stickerize")]
        self.assertEqual(reads, [(domain, key, name) for domain, key in domains for name in [*self.files, "manifest.json"]])
        for index in (1, 2, 3):
            self.assert_zip(index, self.files)

    def test_unavailable_explicit_source_never_falls_back_to_another_app(self):
        apps = [dict(bundleIdentifier=move.BETA_ID), dict(bundleIdentifier="old.stickerize", containerAccessible=False),
                dict(bundleIdentifier="other.stickerize")]
        for bundle in ("missing.stickerize", "old.stickerize", move.BETA_ID):
            with self.subTest(bundle=bundle), patch.object(move, "pick_device", return_value=move.Device("phone", "Test")):
                with patch.object(move, "devicectl", return_value={"apps": apps}) as ctl:
                    with self.assertRaises(move.Failure):
                        self.export("--from", bundle)
                    ctl.assert_called_once_with("device", "info", "apps", "--device", "phone", "--include-app-group-identifiers")
                    self.assertFalse(self.output.exists())

    def test_manifest_errors_or_missing_data_leave_no_zip(self):
        for change in ("traversal", "duplicate", "unsupported", "wrong size", "wrong format", "missing", "symlink"):
            with self.subTest(change=change):
                data = json.loads(self.files["manifest.json"])
                sticker = data["stickers"][0]
                image = self.backup / (STILL + ".png")
                if change == "traversal":
                    sticker["id"] = "../" + STILL
                elif change == "duplicate":
                    data["stickers"].append(sticker)
                elif change == "unsupported":
                    data["version"] = 99
                elif change == "wrong size":
                    sticker["byteCount"] += 1
                elif change == "wrong format":
                    image.write_bytes(b"x" * len(PNG))
                elif change == "missing":
                    image.unlink()
                elif change == "symlink":
                    image.unlink(missing_ok=True)
                    image.symlink_to(self.backup / (ANIMATED + ".gif"))
                    sticker["byteCount"] = len(GIF)
                (self.backup / "manifest.json").write_text(json.dumps(data))
                with self.assertRaises(move.Failure):
                    self.export("--add-library", str(self.backup))
                self.assertEqual(list(self.output.iterdir()), [])
                image.unlink(missing_ok=True)
                image.write_bytes(PNG)

    def test_concurrent_change_discards_output(self):
        def changing(name):
            data = self.files[name]
            if name == "manifest.json":
                self.files[name] += b" "
            return data

        with self.assertRaisesRegex(move.Failure, "changed"):
            move.export_collection(changing, self.root / "collection.zip")
        self.assertFalse((self.root / "collection.zip").exists())

    def test_rejects_mixed_modes_without_invoking_xcode(self):
        for option in (["--backup-only"], ["--to", "target"], ["--add-library", str(self.backup), "--device", "phone"]):
            with self.assertRaises(SystemExit):
                self.export(*option)


if __name__ == "__main__":
    unittest.main()
