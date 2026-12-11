# Markdown 文件夹或 ZIP 导入苹果备忘录

在 Mac App 的来源页选择「Markdown」，然后选择导出文件夹或 ZIP。每个 UTF-8 的 `.md` 或 `.markdown` 文件对应一条备忘录。文件名作为默认标题。根文件夹默认为「Markdown 导入」，其中保留导出包的子目录。

## 从来源平台导出

- **万能导**。选择来源平台并导出 Markdown，保留原目录、图片和附件文件。语雀、有道云笔记和 Obsidian 可以先走这条路径。导出器生成的 Markdown 目录索引也会出现在预览里，可以取消勾选。 [万能导使用教程](https://github.com/tllovesxs/wandao/blob/main/docs/使用教程.md)
- **Notion**。选择「Markdown & CSV」，需要子页面时勾选一并导出。选择含 Markdown 的 ZIP 或已解压的文件夹。若工作区 ZIP 里面还有分卷 ZIP，先解开外层，再选择含 Markdown 的分卷。CSV 数据库不会转换为笔记，正文明确引用的本地 CSV 可以作为附件。 [Notion 官方导出说明](https://www.notion.com/help/export-your-content#export-as-markdown-csv)
- **其他 Markdown 导出**。保留每篇正文和资源的相对位置。Obsidian 原始库中的 `![[...]]` 等专有语法需要先转成标准 Markdown 链接。

```text
export/
  首页.md
  项目/
    周报.md
  files/
    截图 1.png
    附录.pdf
```

`项目/周报.md` 可以用 `![截图](../files/截图%201.png)` 和 `[附录](../files/附录.pdf)` 引用资源。父目录引用允许在选定的导出根目录内解析。若整包带一层外目录，选择解压后的内层目录可以省去这一层。

## 正文、附件和导入记录

- 标题、段落、列表、加粗、斜体、删除线、引用、代码和表格转换为备忘录可接收的 HTML。Apple Notes 可能调整最终样式。原始 HTML、下划线、高亮、任务状态及平台特有元数据没有专门映射。正文里的标签仍是文本，文件夹来自导出目录。
- 标准 Markdown 图片和链接可以带入导出目录内的本地文件。附件由备忘录附在正文之后，引用文字留在原位。远程图片不下载，远程网页保留为链接，链接到其他 Markdown 页面时保留文字。每个附件最多 64 MiB，同一条笔记中的附件须使用不同文件名。
- 预览会标出缺失和越界的资源，受影响的笔记会报告失败，其余笔记可继续导入。ZIP 有路径和体积检查。导入后会回读正文并校验附件。
- 路径和 Markdown 文件内容不变时可识别重试。App 会提示已导入的笔记，可以明确选择创建副本。脚本按实际目标文件夹记录导入结果。两者各自保存记录。只更新附件而未修改 Markdown 时，已有的导入记录仍然有效。
- 首次实际写入需要在 macOS「隐私与安全性 → 自动化」中允许控制备忘录。App 本地预览只读取所选导出与本应用的导入记录。

## Python 命令行和调用

需要 Python 3.9 或更新版本。预览读取本地导出，写入需要 macOS。下载 [markdown_import.py](../../markdown_import.py) 即可使用。

```sh
python3 -m pip install 'markdown-it-py>=3,<5'
python3 markdown_import.py ./export.zip
python3 markdown_import.py ./export.zip --folder 'Markdown 导入' --import
```

`--limit 3` 只处理前 3 条。还可以用 `--account` 指定账户，用 `--state-dir` 指定导入记录目录。以模块调用时，在 `open_export` 的作用域内完成附件处理。

```python
from markdown_import import import_plan, open_export, plan_import

with open_export("export.zip") as notes:
    planned = plan_import(notes, folder="Markdown 导入")
    for note, destination in planned:
        print(note.relative_path, destination, note.missing)
    # 确认后再调用 import_plan(planned) 写入。
```

脚本使用 [markdown-it-py（MIT）](https://github.com/executablebooks/markdown-it-py)。Apple Notes 附件逻辑沿用 flomo 渠道，保留 [第三方许可证](../../THIRD_PARTY_LICENSE.txt)。

## 验证与上游合作

合成样本覆盖多条笔记、中文路径、多级文件夹、图文和附件、缺失和越界引用、ZIP 预览、模拟写入和重复执行。flomo 渠道继续按原方式处理标签。真实备忘录写入和各平台的真实导出仍待实测。

万能导的 Apple Notes 插件建议已登记在上游。 [万能导 Issue #196](https://github.com/tllovesxs/wandao/issues/196)
