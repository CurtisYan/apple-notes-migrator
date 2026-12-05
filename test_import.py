import tempfile
import unittest
import zipfile
from pathlib import Path
from flomo_import import load, open_export, plan_import

class ImportTests(unittest.TestCase):
    def test_real_export(self):
        sample = next(Path('.').glob('flomo*/*.html'), None)
        if sample is None:
            self.skipTest('The local flomo sample export is optional')
        notes = load(sample.resolve())
        self.assertEqual(len(notes), 2)
        self.assertEqual([len(n['files']) for n in notes], [2,0])
        self.assertEqual(notes[1]['tags'], ['新人指南','新人指南/更多资料'])
        self.assertIn('<strong>', notes[1]['body'])
        self.assertEqual(notes[0]['key'], load(sample.resolve())[0]['key'])
    def test_missing_attachment_stops(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'test.html'
            p.write_text('<div class="memo"><div class="time">2026-01-01</div><div class="content"><p>Hello</p></div><div class="files"><img src="missing.png"></div></div>')
            with self.assertRaisesRegex(ValueError,'附件缺失'): load(p)
    def test_escaped_tag_and_image_path(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'test.html'; (Path(d)/'a b.png').write_bytes(b'fake fixture')
            p.write_text('<div class="memo" data-tags="[&quot;a/b&quot;]"><div class="time">2026-01-01</div><div class="content"><p>A &amp; B</p></div><div class="files"><img src="a%20b.png"></div></div>')
            n=load(p)[0]
            self.assertEqual(n['tags'],['a/b'])
            self.assertIn('A &amp; B',n['body'])
            self.assertEqual(n['files'][0].name,'a b.png')

    def test_standalone_zip_and_folder_plan(self):
        with tempfile.TemporaryDirectory() as temporary:
            zip_path = Path(temporary) / "export.zip"
            memo = '<div class="memo" data-tags="[&quot;旅行&quot;,&quot;旅行/京都&quot;]"><div class="time">2026-01-01</div><div class="content"><p>看红叶</p></div><div class="files"><img src="file/leaf.png"></div></div>'
            untagged = '<div class="memo"><div class="time">2026-01-02</div><div class="content"><p>今天散步</p></div></div>'
            with zipfile.ZipFile(zip_path, "w") as bundle:
                bundle.writestr("导出/笔记.html", memo + untagged)
                bundle.writestr("导出/file/leaf.png", b"synthetic")
            with open_export(zip_path) as notes:
                attachment = notes[0]["files"][0]
                self.assertEqual(attachment.read_bytes(), b"synthetic")
                grouped = plan_import(notes, layout="grouped", folder="根目录", untagged="direct")
                self.assertEqual([path for _, path in grouped], [("根目录", "旅行", "京都"), ("根目录",)])
                filtered = plan_import(notes, layout="top-level", tags=("旅行",))
                self.assertEqual([path for _, path in filtered], [("旅行", "京都")])
                top = plan_import(notes, layout="top-level", untagged="direct")
                self.assertEqual(top[1][1], ())
            self.assertFalse(attachment.exists())

    def test_every_known_classification_tag_is_excluded_from_title(self):
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "notes.html"
            tags = '[&quot;面经&quot;,&quot;求职/复盘&quot;]'
            contents = [
                "<p>#面经 #求职/复盘 面试 面试雷点</p><p>正文</p>",
                "<p>#面经 #求职/复盘</p><p>说明 #include 语法</p><p>#面经</p><p>正文</p>",
                "<p>#面经 #求职/复盘</p>",
            ]
            source.write_text("".join(
                f'<div class="memo" data-tags="{tags}"><div class="time">2026-04-10</div>'
                f'<div class="content">{content}</div></div>' for content in contents
            ), encoding="utf-8")
            first, second, third = load(source)
            self.assertEqual([n["title"] for n in (first, second, third)],
                             ["面试 面试雷点", "说明 #include 语法", "未命名笔记"])
            self.assertTrue(first["body"].startswith("<h1>面试 面试雷点</h1>"))
            self.assertIn("<p>#面经 #求职/复盘 面试 面试雷点</p>", first["body"])
            self.assertNotIn("<h2>", second["body"])
            self.assertEqual(first["tags"], ["面经", "求职/复盘"])
            self.assertEqual(len(plan_import([first], tags=("面经", "求职"))), 1)

    def test_zip_outside_path_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            zip_path = Path(temporary) / "export.zip"
            with zipfile.ZipFile(zip_path, "w") as bundle:
                bundle.writestr("../outside.html", "test fixture")
            with self.assertRaisesRegex(ValueError, "不安全"):
                with open_export(zip_path):
                    self.fail("unsafe ZIP should not be parsed")

if __name__ == '__main__': unittest.main()
