#!/usr/bin/env python3
"""Standalone flomo importer. Python 3.9+ and macOS Notes; no third-party packages.

Preview: python3 flomo_import.py export.zip --layout grouped
Write:   python3 flomo_import.py export.zip --layout grouped --import
Embed:   with open_export(path) as memos: import_plan(plan_import(memos))
"""

# Attribution for reuse: Apple Notes Migrator (CurtisYan)
# https://github.com/CurtisYan/apple-notes-migrator
# Credit this project and retain existing license notices if you copy, adapt,
# or redistribute this file.

# The Notes attachment insertion and duplicate-reference cleanup were adapted
# from https://github.com/sweetrb/apple-notes-mcp (addAttachmentById).
# MIT License
#
# Copyright (c) 2025 Rob Sweet
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

import argparse
import fcntl
import hashlib
import html
import json
import re
import stat
import subprocess
import sys
import tempfile
import unicodedata
import zipfile
from contextlib import contextmanager
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath
from urllib.parse import unquote, urlsplit

MAX_ATTACHMENT = 64 * 1024 * 1024
MAX_ARCHIVE_ENTRY = 512 * 1024 * 1024
MAX_ARCHIVE_TOTAL = 8 * 1024 * 1024 * 1024
MAX_ARCHIVE_FILES = 60_000
DEFAULT_FOLDER = "flomo 导入"

class Element:
    def __init__(self, tag='', attrs=(), parent=None):
        self.tag, self.attrs, self.parent, self.children = tag, dict(attrs), parent, []
    def find(self, cls):
        return next((n for n in self.walk() if cls in n.attrs.get('class', '').split()), None)
    def walk(self):
        yield self
        for c in self.children:
            if isinstance(c, Element): yield from c.walk()
    def text(self):
        return ''.join(c.text() if isinstance(c, Element) else c for c in self.children)
    def markup(self, compact=False, *, block_tag=None):
        if self.tag in ('script', 'style', 'img', 'audio', 'source', 'iframe', 'object', 'svg'): return ''
        body = ''.join(c.markup(compact) if isinstance(c, Element) else html.escape(c) for c in self.children)
        if self.tag not in ('p','div','br','strong','b','em','i','u','s','ul','ol','li','blockquote','pre','code','a','mark'): return body
        if self.tag == 'mark' and not compact: return body
        if compact and self.tag == 'li':
            elements = [c for c in self.children if isinstance(c, Element) or c.strip()]
            if len(elements) == 1 and isinstance(elements[0], Element) and elements[0].tag == 'p':
                body = body.strip()[3:-4]
        if compact and self.tag == 'p' and not body.strip():
            body = '<br>'
        if compact and self.tag == 'mark':
            return '<span style="background-color: #ffff00">' + body + '</span>'
        attrs = ''
        if self.tag == 'a' and urlsplit(self.attrs.get('href','')).scheme in ('http','https','mailto'):
            attrs = ' href="' + html.escape(self.attrs['href'], quote=True) + '"'
        tag = block_tag or self.tag
        return '<'+tag+attrs+'>'+body+('' if tag == 'br' else '</'+tag+'>')


def title_text(node):
    if isinstance(node, str):
        return node
    if node.tag in ("script", "style", "img", "audio", "source", "iframe", "object", "svg"):
        return ""
    if node.tag == "br":
        return "\n"
    text = "".join(title_text(child) for child in node.children)
    return text + ("\n" if node.tag in ("p", "div", "li") else "")


def without_classification_tags(text, tags):
    tokens = {"#" + tag for tag in tags}
    words = text.split()
    clean = [word for word in words if word not in tokens]
    return " ".join(clean) if len(clean) != len(words) else text.strip()


