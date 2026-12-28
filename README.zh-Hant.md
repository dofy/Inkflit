<p align="center"><img src="Design/inkflit-icon.png" alt="Inkflit icon" width="120" /></p>

<h1 align="center">Inkflit</h1>

<p align="center"><strong>為值得記下的想法留一點空間。</strong><br />Markdown · Vim · Local-first · macOS</p>

<p align="center"><a href="README.md">English</a> · <a href="README.zh-Hans.md">简体中文</a> · 繁體中文 · <a href="README.ja.md">日本語</a><br />
<a href="https://inkflit.phpz.org/zh-Hant/">官網</a> · <a href="https://github.com/dofy/Inkflit">GitHub</a> · <a href="https://github.com/dofy/Inkflit/issues">Issues</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/Mac-Apple%20Silicon-536b83?style=flat-square" alt="Mac: Apple Silicon" />
  <img src="https://img.shields.io/badge/macOS-13%2B-3e586c?style=flat-square" alt="macOS 13 or later" />
  <img src="https://img.shields.io/badge/notes-local--first-69816b?style=flat-square" alt="Local-first notes" />
  <img src="https://img.shields.io/badge/editor-Markdown%20%2B%20Vim-9c6f50?style=flat-square" alt="Markdown and Vim editor" />
  <img src="https://img.shields.io/badge/languages-4-6d6984?style=flat-square" alt="Four interface languages" />
</p>

Inkflit 是本地優先的 macOS 浮動筆記，支援多則筆記、Markdown、Vim 編輯、程式碼突顯、功能區塊與自動儲存。 首次啟動時，Inkflit 會依系統語言建立一篇歡迎筆記。在「設定 → 關於」點擊「重新產生引導筆記」，會依目前應用程式語言把全部七篇引導筆記放在已有筆記之前，並開啟歡迎頁。

<p align="center"><img src="docs/images/editor.png" alt="GitHub Light Default 主題下的書店清單和 JavaScript 程式碼" width="480" /></p>

<p align="center"><img src="docs/images/settings.png" alt="外觀設定中的十二種配色主題，目前選取 Rosé Pine Dawn" width="560" /></p>

設定以側欄分類，支援返回和前進。設定仍開啟時，觸發收起筆記的 Esc 操作會讓設定在筆記所在螢幕顯示到前景。


## 建置與執行

需要 macOS 13 以上、Xcode Command Line Tools、Node.js 與 npm。

```sh
npm ci
npm run build
open build/Inkflit.app
```

`npm run test:storage` 檢查儲存復原；`npm run test:recovery` 使用獨立原生應用程式驗證復原提示和重新啟動。

執行 `./scripts/install.sh` 可安裝到 `~/Applications/Inkflit.app`，也可傳入其他絕對 `.app` 路徑。腳本拒絕覆寫既有應用程式。

首次執行前先用 `npx playwright-core install chromium-headless-shell` 安裝瀏覽器。`npm test` 依序執行 Node 與無頭瀏覽器測試，`npm run test:headless` 可單獨驗證頁面。詳見[測試準備與涵蓋範圍](docs/native-assertions.md)。

`npm run test:node` 測試編輯邏輯；`npm run test:native` 使用獨立筆記測試原生視窗、程式碼編輯與 Vim 復原。預設使用臨時簽章，可透過 `INKFLIT_CODESIGN_IDENTITY` 指定 Apple 開發者憑證；目前未經公證。

應用程式常駐選單列，按 `Control + Option + Space` 開啟筆記。右下角的按鍵標示會顯示目前的全域快速鍵。圖釘關閉時，再按一次或切換至其他應用程式即可收起視窗。拖曳視窗頂部或工具列中央空白處可移動視窗。預設寬高比為 2:3，可自由調整大小。選單列或 `⌘,` 可開啟設定，調整快捷鍵、登入時啟動、儲存位置、字型與縮排。在「設定 → 外觀」選擇主題，或按 ⌘⇧P 開啟「配色主題」，也可直接搜尋主題名稱。使用 ↑ ↓ 或將滑鼠移到主題上，即可預覽便箋與程式碼的配色。按 Return 或點選主題儲存，按 Esc 取消預覽。語言預設跟隨系統，也可選英語、簡體中文、繁體中文或日語。設定內附離線使用說明。

