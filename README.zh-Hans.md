<p align="center"><img src="Design/inkflit-icon.png" alt="Inkflit icon" width="120" /></p>

<h1 align="center">Inkflit</h1>

<p align="center"><strong>给值得记下的想法留一点空间。</strong><br />Markdown · Vim · Local-first · macOS</p>

<p align="center"><a href="README.md">English</a> · 简体中文 · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a><br />
<a href="https://inkflit.phpz.org/zh-Hans/">官网</a> · <a href="https://github.com/dofy/Inkflit">GitHub</a> · <a href="https://github.com/dofy/Inkflit/issues">Issues</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/Mac-Apple%20Silicon-536b83?style=flat-square" alt="Mac: Apple Silicon" />
  <img src="https://img.shields.io/badge/macOS-13%2B-3e586c?style=flat-square" alt="macOS 13 or later" />
  <img src="https://img.shields.io/badge/notes-local--first-69816b?style=flat-square" alt="Local-first notes" />
  <img src="https://img.shields.io/badge/editor-Markdown%20%2B%20Vim-9c6f50?style=flat-square" alt="Markdown and Vim editor" />
  <img src="https://img.shields.io/badge/languages-4-6d6984?style=flat-square" alt="Four interface languages" />
</p>

本地优先的 macOS 浮窗笔记：多条笔记、Markdown 编辑、代码高亮、Vim 模式及自动保存。 首次启动时，Inkflit 会按系统语言创建一篇欢迎笔记。在「设置 → 关于」点击「重新生成引导笔记」，会按当前应用语言把全部七篇引导笔记放在已有笔记之前，并打开欢迎页。

<p align="center"><img src="docs/images/editor.png" alt="GitHub Light Default 主题下的书店清单和 JavaScript 代码" width="480" /></p>

<p align="center"><img src="docs/images/settings.png" alt="外观设置中的十二种配色主题，当前选中 Rosé Pine Dawn" width="560" /></p>

设置以侧栏分类，支持后退和前进。设置仍打开时，触发收起笔记的 Esc 操作会让设置在笔记所在屏幕显示到前台。


## 构建和运行

需要 macOS 13 或更新版本、Xcode Command Line Tools、Node.js 和 npm。

```sh
npm ci
npm run build
open build/Inkflit.app
```

`npm run test:storage` 检查存储恢复；`npm run test:recovery` 使用独立原生应用验证恢复提示和重启。

运行 `./scripts/install.sh` 可安装到 `~/Applications/Inkflit.app`，也可传入其他绝对 `.app` 路径。脚本拒绝覆盖已有应用。

首次运行前执行 `npx playwright-core install chromium-headless-shell`。`npm test` 依次运行 Node 和无头浏览器测试，`npm run test:headless` 可单独验证页面。详见[测试准备与覆盖范围](docs/native-assertions.md)。

运行 `npm run test:node` 检查编辑逻辑；`npm run test:native` 使用独立测试笔记和原生窗口验证代码输入、缩进与 Vim 撤销重做。

应用常驻菜单栏。快捷键默认 `Control + Option + Space`，按一次打开笔记。右下角的键帽显示当前的全局快捷键。图钉关闭时，再按一次可收起窗口。点击菜单栏笔记图标，选择“设置…”，或在应用中按 `⌘,`，即可录制、清除或恢复全局快捷键；注册冲突时会显示提示，不覆盖已有快捷键。设置窗口支持 `⌘W` 关闭，并提供离线使用帮助。设置中也可选择登录 Mac 时自动启动；若系统要求授权，请在系统设置中允许。拖动窗口顶部的空白条可以移动浮窗；图钉关闭时，切换到其他应用也会自动收起浮窗。

主窗口默认宽高比为 2:3，也可以自由调整大小。在「设置 → 外观」选择主题，或按 ⌘⇧P 打开「配色主题」，也可直接搜索主题名。用 ↑ ↓ 或将鼠标移到主题上，便签和代码高亮会实时换色。按回车或点击保存，按 Esc 取消预览。“设置 → 语言”可选择英语、简体中文、繁体中文或日语，默认跟随系统。