def notes_markup(content, tags, *, has_attachments):
    blocks = [child for child in content.children if isinstance(child, Element) or child.strip()]
    lines = [line.strip() for line in title_text(content).splitlines() if line.strip()]
    clean = (without_classification_tags(line, tags) for line in lines)
    fallback = "图片笔记" if has_attachments else "未命名笔记"
    title = next((line[:64] for line in clean if line), fallback)
    first = blocks[0] if blocks else None
    short_paragraph = isinstance(first, Element) and first.tag in ("p", "div") and not any(
        node.tag in ("br", "p", "div", "ul", "ol") for node in list(first.walk())[1:]
    )
    original = title_text(first).strip() if short_paragraph else ""
    style_original = bool(original and len(original) <= 70 and original == lines[0]
                          and without_classification_tags(original, tags) == original)
    if style_original:
        title = original
    prepend = not lines or without_classification_tags(lines[0], tags) != lines[0]
    result = ["<h1>" + html.escape(title) + "</h1>"] if prepend else []
    for index, block in enumerate(blocks):
        if isinstance(block, Element):
            tag = "h1" if index == 0 and style_original else None
            result.append(block.markup(compact=True, block_tag=tag))
        else:
            result.append(html.escape(block))
    return title, "".join(result)


class Parser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = self.current = Element()
    def handle_starttag(self, tag, attrs):
        node = Element(tag, attrs, self.current)
        self.current.children.append(node)
        if tag not in ('img','br','meta','link','input','hr','source','wbr'): self.current = node
    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if self.current.tag == tag: self.current = self.current.parent
    def handle_endtag(self, tag):
        node = self.current
        while node.parent:
            if node.tag == tag:
                self.current = node.parent
                return
            node = node.parent
    def handle_data(self, data): self.current.children.append(data)

def digest(path):
    """Hash an attachment without loading the entire file into memory."""
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(256 * 1024), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def find_export_html(directory):
    """Find the one flomo memo export while ignoring the attachment subtree."""
    matches = []
    for path in directory.rglob("*"):
        parts = path.relative_to(directory).parts
        if "__MACOSX" in parts or "file" in parts[:-1]:
            continue
        if path.suffix.lower() not in (".html", ".htm") or not path.is_file() or path.is_symlink():
            continue
        markup = path.read_text(encoding="utf-8-sig", errors="replace")
        if re.search(r"""class\s*=\s*['"][^'"]*\bmemo\b""", markup):
            matches.append(path)
    if len(matches) != 1:
        raise ValueError("没有找到 flomo 导出 HTML。" if not matches else "找到多份 flomo HTML，请选择其中一份。")
    return matches[0]


def unpack_export(source, root):
    """Unpack regular files only, into an empty private directory."""
    with zipfile.ZipFile(source) as archive:
        entries = archive.infolist()
        if len(entries) > MAX_ARCHIVE_FILES:
            raise ValueError("ZIP 包含太多文件，请分批导出。")
        seen = set()
        total = 0
        for entry in entries:
            path = PurePosixPath(entry.filename)
            if path.is_absolute() or "\\" in entry.filename or not path.parts or ".." in path.parts:
                raise ValueError("ZIP 里有不安全的路径。")
            if path.parts[0] == "__MACOSX" or path.name == ".DS_Store":
                continue
            file_type = stat.S_IFMT(entry.external_attr >> 16)
            if file_type not in (0, stat.S_IFREG, stat.S_IFDIR):
                raise ValueError("ZIP 里有符号链接或特殊文件。")
            if entry.flag_bits & 1:
                raise ValueError("不支持加密 ZIP，请重新导出。")
            target = root.joinpath(*path.parts)
            if entry.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            key = unicodedata.normalize("NFC", target.as_posix()).casefold()
            if key in seen:
                raise ValueError("ZIP 里有重复的文件路径。")
            seen.add(key)
            if entry.file_size > MAX_ARCHIVE_ENTRY or total + entry.file_size > MAX_ARCHIVE_TOTAL:
                raise ValueError("ZIP 解压后体积过大，请分批导出。")
            target.parent.mkdir(parents=True, exist_ok=True)
            entry_total = 0
            with archive.open(entry) as original, target.open("xb") as output:
                for chunk in iter(lambda: original.read(256 * 1024), b""):
                    entry_total += len(chunk)
                    total += len(chunk)
                    if entry_total > MAX_ARCHIVE_ENTRY or total > MAX_ARCHIVE_TOTAL:
                        raise ValueError("ZIP 解压后体积过大，请分批导出。")
                    output.write(chunk)


