<p align="center">
  <img src="MacApp/Assets/AppIcon.png" width="112" alt="Apple Notes Migrator 图标">
</p>

# Apple Notes Migrator · 迁移至苹果备忘录

这是一个面向多个来源的苹果备忘录导入工具。目前支持 flomo。应用自动解析导出的 HTML，每条 MEMO 创建一条备忘录，自动添加本地图片。Mac App 和单文件 Python 工具通过 AppleScript 写入本机备忘录。

## 支持的平台

| 来源 | 写作、导出与迁移说明 | 独立 Python 文件 |
| --- | --- | --- |
| flomo（浮墨） | [渠道说明](docs/platforms/flomo.md) | [查看 flomo_import.py](flomo_import.py) · [直接下载 .py](https://raw.githubusercontent.com/CurtisYan/apple-notes-migrator/main/flomo_import.py) |

## 只下载 Python 脚本

想在自己的项目使用 flomo 导入逻辑，可以只下载 `flomo_import.py`，无需下载整个仓库或安装 Mac App。使用 Python 3.9+，无需额外 Python 包。写入苹果备忘录需要 macOS。

```sh
python3 flomo_import.py ~/Downloads/flomo.zip --layout grouped
python3 flomo_import.py ~/Downloads/flomo.zip --layout grouped --import
```

第一行只预览，第二行才写入。也可传解压后的文件夹或汇总 HTML。用 `--help` 查看账户、目标文件夹、标签和无标签笔记的选项。作为 Python 模块使用的示例见 [flomo 渠道说明](docs/platforms/flomo.md#只下载-python-文件)。

## Mac 应用

双击项目中的 **迁移至苹果备忘录.app**。当前构建支持 Apple 芯片和 Intel Mac，最低系统要求为 macOS 14 Sonoma。应用无需单独安装 Python。

1. 首次打开时，在没有侧栏的首页点选来源平台卡片（目前只有 flomo），进入工作台后再拖入 ZIP，或选择已解压的导出文件夹、HTML。下次打开会直接进入上次选定的平台，侧栏的「返回平台选择」仍可回到首页。直接拖入 ZIP 时，App 会使用目前唯一的来源 flomo。扫描完成后，可以通过侧栏筛选一个或多个标签。
2. 每张卡片显示标题和最多两行正文。点铅笔直接在标题行重命名，点勾或按 Return 保存，Esc 取消。展开箭头会显示全文和附件。用大勾选框选中文章后，可以通过底部「批量改标题」逐条调整，或用包含 `{原标题}` 和 `{序号}` 的模板批量填写。
3. 在「文件夹布局」选择同一根文件夹或按标签创建多个账户顶层文件夹。无标签的文章可放入「未分类」或直接保存。直接保存时，集中布局放进所选根文件夹，顶层布局放进所选账户的默认备忘录文件夹。应用会记住布局、根文件夹名称、账户和无标签处理方式。相同路径会复用已有文件夹；可以在展开的文章行内修改相应标签的目标路径。
4. 确认后点击「导入备忘录」。首次写入时，同意 macOS 的备忘录自动化授权。应用逐个校验附件。已导入的文章会变灰、标记为「已导入」并取消勾选。下次打开同一份备份可以继续处理待导入的文章。重新勾选已导入文章时，确认后会新建副本。
5. 可选：从「设置」配置 AI、测试连接并保存。支持 OpenAI 兼容 Chat Completions 和 Anthropic Messages。测试连接只发送内置示例；点「为所选拟标题」后，勾选且尚无手动标题的正文才会发送给配置的服务。密钥保存在本地应用目录中，仅当前 macOS 用户具备常规读取权限，文件未加密。从旧版升级时需要重新输入一次。

应用会校验刚写入的备忘录标题和附件字节。它通过 HTML 写入标题样式，部分 HTML 格式的转换由系统备忘录控制。AI 连接可接入兼容的本机地址，其他地址使用 HTTPS。应用不会修改源 ZIP。

要从源码重建，运行 `zsh ./build-mac-app.sh`。这是本机签名构建，尚未做 Apple 公证。

接入新平台或修改现有渠道时，请遵循 [项目规范](PROJECT_STANDARDS.md)。

[查看 Mac App 图标候选](design/icons/README.md)。