默认使用 GitHub Light Default。

- **浅色**　GitHub Light Default · Rosé Pine Dawn · Ayu Light · Everforest Light · Catppuccin Latte
- **深色**　GitHub Dark Default · Gruvbox Dark · One Dark Pro · Everforest Dark · Dracula · Monokai · Night Owl

按住 ⌘ 点按笔记里带下划线的网址即可打开。Vim 普通模式下，用 `j`、`k` 在中英文等不同字宽的行之间移动时，光标会保持在相同的屏幕列。

应用默认自动检查更新。可在**设置 → 通用**中关闭，也可点**立即检查…**。有新版本时，由你确认安装。也可在命令面板运行「检查更新」。

唤起时，窗口出现在鼠标所在屏幕，并按窗口可移动范围（屏幕可用尺寸减去窗口尺寸）的百分比记住上下左右的相对位置，重启后也会恢复；窗口大小也会记住，可在「设置 → 外观 → 窗口大小」中重置。打开设置时，笔记窗口保持可见，可以实时预览修改。

点击工具栏图钉、按 `⌘⇧T`，或在命令面板搜索 `pin window`，可循环切换普通、保持打开和置顶。后两种状态下，按 `Esc` 或切换应用时窗口保持打开；置顶还会让笔记浮在其他窗口上方。按 `⌘W` 可收起。

在 **设置 → 外观** 可以选择编辑器字体和字号。

翻页时，笔记内容会横向滑动。应用运行期间，每条笔记会保留光标和滚动位置。正文边缘的小箭头提示还有内容在上方或下方。

## 键盘操作

点击页码或按 `⌘⇧F` 从当前笔记开始浏览。拖动任意一行调整顺序，或用列表下方的按钮前移、后移当前笔记。输入关键词后，清空搜索框即可继续排序。

点击 **…** 可以打开帮助或删除笔记。按住 `⌘D` 只删除一篇，松开再按可继续删除。保存失败时，点击底栏报错可查看详情。

在「设置 → 外观」可单独开启「正文使用系统字体」「专注模式」和「显示附件名称」。三个选项默认关闭。切换正文字体后，代码沿用编辑器字体。

按 `⌘B`、`⌘I` 和 `⌘⇧X` 切换粗体、斜体和删除线，按 `⌘⇧7` 和 `⌘⇧8` 切换有序和无序列表。可在命令面板选择标题级别或切换引用。

按 `⌘⇧P`，搜索「新建」或「排序」即可找到这四项操作。移动笔记后可以继续编辑当前这篇，重启后也会保留笔记顺序和选中的笔记。

- `⌘N`：在末尾新建笔记。
- `⌘⇧N`：在开头新建笔记。
- `⌘⌥[` / `⌘⌥]`：将当前笔记前移 / 后移一位。
- `⌘[` / `⌘]`：上一条 / 下一条笔记。
- `⌘⇧[` / `⌘⇧]`：第一条 / 最后一条笔记。
- `⌘1`–`⌘9`：跳到第 1–9 条笔记。
- `⌘D`：直接删除当前笔记；12 秒内按 `⌘U` 从最近删除的笔记依次恢复，也可在设置中的回收站恢复。
- `⌘⇧D`：删除光标所在的功能块及其内容，可以撤销。
- `⌘K`：打开当前功能块的类型切换菜单，包括代码块。
- `⌘⇧L`：在代码功能块中打开语言菜单。
- `⌘O` / `⌘⇧O`：在当前正文行或功能块下方 / 上方新建可编辑的普通文本行。
- `⌘/`：切换当前或选中行的注释。普通笔记使用 `//`；代码块使用对应语言的注释语法，未知语言的代码块使用 `//`。
- `⌘↩` 切换当前清单项或 Markdown 任务的完成状态。
- `⌘+` / `⌘-` 将编辑器字号调大 / 调小 1 pt。命令面板也可搜索「加大字号」或「缩小字号」。
- `⌘⇧F`：搜索全部当前笔记。
- `⌘⇧P`：打开命令面板，搜索笔记操作和设置。
- `⌘⇧B` 打开文本脚本面板。
- `⌘⇧R` 重新运行上次的脚本。
- `⌘W`：收起笔记窗口。
- `Esc`：Vim 模式下先退出插入、可视、搜索或待完成命令。图钉关闭时，回到 Normal 后默认连按两次收起窗口。在「设置 → 编辑」关闭「连按两次 Esc 收起窗口」后，按一次即可。