預設使用 GitHub Light Default。

- **淺色**　GitHub Light Default · Rosé Pine Dawn · Ayu Light · Everforest Light · Catppuccin Latte
- **深色**　GitHub Dark Default · Gruvbox Dark · One Dark Pro · Everforest Dark · Dracula · Monokai · Night Owl

按住 ⌘ 點按筆記裡帶底線的網址即可開啟。Vim 普通模式下，用 `j`、`k` 在中英文等字元寬度不同的行之間移動時，游標會留在相同的螢幕欄位。

應用程式預設自動檢查更新。可在**設定 → 一般**中關閉，也可按**立即檢查…**。有新版本時，由你確認安裝。也可以在指令面板執行「檢查更新」。

喚起時，視窗會出現在滑鼠所在螢幕，並以視窗可移動範圍（螢幕可用尺寸減去視窗尺寸）的百分比記住上下左右的相對位置，重新啟動後也會還原；視窗大小也會記住，可在「設定 → 外觀 → 視窗大小」中重設。開啟設定時，筆記視窗會保持可見，可即時預覽變更。

點擊工具列圖釘、按 `⌘⇧T`，或在命令面板搜尋 `pin window`，可循環切換一般、保持開啟和置頂。後兩種狀態下，按 `Esc` 或切換應用程式時視窗會保持開啟。置頂會讓筆記浮在其他視窗上方。按 `⌘W` 可收起。

在 **設定 → 外觀** 可以選擇編輯器字型與大小。

翻頁時，筆記內容會橫向滑動。應用程式執行期間，每則筆記會保留游標和捲動位置。正文邊緣的小箭頭提示上方或下方還有內容。

## 快捷鍵

點擊頁碼或按 `⌘⇧F` 從目前的筆記開始瀏覽。拖曳任一列即可調整順序，或用清單下方的按鈕前移、後移目前的筆記。輸入關鍵字後，清空搜尋欄即可繼續排序。

點擊 **…** 可開啟使用說明或刪除筆記。按住 `⌘D` 只會刪除一篇，放開再按可繼續刪除。儲存失敗時，點擊狀態列的錯誤訊息可查看詳細資訊。

在「設定 → 外觀」可分別開啟「內文使用系統字體」「專注模式」和「顯示附件名稱」。三個選項預設關閉。切換內文字體後，程式碼沿用編輯器字體。

按 `⌘B`、`⌘I` 和 `⌘⇧X` 切換粗體、斜體和刪除線，按 `⌘⇧7` 和 `⌘⇧8` 切換編號清單和項目符號清單。可在命令面板選擇標題級別或切換引用區塊。

按 `⌘⇧P`，搜尋「新增」或「排序」即可找到這四項操作。移動筆記後可以繼續編輯目前這一則，重新啟動後也會保留筆記順序和選取的筆記。

