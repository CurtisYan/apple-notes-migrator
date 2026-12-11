import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import markdown_import as importer


class MarkdownImportTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        self.root = self.work / "export"
        project = self.root / "项目" / "周报"
        project.mkdir(parents=True)
        assets = self.root / "files"
        assets.mkdir()
        (assets / "截图 1.png").write_bytes(b"synthetic image")
        (assets / "附录.pdf").write_bytes(b"synthetic document")
        (self.root / "首页.md").write_text("根笔记", encoding="utf-8")
        (project / "示例.md").write_text(
            "# 标题\n\n**粗体** *斜体* \n\n- [x] 项目\n\n"
            "![截图][ref] [附录](../../files/附录.pdf) [首页](../../首页.md)\n\n"
            "![远程](https://example.com/remote.png)\n\n"
            "<script>alert(1)</script>\n\n[ref]: ../../files/截图%201.png\n",
            encoding="utf-8",
        )

    def test_standalone_zip_preview_and_directory_identity(self):
        script = self.work / "markdown_import.py"
        shutil.copyfile(importer.__file__, script)
        archive = self.work / "export.zip"
        with zipfile.ZipFile(archive, "w") as result:
            for file in self.root.rglob("*"):
                if file.is_file():
                    result.write(file, file.relative_to(self.root))
        with importer.open_export(self.root) as folder, importer.open_export(archive) as zipped:
            self.assertEqual([note.key for note in zipped], [note.key for note in folder])
            planned = dict((note.title, (note, path)) for note, path in importer.plan_import(zipped))
            note, path = planned["示例"]
            self.assertEqual(path, (importer.DEFAULT_FOLDER, "项目", "周报"))
            self.assertEqual([file.name for file in note.files], ["截图 1.png", "附录.pdf"])
            self.assertFalse(note.missing)
            self.assertIn("<strong>粗体</strong>", note.body)
            self.assertIn("<em>斜体</em>", note.body)
            self.assertNotIn("<script>", note.body)
            self.assertNotIn("remote.png", note.body)
            self.assertTrue(all(file.is_file() for file in note.files))
        self.assertTrue(all(not file.exists() for file in note.files))
        run = subprocess.run([sys.executable, str(script), str(archive)], cwd=self.work,
                             check=True, text=True, capture_output=True)
        self.assertIn("找到 2 条", run.stdout)
        self.assertIn("项目 / 周报 ← 示例 · 2 个本地附件", run.stdout)

    def test_missing_and_outside_are_per_note(self):
        (self.work / "outside.pdf").write_bytes(b"outside source")
        (self.root / "link.pdf").symlink_to(self.work / "outside.pdf")
        (self.root / "检查.markdown").write_text(
            "[Missing](missing.pdf) ![Outside](../outside.pdf) [Symlink](link.pdf)", encoding="utf-8"
        )
        with importer.open_export(self.root) as notes:
            missing = next(note for note in notes if note.title == "检查")
            self.assertEqual(missing.missing, ("missing.pdf", "../outside.pdf", "link.pdf"))
            self.assertFalse(missing.files)
            with self.assertRaisesRegex(ValueError, "缺少附件"):
                importer.validate_note(missing, ("导入",))
        archive = self.work / "unsafe.zip"
        with zipfile.ZipFile(archive, "w") as result:
            result.writestr("../escape.md", "outside source")
        with self.assertRaisesRegex(ValueError, "不安全"):
            with importer.open_export(archive):
                pass

    def test_simulated_write_verifies_attachments_and_skips_repeat(self):
        with importer.open_export(self.root) as notes:
            batch = importer.plan_import([note for note in notes if note.title == "示例"])
            document = batch[0][0]
            attachments = {}
            current = ""
            commits = 0

            def execute(code, *args):
                nonlocal current, commits
                if code == importer.FOLDER:
                    self.assertEqual(args[1:], (importer.DEFAULT_FOLDER, "项目", "周报"))
                    return "fixture-folder"
                if code == importer.FIND_OR_STAGE:
                    _, saved, pending = args
                    if not saved:
                        current = f"<p>{pending}</p>"
                    return "fixture-note"
                if code == importer.READ_BODY:
                    return current
                if code == importer.REPLACE_BODY:
                    _, before, after = args
                    self.assertEqual(before.read_text(encoding="utf-8"), current)
                    current = after.read_text(encoding="utf-8").replace("<strong>", "<b>").replace("</strong>", "</b>")
                    commits += 1
                    return ""
                if code == importer.ATTACH:
                    _, file, name = args
                    attachments[name] = file.read_bytes()
                    return name
                if code == importer.COUNT:
                    return str(len(attachments))
                if code == importer.SAVE:
                    _, name, target = args
                    target.write_bytes(attachments[name])
                    return ""
                self.fail("Unexpected AppleScript request")

            with patch.object(importer, "osa", side_effect=execute):
                state = self.work / "receipts"
                first = importer.import_plan(batch, state_dir=state, progress=None)
                second = importer.import_plan(batch, state_dir=state, progress=None)
            self.assertEqual(first, {"saved": 1, "skipped": 0, "failed": 0})
            self.assertEqual(second, {"saved": 0, "skipped": 1, "failed": 0})
            self.assertEqual(set(attachments), {file.name for file in document.files})
            self.assertEqual(commits, 1)


if __name__ == "__main__":
    unittest.main()
