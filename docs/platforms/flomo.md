# flomo → 苹果备忘录

这个渠道把 flomo 导出的每条 MEMO 转成一条苹果备忘录。可用 [Mac App](../../README.md#mac-应用)，也可以只下载 [flomo_import.py](../../flomo_import.py)，作为命令行工具或 Python 模块使用。

## flomo 的正文规则

| 项目 | flomo 的规则 |
| --- | --- |
| 正文 | 一条 MEMO 是按输入顺序排列的段落。编辑器可换行、分段。官方指南未提供独立标题字段或 Markdown 的标题层级。 |
| 行内格式 | 官方确认加粗、高亮、下划线。官方编辑器指南没有把斜体或删除线列为支持格式。 |
| 列表 | 支持无序、有序列表。在输入框里可用短横线加空格，或数字、句点加空格来创建列表。 |
| 标签 | 标签写作 `#标签`，多个标签用空格分隔，可在正文任意位置出现。用 `/` 表示层级，例如 `#旅行/日本/京都` 是三级。官方展示了三级用法，未给出固定最大层数。 |
| 图片 | 可上传到 MEMO。官方说明不支持在正文段落中插入图片，迁移时按导出顺序追加附件。 |

来源：[flomo 快速记录](https://help.flomoapp.com/basic/quick-input.html)、[flomo 多级标签](https://help.flomoapp.com/basic/tag.html)。

## 导出包是什么样的

在 flomo 的账号设置可以全量导出。在标签页或搜索结果中也可以导出当前条件下的内容。导出视图中的筛选器只控制这个 HTML 页面显示哪些条目。导出文件里有哪些 MEMO，取决于在 flomo 内发起导出时的范围。[flomo 存储与导出](https://help.flomoapp.com/basic/storage.html)

项目实际读取过的 ZIP 解开后包含一份汇总 HTML 和相对路径引用的附件目录。外层目录名、HTML 文件名、路径里的日期和文件 ID 只是示例：

```text
flomo@demo-20261204/
├── demo 的笔记.html
└── file/
    └── 2026-12-04/
        └── 123456/
            └── photo.jpg
```

下面是合成的单条记录示例，采用实测导出的字段和层级：

```html
<div class="memo" data-tags="[&quot;旅行&quot;,&quot;旅行/日本&quot;]">
  <div class="time">2026-12-04 10:00:00</div>
  <div class="content">
    <p>京都旅行记录</p>
    <p>第一站去看<strong>红叶</strong>。</p>
  </div>
  <div class="files">
    <img src="file/2026-12-04/123456/photo.jpg" alt="memo image">
  </div>
</div>
```

`.memo` 的边界决定如何区分笔记，`.content` 是富文本正文，`.time` 是源时间，`data-tags` 是 HTML 实体转义后的 JSON 数组。每条 `.memo` 内的 `src` 都相对这份汇总 HTML 解析。程序不需要先生成一份永久的小 HTML 文件，也不需要执行导出页里的 JavaScript。

这些选择器来自当前样本。如果 flomo 改了 HTML 结构，应先更新样本测试，再更新解析。

## 如何写入苹果备忘录

1. 读取 ZIP、解压目录或 HTML。ZIP 在私有临时目录中展开，最终清理。每个 `.memo` 形成一条正文、标签、时间和附件对应关系。
2. 重新生成安全的正文 HTML，保留常见的段落、空行、加粗、下划线、列表和链接。首个较短的单行段落可以排成标题样式。自动标题排除在该 MEMO 的标签元数据中登记的分类标签；开头只有标签时，取后面的正文。标签用于选择目标文件夹，原文中的标签文字仍保留在正文。flomo 导出中没有独立的标题字段。
3. 确定目标路径。单文件夹模式将所有选中笔记放在一个目录。按标签模式以 `/` 创建文件夹层级，可放在一个根目录下或直接放在账户顶层。Python 版的多个标签按层级最深、同层按字典序决定一个归属。Mac App 可在列表中换目标路径。
4. 使用 macOS 的 AppleScript 控制备忘录创建笔记并添加真实的本机附件。备忘录负责生成标题和应用正文显示样式。附件通过 Notes 的保存命令读回，按 SHA-256 比对。Python 版也会核对读回的正文和附件数。图片写入逻辑参考 [apple-notes-mcp](https://github.com/sweetrb/apple-notes-mcp#add-attachment)，单文件中保留了相关 MIT 许可。
5. 用目标文件夹 ID 和来源内容标识记录导入进度。Python 重跑相同目标时会跳过已验证的条目。Mac App 共用工作台会为有记录的文章标记「已导入」并取消默认勾选。重新勾选并确认后可创建副本。Python 和 Mac App 各自保存导入记录，混用时不跨工具去重。

源时间参与识别和预览，不会覆盖苹果备忘录的系统创建日期。分类路径使用 flomo 标签元数据，正文里的原文字样继续保留。应用不会承诺把这些标签转换成苹果原生标签。HTML 标题的视觉样式由备忘录转换，可能与手动套用苹果原生段落样式有差别。

## 只下载 Python 文件

使用 macOS、已可用的苹果备忘录和 Python 3.9 或更新版本。无需安装 Python 第三方包。首次写入可能需要允许运行脚本的终端控制备忘录。

```sh
# 只预览，按标签在根目录下创建层级，无标签放到根目录
python3 flomo_import.py ~/Downloads/flomo.zip --layout grouped --untagged direct

# 用相同选项实际导入
python3 flomo_import.py ~/Downloads/flomo.zip --layout grouped --untagged direct --import

# 限定标签和前 3 条，预览到顶层文件夹
python3 flomo_import.py ~/Downloads/flomo.zip --layout top-level --tag '旅行/日本' --limit 3
```

`--layout single`（默认）使用一个文件夹。用 `--folder` 改根目录或单文件夹名称，用 `--account` 指定账户。除单文件夹模式外，`--untagged folder` 创建「未分类」；`direct` 在集中布局下放进根文件夹，在顶层布局下放进账户默认文件夹。

可在自己的项目中调用同一个文件：

```python
from flomo_import import open_export, plan_import, import_plan

with open_export("flomo.zip") as memos:
    plan = plan_import(memos, layout="grouped", folder="笔记迁移", tags=("旅行",))
    for memo, path in plan:
        print(memo["title"], path)
    # 确认后可执行：
    # import_plan(plan, account="iCloud")
```

ZIP 的附件路径仅在 `with` 作用域内有效。缺失或超限的附件会终止 Python 预检。默认导入记录位于 `~/Library/Application Support/Apple Notes Migrator/Python/`，为兼容旧版本，如果当前目录已有 `work/import/journal.json` 就沿用。可用 `--state-dir` 明确指定。移动或清空这份记录会影响去重。

**验收范围。** 已在 macOS 15 用真实导出样本验证单个 Python 文件独立读取 ZIP、两条笔记按层级落位、两张图片读回校验与重复运行跳过。仓库中的合成用例用于日常回归，真实笔记及附件不随仓库发布。