| 快捷鍵 | 功能 |
| --- | --- |
| `⌘N` | 在最後新增筆記 |
| `⌘⇧N` | 在開頭新增筆記 |
| `⌘⌥[` / `⌘⌥]` | 將目前筆記往前 / 往後移一位 |
| `⌘[` / `⌘]` | 上一則／下一則筆記 |
| `⌘⇧[` / `⌘⇧]` | 第一則／最後一則筆記 |
| `⌘1`–`⌘9` | 跳到第 1–9 則筆記 |
| `⌘D` | 直接刪除筆記；12 秒內按 `⌘U` 由最近刪除的筆記依序復原，也可從設定的回收站還原 |
| `⌘⇧D` | 刪除目前功能區塊；可復原 |
| `⌘K` | 切換目前區塊類型 |
| `⌘⇧L` | 選擇程式碼區塊語言 |
| `⌘O` / `⌘⇧O` | 在目前正文行或功能區塊下方／上方新增可編輯的文字行 |
| `⌘/` | 切換目前或選取行的註解 |
| `⌘↩` | 切換目前清單項目或 Markdown 待辦的完成狀態 |
| `⌘+` / `⌘-` | 將編輯器字型放大 / 縮小 1 pt。也可在命令面板搜尋「放大字型」或「縮小字型」。 |
| `⌘⇧F` | 搜尋所有目前筆記 |
| `⌘⇧P` | 開啟命令面板，搜尋筆記操作與設定 |
| `⌘⇧B` | 開啟文字腳本面板 |
| `⌘⇧R` | 再次執行上次的腳本 |
| `⌘W` | 收起筆記視窗 |
| `Esc` | 先回到 Vim 一般模式。圖釘關閉時，一般模式下預設連按兩次收起視窗。可在「設定 → 編輯」關閉「連按兩次 Esc 收起視窗」，改用單次按鍵。 |

Vim 模式預設開啟，可在「設定 → 編輯」關閉。關閉後可直接輸入。圖釘關閉時，`Esc` 收起視窗。使用 `⌘Z` / `⌘⇧Z` 復原和重做。

「設定 → 編輯」中的「Vim 剪貼簿與系統同步」預設關閉。開啟後，`yy` 和 `dd` 會將文字寫入系統剪貼簿，`p` 和 `P` 會貼上最新的文字，包括從其他 App 複製的內容。關閉同步時，可用 `"+yy`、`"+dd` 或 `"+p` 單次存取系統剪貼簿。

Vim 由 CodeMirror 和 `@replit/codemirror-vim` 提供，並非 Neovim，也不讀取 vimrc。每則筆記的復原歷史僅在執行期間保留。普通模式會暫時切換英文鍵盤，插入模式或視窗失焦時恢復原輸入法；輸入法候選未確認時，Esc 先取消候選。

命令面板依每項命令最後一次執行的先後排序，最近執行的排在最前。支援按名稱或關鍵字搜尋，用 ↑ / ↓ 選擇、Return 執行、Esc 關閉。面板包含筆記操作，以及 Vim、縮排和語言設定。複製、刪除和 Esc 提示統一顯示在右下角，底色隨主題變化。每則刪除提示保留 12 秒。按 `⌘U` 復原最近刪除的筆記，也可以點選對應提示中的「復原」。

在命令面板輸入 `format note`，可以格式化目前筆記中支援的程式碼區塊、數學算式和環境變數。環境變數統一為 `KEY=value`。在 **設定 → 關於 → 開啟使用說明 → 指令關鍵詞** 提供完整對照表。

在命令面板（⌘⇧P）選擇**加密筆記**並確認密碼，即可保護目前儲存位置的內文、匯入的附件與歷史版本。在鎖定頁輸入密碼即可編輯。翻頁時會保留已解鎖的筆記。收起筆記視窗或將焦點切到其他視窗時，所有筆記都會重新鎖定，釘選的視窗也一樣。按一下翻頁旁的開鎖圖示可單獨鎖定目前的筆記。選擇**解除筆記加密**並再次輸入密碼，即可恢復一般儲存。遺失密碼後無法重設。

## 功能區塊

在 Vim 插入模式或關閉 Vim 後，於空行輸入 `/`，以方向鍵、Return 或滑鼠選擇。每則筆記可包含多個獨立區塊；點擊區塊標題或按 `⌘K` 可切換類型、轉為純文字或刪除，這些操作可以復原。在功能區塊末行按 Return 會在區塊內新增一行。按 `⌘O` 可在區塊下方插入空行。

