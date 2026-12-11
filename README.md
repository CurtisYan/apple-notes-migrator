<p align="center">
  <img src="MacApp/Assets/AppIcon.png" width="112" alt="Apple Notes Migrator 图标">
</p>

# Apple Notes Migrator · 迁移至苹果备忘录

**简体中文** · [English](README.en.md)

在 Mac 上迁移和整理苹果备忘录。支持 flomo 备份，也支持把多种来源导出的 Markdown 笔记和本地附件批量导入。

## 支持的平台

| 来源 | 写作、导出与迁移说明 | 独立 Python 文件 |
| --- | --- | --- |
| flomo（浮墨） | [Flomo 渠道说明](docs/platforms/flomo.md) | [flomo_import.py](flomo_import.py) |
| Markdown（万能导、Notion 等） | [Markdown 渠道说明](docs/platforms/markdown.md) | [markdown_import.py](markdown_import.py) |

## 只下载 Python 脚本

从上表选择来源平台，单独下载对应的 Python 文件，即可在命令行运行，或将它作为模块用于自己的项目。无需下载整个仓库或安装 Mac App。写入苹果备忘录需要 macOS。

各平台的导出格式、Python 版本要求、运行示例和可用参数，请参阅该平台的渠道说明。

下载 [Markdown 单文件脚本](markdown_import.py) 后，可先预览导出目录，再确认写入。

```sh
python3 -m pip install 'markdown-it-py>=3,<5'
python3 markdown_import.py export.zip
python3 markdown_import.py export.zip --import
```

**复用 Python 文件须标注出处。** 如果复制、修改或再分发本仓库的 Python 脚本，请在项目文档或源码中注明 [Apple Notes Migrator（CurtisYan）](https://github.com/CurtisYan/apple-notes-migrator) 并附上仓库链接，同时保留文件内已有的版权和第三方许可证声明。

## Mac 应用

[下载 Mac 应用](https://github.com/CurtisYan/apple-notes-migrator/releases/latest)。支持 macOS 14 Sonoma 及以上版本，兼容 Apple 芯片和 Intel Mac。

v0.2.0 安装包支持 flomo。Markdown 入口可从本仓库源码构建。

- 导入 flomo 的 ZIP、文件夹或 HTML，以及 Markdown 文件夹或 ZIP。Markdown 导入保留子目录和本地附件。
- 预览正文和附件，单条或批量修改标题。
- 按 flomo 标签筛选笔记，并按标签层级创建备忘录文件夹。
- 分批导入，记录已导入的笔记，并允许确认后导入副本。
- **备忘录文件操作**。浏览文件夹、打开笔记，并在同一账户内批量移动笔记和子文件夹。移动支持拖放、撤销和重做。
- 可选 AI 批量拟标题，在独立窗口切换「建议更改」与「全部标题」，单条或批量应用。支持 OpenAI 兼容接口和 Anthropic Messages。

## 数据隐私

备忘录管理数据只在本地读取和处理。使用可选的 AI 拟标题时，应用会将所选导入内容的标题和正文摘录发送到你配置的 AI 服务。

## 源码构建

运行 `zsh ./build-mac-app.sh` 构建 Mac 应用。

接入新平台或修改现有渠道时，请遵循 [项目规范](PROJECT_STANDARDS.md)。