Vim 模式默认开启，可在「设置 → 编辑」关闭。关闭后可直接输入。图钉关闭时，`Esc` 收起窗口。使用 `⌘Z` / `⌘⇧Z` 撤销和重做。

「设置 → 编辑」中的「Vim 剪贴板与系统同步」默认关闭。开启后，`yy` 和 `dd` 会把文本写入系统剪贴板，`p` 和 `P` 会粘贴最新的文本，包括在其他应用中复制的内容。关闭同步时，可用 `"+yy`、`"+dd` 或 `"+p` 单次访问系统剪贴板。

编辑器使用 CodeMirror 和 `@replit/codemirror-vim` 提供 Vim 模拟；它不是 Neovim，也不会读取 vimrc。每条笔记的撤销历史在运行期间保留，退出后不保留。普通模式临时切换到当前的英文键盘布局，插入模式恢复原输入法；隐藏或失焦时也会恢复，避免中文输入法吞掉 Vim 命令。拼音候选未上屏时，Esc 先取消候选，再退出插入模式。完整 Vim 命令及其他第三方输入法仍需进一步验证。

笔记默认分别保存为 `~/Documents/Inkflit/notes/` 中的 UTF-8 Markdown 文件，`index.json` 保存顺序和选中状态，功能块保留 Inkflit 标记。设置中可选择保存位置、设置每篇笔记的备份版本数（关闭、指定数量或无限保留），并恢复历史版本、回收站笔记或重建损坏的索引。编辑时每篇笔记最多每五分钟保存一次旧版本；调整数量不会立即删除已有版本，新版本产生时才按上限清理。有正文或附件的笔记删除后保存在 `trash/`，恢复会新建笔记并保留原文件。更换位置会复制整个存储目录并保留原目录。Inkflit 不提供云同步，请定期将整个存储目录备份到其他位置。 连续输入停止约 0.5 秒后保存，持续输入时通常最多约 2 秒保存一次；切换笔记、收起窗口、更改保存位置或退出应用会立即保存。如果修改和恢复副本都无法保存，应用会保持打开。应用异常崩溃时可能丢失尚未保存的最近修改。

重新打开窗口可加载外部改动。不同笔记上的修改可以合并保存。如果仍有冲突，本地草稿会留在编辑器中。退出时，Inkflit 会保留磁盘上的笔记，把草稿另存为 `inkflit-save-conflict-*.json`，下次启动时会显示恢复文件的位置。

重建索引时如果保存失败，Inkflit 会将本地草稿另存为笔记目录下的 `inkflit-save-conflict-*.json`，再从磁盘重新加载 Markdown 文件。核对两份内容前，请保留恢复副本。

加密笔记的 `.md` 文件保存密文。换 Mac 时，复制整个存储目录即可携带附件和历史版本，并用原密码解锁。

在「设置 → 数据」或命令面板中打开恢复窗口，搜索并预览回收站和历史版本后可恢复为新笔记。没有附件的空白笔记不进入回收站，12 秒内仍可按 `⌘U` 恢复。

构建默认使用本机临时签名；设置 `INKFLIT_CODESIGN_IDENTITY` 可以指定可用的 Apple 开发者证书。当前未公证。默认全局快捷键已通过真实键盘的隐藏和跨应用唤起测试；同一独占快捷键的冲突提示也已通过隔离实例测试。