@contextmanager
def open_export(source):
    """Yield parsed memo dictionaries for a ZIP, directory, or HTML.

    Keep this context open while reading or importing the attachments; any
    temporary files extracted from a ZIP are deleted on exit.
    """
    source = Path(source).resolve(strict=True)
    if source.is_dir():
        yield load(find_export_html(source))
    elif source.suffix.lower() == ".zip":
        with tempfile.TemporaryDirectory(prefix="flomo-export-") as temporary:
            root = Path(temporary)
            unpack_export(source, root)
            yield load(find_export_html(root))
    elif source.suffix.lower() in (".html", ".htm"):
        yield load(source)
    else:
        raise ValueError("请选择 flomo ZIP、导出文件夹或 HTML。")


def load(source):
    """Read one HTML export. Return one record per .memo, in document order."""
    source = Path(source).resolve()
    parser = Parser()
    parser.feed(source.read_text(encoding="utf-8-sig"))
    parser.close()
    notes, missing, occurrences = [], [], {}
    root = source.parent
    for memo in parser.root.walk():
        if "memo" not in memo.attrs.get("class", "").split():
            continue
        content, time = memo.find("content"), memo.find("time")
        if content is None or time is None:
            raise ValueError("MEMO 缺少正文或时间")
        stamp, text = time.text().strip(), content.text().strip()
        tags = json.loads(memo.attrs.get("data-tags", "[]"))
        if not isinstance(tags, list) or not all(isinstance(tag, str) for tag in tags):
            raise ValueError("MEMO 的 data-tags 不是字符串数组。")
        files = []
        for node in memo.walk():
            if node.tag not in ("img", "source", "audio") or not node.attrs.get("src"):
                continue
            src = node.attrs["src"]
            url = urlsplit(src)
            relative = unquote(url.path)
            if url.scheme or url.netloc or relative.startswith("/") or "\\" in relative:
                raise ValueError("附件路径必须在导出文件夹内：" + src)
            path = (root / relative).resolve()
            if not path.is_relative_to(root):
                raise ValueError("附件路径必须在导出文件夹内：" + src)
            if not path.is_file():
                missing.append(relative)
                continue
            if not 0 < path.stat().st_size <= MAX_ATTACHMENT:
                raise ValueError("附件为空或超过 64 MiB：" + path.name)
            if path not in files:
                files.append(path)
        names = [unicodedata.normalize("NFC", file.name).casefold() for file in files]
        if len(names) != len(set(names)):
            raise ValueError("同一条 MEMO 中有多个同名附件。")
        signature = "\0".join((stamp, content.markup(), json.dumps(tags, ensure_ascii=False),
                                "\0".join(digest(path) for path in files)))
        key = hashlib.sha256(signature.encode()).hexdigest()
        count = occurrences.get(key, 0)
        occurrences[key] = count + 1
        if count:
            key += "-" + str(count)
        legacy_title = (text.splitlines()[0] if text else "flomo 图片笔记")[:70]
        marker = "flomo-import:" + key
        legacy_body = "<div>" + html.escape(legacy_title) + "</div><h1>" + html.escape(legacy_title) + "</h1>"
        legacy_body += "<p>flomo 原始时间：" + html.escape(stamp) + "</p>" + content.markup()
        if tags:
            legacy_body += "<p>flomo 标签：" + html.escape(" · ".join(tags)) + "</p>"
        legacy_body += "<p>" + marker + "</p>"
        title, body = notes_markup(content, tags, has_attachments=bool(files))
        notes.append(dict(key=key, title=title, time=stamp, tags=tags, body=body,
                          legacy_body=legacy_body, marker=marker, files=files))
    if missing:
        raise ValueError("附件缺失，未执行导入：\n" + "\n".join(missing))
    if not notes:
        raise ValueError("未找到 flomo MEMO")
    return notes