- **list**：點擊或在行末輸入 `/x` 勾選，結果儲存為 Markdown `[x]`。按 `Tab` / `Shift-Tab` 縮排 / 減少縮排，每級兩個空格。第一項保持根層級，項目最多比前一項深一級，調整父項目時子項目一起移動。
- **math**：算式以 `=` 結尾，支援運算、百分比、函數、單位換算與區塊內變數，例如 `price: 80`。變數定義與後續算式中的引用會突顯。貨幣換算使用大寫代碼，例如 `10 USD to CNY =`。
  - 算式的各個部分依程式碼配色分別著色。
  - 變數名稱可以用中文等任何文字，例如 `單價: 80`。
  - 單獨寫 `min` 表示分鐘；支援 `mph` 和 `nmi`。
  - 輸入 `@fn`、`@unit` 或 `@cur` 插入函式、單位或貨幣代碼。
- **sum / avg / count**：擷取數字加總或平均，不計算算式或換算單位（例如 `2+3=` 包含兩個數字）；也可統計非空項目、詞與字元；忽略 `//` 註解行。
- **env** — 每行輸入 `KEY: value` 或 `KEY = value`。點一下星號即可查看值。網址和資料庫連線字串依協定、使用者名稱、密碼、主機、連接埠、路徑和查詢參數分色。路徑、數值、布林值、JSON 和變數參照依各自的語法醒目顯示。檢視金鑰時，仍可透過顏色區分大小寫字母、數字和符號。Vim 插入模式會自動顯示目前行的值。一般模式下，隱藏的值受到編輯保護。按 `dd` 刪除整行，按 `J` 與下一行合併。合併後的值仍會隱藏，按 `u` 可復原。行內按鈕可複製鍵、值或原始整行。「複製值」會移除完整包住值的一層單引號或雙引號，並原樣複製引號內的字元。沒有選取文字時，按 `⌘C` 可複製所有項目。未加密的筆記會以明文儲存這些值。
- **code**：選擇語言突顯程式碼。可選 2 空格、4 空格或 Tab 縮排。括號與引號自動配對，Return 自動縮排，Tab 縮排、Shift-Tab 減少縮排。無選區時 `⌘C` 複製區塊內容。 按 `⌘⇧L` 可依語言名稱或別名搜尋。選擇 Markdown 可突顯標題、清單、強調、連結和行內程式碼。