命令面板按每条命令最后一次执行的先后排序，最近执行的排在最前。支持按名称或关键词搜索，用 ↑ / ↓ 选择，回车执行，Esc 关闭。面板包含笔记操作，以及 Vim、缩进和语言设置。复制、删除和 Esc 提示统一显示在右下角，底色随主题变化。每条删除提示保留 12 秒。按 `⌘U` 恢复最近删除的笔记，也可以点击对应提示中的「恢复」。

在命令面板输入 `format note`，可以格式化当前笔记中受支持的代码块、数学表达式和环境变量。环境变量统一为 `KEY=value`。完整关键词表见 **设置 → 关于 → 打开使用帮助 → 指令关键词**。

在命令面板（⌘⇧P）选择**加密笔记**并确认密码，即可保护当前存储目录中的正文、导入的附件和历史版本。在锁定页输入密码即可编辑。翻页时会保留已解锁的笔记。收起笔记窗口或将焦点切到其他窗口时，所有笔记都会重新锁定，钉住的窗口也一样。点击翻页旁的开锁图标可单独锁定当前笔记。选择**解除笔记加密**并再次输入密码，可将正文和附件恢复为普通存储。密码遗失后无法重置。

## 功能块

在 Vim 插入模式或关闭 Vim 后，在空行输入 `/` 打开功能菜单，可以继续输入名称筛选，用方向键和回车选择，也可以鼠标点击。支持清单、计算、求和、平均值、计数和代码。每个块只处理自己的内容，同一条笔记可以有多个块。点击块头的类型名称可以修改类型、转为普通文本或删除整个块；这些操作可以撤销。跨块复制只包含可见正文，跨块删除保留块边界。

在功能块末行按回车会在块内新增一行。按 `⌘O` 可在块下方插入空行，再输入 `/` 添加下一个块。代码块在块头选择语言；普通 Markdown 代码围栏仍支持语言高亮。

- `list`：逐行显示复选框；点击或在行末输入 `/x` 切换。勾选结果保存为 Markdown `[x]`。按 `Tab` / `Shift-Tab` 缩进 / 减少缩进，每级两个空格。第一条事项保持根级，事项最多比前一条深一级，调整父事项时子事项一起移动。
- `math`：在表达式末尾输入 `=`，支持基本运算、百分比、常见数学函数、单位换算和变量（例如 `price: 80`）。变量定义及后续算式中的引用会高亮。结果仅显示，不写入正文；各块变量互不影响。大写三字母货币代码可换算，例如 `10 USD to CNY =`。
  - 算式的各个部分按代码配色分别着色。
  - 变量名可以用中文等任何文字，例如 `单价: 80`。
  - 单独写 `min` 表示分钟；支持 `mph` 和 `nmi`。
  - 输入 `@fn`、`@unit` 或 `@cur` 插入函数、单位或货币代码。
- `sum` / `avg`：提取并汇总块内数字，不计算算式或转换单位。例如 `2+3=` 会统计两个数字。`count` 显示非空项目、词和字符数。`//` 行不计入统计。
- **env** — 每行写 `KEY: value` 或 `KEY = value`。点击星号可查看值。网址和数据库连接串按协议、用户名、密码、主机、端口、路径和查询参数分色。路径、数值、布尔值、JSON 和变量引用按各自的语法高亮。查看密钥时，仍可通过颜色区分大小写字母、数字和符号。Vim 插入模式会自动显示当前行的值。普通模式下，隐藏的值受编辑保护。按 `dd` 删除整行，按 `J` 与下一行合并。合并后的值仍会隐藏，按 `u` 可撤销。行内按钮可复制键、值或原始整行。「复制值」会去掉完整包住值的一层单引号或双引号，引号内的字符原样复制。无选区时按 `⌘C` 可复制全部条目。未加密的笔记以明文保存这些值。
- `code`：选择语言后高亮。编辑时自动配对括号和引号，回车根据上下文缩进；在匹配的括号之间回车会创建缩进的中间行。`Tab` 插入缩进，`⇧Tab` 减少缩进，可在设置中选择 2 个空格、4 个空格或 Tab。光标在代码块内且没有选中文本时，`⌘C` 复制块内代码（不含边界标记）；选中文本时照常复制选区。保留原始缩进。 按 `⌘⇧L` 可按语言名或简称搜索。选择 Markdown 可高亮标题、列表、强调、链接和行内代码。