def plan_import(notes, *, layout="single", folder=DEFAULT_FOLDER, untagged="folder", tags=(), limit=None):
    """Plan folder paths without touching Notes. An empty path is the account's default folder."""
    if layout not in ("single", "grouped", "top-level") or untagged not in ("folder", "direct"):
        raise ValueError("文件夹布局或无标签规则无效。")
    folder = folder.strip()
    if layout != "top-level" and not folder:
        raise ValueError("请输入根文件夹名称。")
    if limit is not None and limit < 1:
        raise ValueError("--limit 必须大于零")
    selected = []
    requested = tuple(tag.removeprefix("#").strip().strip("/") for tag in tags)

    def matches(label, wanted):
        return label == wanted or label.startswith(wanted + "/")

    for note in notes:
        available = [tag for tag in note["tags"] if tag.strip()]
        matched = [tag for tag in available if any(matches(tag, wanted) for wanted in requested)]
        if requested and not matched:
            continue
        candidates = matched if requested else available
        preferred = min(candidates, key=lambda tag: (-len(tag.split("/")), tag)) if candidates else None
        if layout == "single":
            path = (folder,)
        else:
            prefix = (folder,) if layout == "grouped" else ()
            suffix = tuple(part.strip() for part in preferred.split("/") if part.strip()) if preferred else ()
            if not suffix and untagged == "folder":
                suffix = ("未分类",)
            path = prefix + suffix
        if len(path) > 30 or any("\n" in part or "\r" in part or len(part) > 180 for part in path):
            raise ValueError("目标文件夹名称或层级无效。")
        selected.append((note, path))
        if limit is not None and len(selected) == limit:
            break
    return selected


def osa(script, *args):
    result = subprocess.run(['/usr/bin/osascript','-e', 'on run argv\n'+script+'\nend run', '--', *map(str,args)],capture_output=True,text=True,timeout=90)
    if result.returncode: raise RuntimeError(result.stderr.strip())
    return result.stdout.strip()

FOLDER = r'''
set accountName to item 1 of argv
tell application "Notes"
  if accountName is "" then
    set targetAccount to default account
  else
    set targetAccount to account accountName
  end if
  if (count argv) is 1 then return id of default folder of targetAccount
  set componentName to item 2 of argv
  set matches to every folder of targetAccount whose name is componentName
  set topMatches to {}
  repeat with f in matches
    if class of container of f is account then set end of topMatches to contents of f
  end repeat
  if (count topMatches) > 1 then error "账户下有多个同名文件夹，请重命名后再导入。"
  if (count topMatches) is 0 then
    set targetFolder to make new folder at targetAccount with properties {name:componentName}
  else
    set targetFolder to item 1 of topMatches
  end if
  repeat with i from 3 to count argv
    set componentName to item i of argv
    set matches to every folder of targetFolder whose name is componentName
    if (count matches) > 1 then error "有多个同名子文件夹，请重命名后再导入。"
    if (count matches) is 0 then
      set targetFolder to make new folder at targetFolder with properties {name:componentName}
    else
      set targetFolder to item 1 of matches
    end if
  end repeat
  return id of targetFolder
end tell

'''

FIND_OR_STAGE = '''
set oldMarker to item 2 of argv
set savedId to item 3 of argv
set pendingMarker to item 4 of argv
tell application "Notes"
 set targetFolder to folder id (item 1 of argv)
 if savedId is not "" then
  set savedNotes to every note of targetFolder whose id is savedId
  if (count savedNotes) is 1 then return id of item 1 of savedNotes
 end if
 set matches to every note of targetFolder whose body contains oldMarker
 if (count matches) > 1 then error "发现重复导入标记，请检查目标文件夹"
 if (count matches) is 1 then return id of item 1 of matches
 set pending to every note of targetFolder whose name is pendingMarker
 if (count pending) > 1 then error "发现重复的待导入笔记"
 if (count pending) is 1 then return id of item 1 of pending
 set n to make new note at targetFolder with properties {body:"<p>" & pendingMarker & "</p>"}
 return id of n
end tell
'''