區塊以 `:::inkflit math`、`:::end` 等 Inkflit 標記儲存在正文，不是程式碼圍欄；舊格式仍可讀取；第一行寫 `list`、`math`、`sum`、`avg`、`count`、`env` 或 `code`（可帶語言，例如 `code js`）時，該類型是筆記的預設模式。命令面板和 MCP 都會依已閉合區塊的類型格式化，環境變數筆記中的程式碼、數學和環境變數區塊也適用。整篇程式碼筆記的內文都以程式碼處理。匯率由 [Frankfurter](https://frankfurter.dev/) 提供，只取得公開匯率，不上傳筆記；服務無法使用時不會虛構匯率。


## 文字腳本與多重選取

選取文字後按 `⌘⇧B`，從 27 個內建腳本中挑選一個，試試格式化 JSON、移除重複行或將 CSV 轉為 JSON。未選取文字時，腳本會對整篇筆記執行一次。

按住 ⌘ 點按可加入游標，按住 ⌥ 拖曳可選取矩形區域。你可以在多處同時輸入，也可以分別處理每個選取範圍。按 `⌘Z` 或在 Vim 一般模式下按 `u`，即可一次還原整組修改。

在「設定 → 片段與腳本 → 文字腳本」管理腳本。自訂腳本使用 Boop API v1，存放在筆記目錄下的 `scripts/` 資料夾。請只執行信任的腳本。即使只選取一個字，腳本仍可透過 `state.fullText` 讀取整篇筆記。

## 片段

輸入 `@` 加一個詞插入常用值。Return 插入第一種格式，↑／↓ 選擇其他格式。

- **內建詞：**`@date`、`@time`、`@now`、`@year`、`@month`、`@day`、`@week`、`@timestamp`、`@uuid`、`@ip`、`@mac`、`@host`。
- **計算區塊中：**`@fn`（函式）、`@unit`（單位）、`@cur`（貨幣代碼，附當日匯率）、`@const`（數學和科學常數）。輸入 `@pi` 或 `@speedoflight` 即可直接查找常數。
- **自訂：**在「設定 → 片段與腳本 → 片段 (@)」新增。同一觸發詞的幾行組成一組。儲存在筆記資料夾的 `snippets.json`。
- 在 **設定 → 片段與腳本 → 片段 (@) → 片段開關** 可以依群組或逐項啟停片段。
- **預留位置：**`{date}`、`{date#2}`、`{ipv4}` 這樣的別名，`{{` 表示字面的 `{`。
- **游標位置：**`{cursor}` 和 `{cursor:姓名}`。`Tab`／`Shift-Tab` 在位置間跳轉，`Esc` 結束跳轉；正在填的位置會突出顯示。

程式碼裡、或緊接在字母後面時不彈出片段。公用 IP 只在顯示或插入時向 ipify 查詢。

## 筆記與儲存

筆記預設分別儲存在 `~/Documents/Inkflit/notes/` 的 UTF-8 Markdown 檔案中，`index.json` 記錄順序與選取狀態。設定可指定位置、備份版本數（關閉、指定數量或無限保留），並還原歷史版本或回收站筆記，以及重建損壞的索引。編輯時每則筆記最多每五分鐘備份一次舊版本；調整數量不會立即刪除既有版本，而是在新版本建立時套用上限。有正文或附件的筆記刪除後保留在 `trash/`，還原會建立新筆記並保留原檔。變更位置會複製整個儲存目錄並保留原檔。Inkflit 不提供雲端同步，請定期將整個目錄備份到其他位置。 連續輸入停止約 0.5 秒後儲存，持續輸入時通常最多約 2 秒儲存一次；切換筆記、收起視窗、更改儲存位置或退出應用程式會立即儲存。如果修改和復原副本都無法儲存，應用程式會保持開啟。應用程式異常崩潰時可能遺失尚未儲存的最近修改。

重新開啟視窗可載入外部變更。不同筆記的修改可合併儲存。若仍有衝突，本機草稿會留在編輯器中。結束時，Inkflit 會保留磁碟上的筆記，將草稿另存為 `inkflit-save-conflict-*.json`，下次啟動時會顯示復原檔案的位置。

重建索引時若儲存失敗，Inkflit 會將本機草稿另存為筆記資料夾中的 `inkflit-save-conflict-*.json`，再從磁碟重新載入 Markdown 檔案。核對兩份內容前，請保留復原副本。

加密筆記的 `.md` 檔案儲存密文。換 Mac 時，複製整個儲存資料夾即可一併帶走附件與歷史版本，再用原密碼解鎖。

在「設定 → 資料」或指令面板開啟還原視窗，搜尋並預覽回收站和歷史版本後可還原為新筆記。沒有附件的空白筆記不會進入回收站，12 秒內仍可按 `⌘U` 復原。

Markdown 核取方塊（`[ ]`、`[x]`、`- [ ]`）可在編輯器點擊，原始內容仍為 Markdown。行首 `//` 為註解；標明語言的 Markdown 程式碼圍欄會突顯語法。

## 圖片與附件

按 `⌘V` 貼上剪貼簿中的圖片，也可以從 Finder 拖入圖片，依直線的標記放置。輸入 `@` 後選擇「加入附件…」（`@attach`），即可選擇圖片或任意一般檔案。編輯器用一個圖示表示每個附件，Vim 游標將它視為一個字元，筆記保留原始 Markdown 引用。點工具列的迴紋針或按 `⌘⇧A`，可依檔名查看目前筆記的附件。按 `⌘⌥A` 加入檔案，按 `⌘⇧↩` 開啟游標處的附件。新檔案按筆記儲存在 `attachments/<筆記資料夾名稱>/`。刪除筆記時，附件資料夾會隨正文移至 Inkflit 回收站，復原或從設定還原時會一併取回。將滑鼠停在圖片圖示上可顯示縮圖。點擊圖示會在純色背景上完整預覽。用 `+`、`−` 縮放，放大後可拖動，按 `0` 恢復適合視窗，按 `Esc` 關閉。點擊其他檔案會在 Finder 中顯示。

## 搜尋與自動化

點擊頂部搜尋按鈕、按 `⌘⇧F` 或從選單列選擇「搜尋筆記」，可搜尋所有目前筆記；方向鍵選擇，Return 開啟，Esc 關閉。搜尋不包含備份及回收站。

開啟 **設定 → MCP** 可查看可用工具，並複製適用於目前安裝位置的 stdio 連線設定。以安裝在「應用程式」目錄下的 Inkflit 為例，Codex 可執行以下指令。

```sh
codex mcp add inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp
```

設定後重新啟動 MCP 用戶端。工具包括 `list_notes`、`search_notes`、`get_note`、`get_current_note`、`analyze_note`、`preview_note_format`、`apply_note_format`、`create_note`、`append_note`、`replace_note` 和 `delete_note`。使用從 1 開始、與畫面一致的 `index` 或穩定的 `id` 指定筆記；增刪筆記後編號會變化。追加及覆寫未指定目標時會新增筆記，追加時會按需要加入換行；刪除進入回收站。操作經由應用程式儲存並備份，必要時服務會啟動 Inkflit。

`list_notes` 支援 `limit`（1–100）、`cursor` 和 `include_content`。用 `{"limit":20,"include_content":false}` 分頁取得基本資料和首行摘要，再帶上傳回的 `next_cursor` 和原有選項繼續讀取，直到游標為 `null`。省略所有選項時仍會傳回所有筆記全文。

`get_current_note` 讀取目前選取的筆記。`analyze_note` 依 `id` 或 `index` 傳回數學、清單、加總、平均值與計數的結構化結果。貨幣換算使用應用程式快取的匯率。

`preview_note_format` 依筆記的 `id` 產生格式化預覽。有變更時會傳回統一格式的 `diff` 和 `preview_id`。檢視差異後，把同一個 `id` 和 `preview_id` 傳給 `apply_note_format`。若正文已變更，需要重新預覽。差異預覽會顯示環境變數的分隔符變更，並隱藏變數值。

其他 MCP 用戶端可使用 `{"mcpServers":{"inkflit":{"command":"/Applications/Inkflit.app/Contents/MacOS/Inkflit","args":["--mcp"]}}}`。每次寫入最多 1,000,000 個 UTF-16 程式碼單元。

新增筆記時，`create_note` 的選用 `position` 可設為 `"first"`、`"last"` 或從 1 開始的插入位置（最大為目前筆記數加 1）；預設 `"last"`。例如 `{"content":"我的筆記","position":"first"}` 在最前面新增。URL 新增也支援 `position=first` 或數字位置。

Claude Code 可執行 `claude mcp add --transport stdio --scope user inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp`。在 Namo 的連線設定中新增本機 MCP，填入相同的執行檔與參數 `["--mcp"]`，儲存並測試。兩者須在同一台 Mac 以同一使用者執行；獲准對話的成員都能使用這些工具。

應用程式也支援 `inkflit://note/<action>`，操作為 `list`、`get`、`search`、`create`、`append`、`replace` 或 `delete`。依需求提供 URL 編碼的 `index` 或 `id`、`content`、`query`：

```sh
open 'inkflit://note/append?index=2&content=Remember%20milk'
open 'inkflit://note/search?query=milk'
open 'inkflit://note/get?index=1'
```

追加及覆寫未指定目標時會新增；讀取及刪除必須指定目標。沒有回呼時，讀取會開啟筆記，列表與搜尋會開啟搜尋畫面。選用的 `x-success` / `x-error` 可指定 URL 編碼的自訂 scheme 回呼，`result` 參數包含 JSON；不接受 HTTP、HTTPS、file 或 Inkflit 回呼，JSON 上限為 48 KB。scheme 寫入及刪除會立即執行，請只開啟可信連結。

用 `inkflit://note/open?id=…`（或 `?index=2`）直接開啟筆記。`inkflit://settings/appearance` 和 `inkflit://settings/snippets` 分別開啟外觀和片段設定。