功能块保存在笔记正文中，使用 Inkflit 自有的文本标记（例如 `:::inkflit math` 与 `:::end`），编辑器显示为块头与边界，而不是代码围栏。旧版本的功能围栏和首行关键词仍可读取；首行写 `list`、`math`、`sum`、`avg`、`count`、`env` 或 `code`（可带语言，例如 `code js`）时，该类型是笔记的默认模式。命令面板和 MCP 都按已闭合块的类型格式化，环境变量笔记中的代码、数学和环境变量块也适用。整篇代码笔记的正文都按代码处理。货币汇率由 [Frankfurter](https://frankfurter.dev/) 提供，按服务返回日期显示；请求只获取公开汇率，不上传笔记。离线或服务不可用时不显示伪造汇率。

## 文本脚本与多选区

选中文字后按 `⌘⇧B`，从 27 个内置脚本中选择一个，试试格式化 JSON、去除重复行或将 CSV 转为 JSON。没有选中文字时，脚本会对整篇笔记运行一次。

按住 ⌘ 点击可添加光标，按住 ⌥ 拖动可按列框选。你可以在多个位置同时输入，也可以分别处理每个选区。按 `⌘Z` 或在 Vim 普通模式下按 `u`，即可一次撤销整组修改。

在「设置 → 片段与脚本 → 文本脚本」中管理脚本。自定义脚本使用 Boop API v1，保存在笔记目录下的 `scripts/` 文件夹里。请只运行可信脚本。即使只选中一个词，脚本也能通过 `state.fullText` 读取整篇笔记。

## 片段

输入 `@` 加一个词插入常用值。回车插入第一种格式，↑ / ↓ 选择其他格式。

- **内置词：**`@date`、`@time`、`@now`、`@year`、`@month`、`@day`、`@week`、`@timestamp`、`@uuid`、`@ip`、`@mac`、`@host`。
- **计算块里：**`@fn`（函数）、`@unit`（单位）、`@cur`（货币代码，附当日汇率）、`@const`（数学和科学常量）。输入 `@pi` 或 `@speedoflight` 可以直接查找常量。
- **自定义：**在「设置 → 片段与脚本 → 片段 (@)」添加。同一触发词的几行组成一组。保存在笔记文件夹的 `snippets.json`。
- 在 **设置 → 片段与脚本 → 片段 (@) → 片段开关** 可以按组或逐项启停片段。
- **占位符：**`{date}`、`{date#2}`、`{ipv4}` 这样的别名，`{{` 表示字面的 `{`。
- **光标位置：**`{cursor}` 和 `{cursor:姓名}`。`Tab` / `Shift-Tab` 在位置间跳转，`Esc` 结束跳转；正在填的位置会突出显示。

代码里、或紧跟在字母后面时不弹出片段。公网 IP 只在显示或插入时向 ipify 查询。

## 图片与附件

按 `⌘V` 粘贴剪贴板中的图片，也可从 Finder 拖入图片，按竖线的位置放置。输入 `@` 后选择「添加附件…」（`@attach`），可以选择图片或任意普通文件。正文里每个附件用一个图标表示，Vim 光标把它当作一个字符，笔记保留原始 Markdown 引用。点工具栏的回形针或按 `⌘⇧A` 可按文件名查看当前笔记的附件。按 `⌘⌥A` 添加文件，按 `⌘⇧↩` 打开光标处的附件。新文件按笔记保存在 `attachments/<笔记目录名>/`。删除笔记时，其附件文件夹随正文进入 Inkflit 回收站。通过撤销或设置恢复笔记时，附件也会恢复。鼠标悬停在图片图标上会显示缩略图。点击图标会在纯色背景上完整预览。用 `+`、`−` 缩放，放大后可拖动，按 `0` 恢复适屏，按 `Esc` 关闭。点击其他文件会在 Finder 中定位。

## 搜索与自动化

点击顶部搜索按钮、按 `⌘⇧F`，或从菜单栏选择“搜索笔记”，可搜索全部当前笔记；方向键选择，回车打开，Esc 关闭。搜索不包含备份和回收站。

打开 **设置 → MCP** 可查看可用工具，并复制适用于当前安装位置的 stdio 连接配置。以安装在「应用程序」目录下的 Inkflit 为例，Codex 可运行以下命令。

```sh
codex mcp add inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp
```

配置后重启 MCP 客户端。可用工具为 `list_notes`、`search_notes`、`get_note`、`get_current_note`、`analyze_note`、`preview_note_format`、`apply_note_format`、`create_note`、`append_note`、`replace_note` 和 `delete_note`。通过 `index`（从 1 开始，与页面编号一致）或稳定的 `id` 指定笔记；新增、删除后编号会变化。追加和覆盖不指定目标时会新建；追加时需要的话自动补换行。删除进入回收站。所有请求经运行中的应用执行保存和备份；应用未运行时服务会尝试启动它。

`list_notes` 支持 `limit`（1–100）、`cursor` 和 `include_content`。用 `{"limit":20,"include_content":false}` 分页获取基本信息和首行摘要，再带上返回的 `next_cursor` 及同样的选项继续读取，直到游标为 `null`。省略所有选项时仍返回全部笔记正文。

`get_current_note` 读取当前选中的笔记。`analyze_note` 按 `id` 或 `index` 返回数学、清单、求和、平均值和计数的结构化结果。货币换算使用应用缓存的汇率。

`preview_note_format` 按笔记 `id` 生成格式化预览。有改动时返回统一格式的 `diff` 和 `preview_id`。查看差异后，把同一个 `id` 和 `preview_id` 传给 `apply_note_format`。如果正文已变化，需要重新预览。差异预览会显示环境变量的分隔符变化，并隐藏变量值。

其他 MCP 客户端可使用 `{"mcpServers":{"inkflit":{"command":"/Applications/Inkflit.app/Contents/MacOS/Inkflit","args":["--mcp"]}}}`。单次写入内容最多 1,000,000 个 UTF-16 代码单元。

新建笔记时，`create_note` 的可选 `position` 可设为 `"first"`、`"last"` 或从 1 开始的插入序号（最大为当前笔记数加 1）；默认 `"last"`。例如 `{"content":"我的笔记","position":"first"}` 在最前面新建。URL 新建也支持 `position=first` 或数字位置。

Claude Code 可运行 `claude mcp add --transport stdio --scope user inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp`。在 Namo 的连接设置中添加本地 MCP，填写相同的可执行文件及参数 `["--mcp"]`，保存后测试。Namo 和 Inkflit 需在同一台 Mac 以同一用户运行；所有获准对话的成员都能调用这些工具。

应用也注册了 `inkflit://note/<action>`，操作包括 `list`、`get`、`search`、`create`、`append`、`replace`、`delete`。按需提供经过 URL 编码的 `index` 或 `id`、`content`、`query` 参数，例如：

```sh
open 'inkflit://note/append?index=2&content=Remember%20milk'
open 'inkflit://note/search?query=milk'
open 'inkflit://note/get?index=1'
```

追加和覆盖不指定目标时新建，读取和删除必须指定目标。未指定回调时，读取会打开笔记，列表和搜索会打开搜索界面。可选 `x-success` / `x-error` 参数接受 URL 编码的自定义 scheme 回调地址，回调的 `result` 参数包含 JSON；不接受 HTTP、HTTPS、file 或 Inkflit 回调，JSON 最大 48 KB。scheme 写入和删除会立即执行，只应打开可信链接。

使用 `inkflit://note/open?id=…`（或 `?index=2`）直接打开笔记。`inkflit://settings/appearance` 和 `inkflit://settings/snippets` 分别打开外观和片段设置。