ATTACH = '''
tell application "Notes"
 set n to note id (item 1 of argv)
 set fileName to item 3 of argv
 set existing to every attachment of n whose name is fileName
 if (count existing) > 0 then return id of item 1 of existing
 set a to make new attachment at n with data (POSIX file (item 2 of argv))
 set newId to id of a
 set hits to {}
 set attachmentIds to id of every attachment of n
 repeat with i from 1 to count of attachmentIds
  if item i of attachmentIds is newId then set end of hits to i
 end repeat
 repeat with j from (count of hits) to 2 by -1
  delete attachment (item j of hits) of n
 end repeat
 return newId
end tell
'''
COUNT = '''
tell application "Notes"
 set n to note id (item 1 of argv)
 return count of attachments of n
end tell
'''
SAVE = '''
tell application "Notes"
 set n to note id (item 1 of argv)
 set a to first attachment of n whose id is (item 2 of argv)
 save a in (POSIX file (item 3 of argv))
end tell
'''

READ_BODY = '''
tell application "Notes" to return body of note id (item 1 of argv)
'''
REPLACE_BODY = '''
set oldBody to read (POSIX file (item 2 of argv)) as «class utf8»
set cleanBody to read (POSIX file (item 3 of argv)) as «class utf8»
tell application "Notes"
 set n to note id (item 1 of argv)
 considering case
  if body of n is not oldBody and body of n is not (oldBody & linefeed) then error "备忘录正文在修复前发生变更"
 end considering
 set body of n to cleanBody
end tell
'''

def body_text(markup):
    parser = Parser()
    parser.feed(markup)
    return ''.join(parser.root.text().split())


def verify_attachments(note_id, paths, work, *, attach):
    for path in paths:
        if attach:
            attachment_id = osa(ATTACH, note_id, path, path.name)
        else:
            attachment_id = osa('''
tell application "Notes"
 set n to note id (item 1 of argv)
 return id of first attachment of n whose name is (item 2 of argv)
end tell
''', note_id, path.name)
        saved = work / ('verify-' + path.name)
        saved.unlink(missing_ok=True)
        osa(SAVE, note_id, attachment_id, saved)
        if not saved.is_file() or digest(saved) != digest(path):
            raise RuntimeError('附件保存内容验证失败：' + path.name)
        saved.unlink()
    count = int(osa(COUNT, note_id))
    if count != len(paths):
        raise RuntimeError(f'附件数量不符：预期 {len(paths)}，实际 {count}')
    return count


def save_journal(path, journal):
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(journal, ensure_ascii=False, indent=2))
    temporary.replace(path)


def default_state_dir():
    legacy = Path("work/import").resolve()
    if (legacy / "journal.json").is_file():
        return legacy
    return Path.home() / "Library/Application Support/Apple Notes Migrator/Python"


