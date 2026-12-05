<p align="center">
  <img src="MacApp/Assets/AppIcon.png" width="112" alt="Apple Notes Migrator 图标">
</p>

# Apple Notes Migrator · 迁移至苹果备忘录

**简体中文** · [English](README.en.md)

这是一个面向多个来源的苹果备忘录导入工具。目前支持 flomo。应用自动解析导出的 HTML，每条 MEMO 创建一条备忘录，自动添加本地图片。Mac App 和单文件 Python 工具通过 AppleScript 写入本机备忘录。

## 支持的平台

| 来源 | 写作、导出与迁移说明 | 独立 Python 文件 |
| --- | --- | --- |
| flomo（浮墨） | [Flomo 渠道说明](docs/platforms/flomo.md) | [flomo_import.py](flomo_import.py) |

## 只下载 Python 脚本

从上表选择来源平台，单独下载对应的 Python 文件，即可在命令行运行，或将它作为模块用于自己的项目。无需下载整个仓库或安装 Mac App。写入苹果备忘录需要 macOS。

各平台的导出格式、Python 版本要求、运行示例和可用参数，请参阅该平台的渠道说明。建议先预览导入结果，确认后再写入备忘录。

**复用 Python 文件须标注出处。** 如果复制、修改或再分发本仓库的 Python 脚本，请在项目文档或源码中注明 [Apple Notes Migrator（CurtisYan）](https://github.com/CurtisYan/apple-notes-migrator) 并附上仓库链接，同时保留文件内已有的版权和第三方许可证声明。

## Mac 应用

双击项目中的 **迁移至苹果备忘录.app**。当前构建支持 Apple 芯片和 Intel Mac，最低系统要求为 macOS 14 Sonoma。应用无需单独安装 Python。

- 导入备份里的笔记和附件，目前支持 flomo 的 ZIP、文件夹与 HTML。
- 预览正文和附件，单条或批量修改标题。
- 按标签筛选笔记，并按标签层级创建备忘录文件夹。
- 分批导入，记录已导入的笔记，并允许确认后导入副本。
- 可选 AI 批量拟标题，在独立窗口切换「建议更改」与「全部标题」，单条或批量应用。支持 OpenAI 兼容接口和 Anthropic Messages。

## 源码构建

要从源码重建，运行 `zsh ./build-mac-app.sh`。这是本机签名构建，尚未做 Apple 公证。

接入新平台或修改现有渠道时，请遵循 [项目规范](PROJECT_STANDARDS.md)。