def import_plan(planned, *, account="", state_dir=None, progress=print):
    """Write a plan to macOS Notes. Return counts for saved and skipped notes.

    Call this while the open_export context is active. The optional progress
    callback receives human-readable messages and may be set to None.
    """
    if sys.platform != "darwin":
        raise RuntimeError("写入苹果备忘录需要在 macOS 上运行。")
    work = Path(state_dir or default_state_dir()).expanduser().resolve()
    work.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (work / "lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise RuntimeError("同一导入记录已被另一个进程使用。") from exc
        with tempfile.TemporaryDirectory(prefix="flomo-write-") as temporary:
            return _write_plan(list(planned), account, work, Path(temporary), progress)


def _write_plan(planned, account, state_dir, temporary, progress):
    journal_path = state_dir / "journal.json"
    journal = json.loads(journal_path.read_text()) if journal_path.exists() else {}
    folder_ids = {}
    counts = {"saved": 0, "skipped": 0}
    for index, (note, path) in enumerate(planned, 1):
        if path not in folder_ids:
            folder_ids[path] = osa(FOLDER, account, *path)
        folder_id = folder_ids[path]
        key = json.dumps([folder_id, note["key"]])
        legacy_key = json.dumps([account, path[0], note["key"]], ensure_ascii=False) if len(path) == 1 else ""
        entry = journal.get(key, journal.get(legacy_key, {}))
        saved_id = entry.get("id", "")
        pending = "flomo-pending:" + note["key"]
        note_id = osa(FIND_OR_STAGE, folder_id, note["marker"], saved_id, pending)
        current_body = osa(READ_BODY, note_id)
        legacy = note["marker"] in current_body
        staged = body_text(current_body) == pending
        if not legacy and not staged and entry.get("status") == "verified" and saved_id == note_id:
            counts["skipped"] += 1
            if progress:
                progress(f"[{index}/{len(planned)}] 已导入，跳过")
            continue
        if legacy or staged:
            if legacy:
                if body_text(current_body) != body_text(note["legacy_body"]):
                    raise RuntimeError("旧版笔记内容有变更，已跳过覆盖：" + note["title"])
                verify_attachments(note_id, note["files"], temporary, attach=False)
                (state_dir / (note["key"] + "-legacy.html")).write_text(current_body, encoding="utf-8")
            old_path, new_path = temporary / "old.html", temporary / "new.html"
            old_path.write_text(current_body, encoding="utf-8")
            new_path.write_text(note["body"], encoding="utf-8")
            journal[key] = {"id": note_id, "status": "in_progress", "layout": 2}
            save_journal(journal_path, journal)
            osa(REPLACE_BODY, note_id, old_path, new_path)
        else:
            if body_text(current_body) != body_text(note["body"]):
                raise RuntimeError("待恢复的笔记正文有变更：" + note["title"])
            journal[key] = {"id": note_id, "status": "in_progress", "layout": 2}
            save_journal(journal_path, journal)
        count = verify_attachments(note_id, note["files"], temporary, attach=True)
        if body_text(osa(READ_BODY, note_id)) != body_text(note["body"]):
            raise RuntimeError("备忘录回读的正文与 flomo 原文不一致：" + note["title"])
        journal[key]["status"] = "verified"
        save_journal(journal_path, journal)
        counts["saved"] += 1
        if progress:
            progress(f"[{index}/{len(planned)}] 正文和附件已验证，附件 {count} 个")
    return counts


def main(argv=None):
    parser = argparse.ArgumentParser(description="批量导入 flomo 正文和附件到苹果备忘录。默认仅预览。")
    parser.add_argument("source", nargs="?", type=Path, help="flomo ZIP、解压目录或汇总 HTML")
    parser.add_argument("--import", dest="apply", action="store_true", help="实际写入苹果备忘录")
    parser.add_argument("--layout", choices=("single", "grouped", "top-level"), default="single",
                        help="单文件夹、总目录下按标签分层、账户顶层按标签分层")
    parser.add_argument("--folder", default=DEFAULT_FOLDER, help="单文件夹或总目录名称")
    parser.add_argument("--untagged", choices=("folder", "direct"), default="folder",
                        help="按标签分层时，无标签笔记放「未分类」或直接保存")
    parser.add_argument("--tag", action="append", default=[], help="选择标签及子标签，可重复")
    parser.add_argument("--account", default="", help="备忘录账户名称，默认使用默认账户")
    parser.add_argument("--state-dir", type=Path, help="导入记录所在目录")
    parser.add_argument("--limit", type=int, help="仅处理前 N 条匹配笔记")
    args = parser.parse_args(argv)
    source = args.source
    if source is None:
        sources = list(Path(".").glob("flomo*/*.html"))
        if len(sources) != 1:
            parser.error("请指定一个 flomo ZIP、解压目录或汇总 HTML。")
        source = sources[0]
    with open_export(source) as notes:
        planned = plan_import(notes, layout=args.layout, folder=args.folder,
                              untagged=args.untagged, tags=args.tag, limit=args.limit)
        print(f"检查通过：{len(planned)} 条笔记，{sum(len(n['files']) for n, _ in planned)} 个本地附件。", flush=True)
        if not args.apply:
            for note, path in planned:
                print(" / ".join(path) or "账户默认备忘录文件夹", "←", note["title"])
            print("预览完成。加 --import 开始实际导入。")
            return
        counts = import_plan(planned, account=args.account, state_dir=args.state_dir)
        print(f"导入完成：写入 {counts['saved']} 条，跳过 {counts['skipped']} 条。")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, OSError, zipfile.BadZipFile, subprocess.TimeoutExpired) as error:
        print("已停止：" + str(error) + "\n已完成的导入仍会保留。发生超时请先检查备忘录再重试。", file=sys.stderr)
        sys.exit(1)
