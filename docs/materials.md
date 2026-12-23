# 素材、授權與執行環境

## 隨專案提供

- 專案作者撰寫的程式碼、建置腳本與測試採 [MIT 授權](../LICENSE)。以下另外列出的元件與素材各有自己的適用範圍。
- [資源編解碼器](../tools/resource_codecs/)沿用原工具的 `archives.py` 和 `images.py`，來源提交為 `e39c16856dfc6a9d6dce7d4b23c3e8ea84e0d95a`。保留其[原 MIT 聲明](../tools/resource_codecs/LICENSE)。
- [Steam 素材讀取](../tools/steam_resources.py)及[文字索引](../tools/steam_text.py)參照同作者的 `daikoukai2-localization` 提交 `9155658` 中的 BIN 資料轉換、LZSS、CRC 和文字目錄格式。本專案自行解析 PE 資源表、檢查磁區與檔案配置、建立快取。建置和執行都不需要另一個 repo。
- [音訊工具](../tools/ym2203_render.cpp)使用 [ymfm 原始碼](https://github.com/aaronsgiles/ymfm/tree/7c14828549bcfc0fde5347aa32518eb25386d68b)。隨附 YM2203 所需原始碼與 [BSD 3-Clause 聲明](../third_party/ymfm/LICENSE)。隨附的 `tools/ym2203-render.exe` 也包含此元件。
- [港口設施背景](../art/rooms/)、[黃銅窗框](../src/ui/brass-frame.png)與[港口裝飾圖](../src/ui/harbor-engravings.png)為專案插畫，另行管理，未納入程式碼的 MIT 授權。設施背景以生成式繪圖製作，按區域與設施分成 78 張 WebP，由本機匯入資料決定使用哪一張。
- [日文介面](../src/ui/ja.json)供自製操作畫面使用。[空白範例](language-placeholder.json)只示範 JSON 結構。玩家使用自己的安裝資料在本機產生完整對照表。
- 港內選單的分類參照玩家自備的日文說明書第 18 至 21 頁，以及匯入後的 `MENU.DAT` 第 26、27 組。片頭與選角共用的十張圖卡來自本機 `OPGRAPH`，可用[個人 JSON](languages.md#片頭圖卡)覆蓋文字。專案不附原圖或圖卡譯文。
- README 的[日文](showcase/tavern-ja.webp)與[繁中](showcase/tavern-zh-TW.webp)示範用本專案的酒館背景、對話介面、AI 生成的虛構人物和自寫台詞製作。擷取時未載入原遊戲資料或玩家的譯稿。這組宣傳圖片不含在 Windows 玩家包內，與其他插畫一樣不適用於程式碼的 MIT 授權。

## 航海、交易與港內服務的規則來源

以下位置是日文版 `MAIN.EXE` 的檔案位移，供核對靜態分析。執行時由 Godot 處理規則。原始圖像、程式和玩家譯稿均留在本機。

- [船位與靠港](../src/voyage.gd)依 `0x3573E` 檢查 2×2 海格。`0x35AF9–0x35DE3` 以每格 60 單位累積航速與洋流，受阻時以相同船速依序嘗試順時針與逆時針各 45 度。`0x202CD` 檢查船身周圍 12 個位置，`0x2C008` 保留靠港時的座標與餘數。[船隊補給](../src/ship_stores.gd)依 `0x2BE63` 檢查每艘船的駕船人數，依 `0x2C025`、`0x1D926` 和 `0x1D382–0x1D60B` 於出港和海上換日分配食物與水。
- [近海選點](../src/sea_target.gd)依 `DS:ABB0` 第 9 個輸入區、`0x252B4` 和 `0x35584–0x35683`。按海上「航向」羅盤或數字 5，使用方向鍵、數字鍵盤 2、4、6、8 或點選海面。Enter／A 確定，Esc／B 或數字 0 取消。`0x1AA17` 與 `0x35F38` 決定 24 格視窗，`0x1968D`、`0x197F1` 處理游標。2×2 船身有 23×23 個起點。選點不需要副官。指定港口時依 `0x28447` 找可達泊位，抵達時依 `0x35A95` 詢問進港或下一個目的地。選點時切回平面顯示，海上時間暫停。
- [航路資料](../tools/fleet_routes.py)依 `0x1A7A6` 從 DATA1 第 5 項讀取第 4 項的有效筆數。日文版有 622 點，表尾另兩筆非零資料超過此範圍。[副官選路](../src/auto_course.gd)依 `0x27772–0x27E2B` 使用出港時的測量範圍，從終點回推，每次補滿四個欄位。[近岸航段](../src/fleet_course.gd)依 `0x27ECA–0x28885` 從目標往外尋路，保留方向、同成本順序與轉彎規則。[逐步轉向](../src/fleet_traffic.gd)依 `0x35793` 累積誤差。遠端航點及駛入近海的其他艦隊依 `0x28589–0x28616`、`0x1E5C6–0x1E744` 取乘積低 16 位元的有號值再除，保留太平洋長航段的轉向。
- [其他艦隊](../src/fleet_traffic.gd)依 `0x1EEDF`、`0x1F3E3–0x1F45E` 先判定是否接觸玩家，再於抵達記錄位置時更新追蹤點。遠處艦隊依 `0x1EF86`、`0x1EA32` 輪值，途中以四分之一機率更新。`0x1E6EC–0x1E7E5` 在抵達舊目標時重查，命令 4 的巡邏艦隊有十分之一機率返航。海上午夜依 `0x1F3A6` 更新停港艦隊，近處不再扣輪值等待時間。抽選沿用各艦隊的亂數狀態，未重現原版整體亂數呼叫順序。
- [艦隊交戰](../src/fleet_encounter.gd)依 `0x1EF9C–0x1EFDE` 先更新追蹤點，再依 `0x1E7FF` 處理返航和每四小時的護航改派。`0x1EEDF` 要求近海同格，`0x1EDCE` 則比對遠海的 24×24 海區。依 `0x1F5FF` 在時鐘前進後處理遠方艦隊，港內則依 `0x1F583` 使用本次經過時間的終點。夜間接觸停船，白天依 `0x1EB02` 先取雙方戰力，再從隊尾扣耐久。防守方每損失一艘船，扣除當時貨物和資金各五分之一。依 `0x1EAB4` 處理全滅後的提督去向。[交戰測試](../tests/test_fleet_encounter.gd)涵蓋日夜分界、逃離、巡邏、護航名額、戰利品上限、雙方全滅和存讀檔。
- [月底補船和任命](../src/fleet_replacements.gd)依 `0x1CE30` 呼叫 `0x1C643`、`0x1C737`、`0x1C82C`。三組預算共用第 0 國的收入，商船和軍艦按船數扣額，巡邏按艦隊扣額。服役中的艦隊只檢查第一格。`0x1C59C` 以 DATA1 第 10、11 組裝備新船。`0x1CCE2` 檢查停編艦隊是否已有四或五艘，再依 `0x1CB88` 選任提督或依 `0x1C90B` 產生人員，最後依 `0x1CAD6` 在首都整編，按本國收入給付資金。姓名組合以本機匯入的 `NAME.TBL` 索引識別，不靠譯名判斷。未含這組資料的舊快取仍可讀取，重新匯入自備的日文版後，才會在月底啟用補船。[補船測試](../tests/test_fleet_replacements.gd)涵蓋名額、重名、任命、捕獲、旗艦交換與存讀檔。
- 港內沿用沒有近海視窗的處理。`0x1E85C` 對視窗內巡邏船另有抽選，海上輪值在 `0x1EF86` 會先跳過近處艦隊。尚未確認港內何時保留這個視窗。
- [金額輸入](../src/ui/amount_pad.gd)參照 `0x0962A`、`DS:8B22`、`0x098C4–0x09D09`。乘除優先於加減，除數為零時保留被除數。比例條依上限的整數百分比取值。直接輸入、取消與手把焦點由原生介面提供。
- [銀行額度](../src/bank_account.gd)依 `0x2D43A–0x2D8EE` 辦理。持金須高於 1,000 才能存款。提款前持金最多 599,999,900，計算機可選全部存款，確認後持金超過 600,000,000 則拒絕。現金達 1,000,000 時借款只提示，信用先比對有號百位，再計入餘數。借還款為整百欠款時，櫃檯與月結使用不同的百位和餘數，讀檔保留此差異。
- [造船廠](../src/shipyard.gd)依 `0x30522–0x305CB` 以現有耐久上限與設計迴轉、推進值計算修理總差額，每點 20 金。[賣船](../src/shipyard_panel.gd)依 `0x16B50`、`0x2FB1D` 和 `0x305E3–0x306A6` 按編隊順序列船。依船況詢問旗艦、繼任船、捨棄貨物和遣散水手，最後確認報價。問句由玩家匯入的訊息 201、209–213 取得，途中取消不更換旗艦也不扣貨。
- [公會](../src/opening.gd)依 `0x31293–0x31309` 抽港口和情報員，不合條件時重抽。進店、[禮拜](../src/port.gd)和公會各自依 `0x1FAAE`、`0x31034` 和對應程序取用[事件亂數](../src/game_random.gd)。這只涵蓋已接上的呼叫點。
- [鯨魚事件](../src/sea_events.gd)依 `0x3524F` 將耐久減半，允許降至零。依 `0x1C5FD` 判定全艦隊狀態。風暴另依 `0x1E15D` 在失去旗艦時結束航行。

### 遊戲規則

「設定」預設「原版」。切到「現代化」才會在造船廠開放「大修」，每恢復一點耐久上限另收 60 金，並在港內和海上的系統選單提供「下一步」。遊戲規則與配樂分開記錄在本機設定檔，讀取舊存檔不會改掉偏好。兩種規則使用相同的操舵、船身、劇情條件和已確認的錯誤修正。

[航海手記](../src/story_hints.gd)依匯入的 SNR1 至 SNR6 主線章節、旗標和變數選擇線索。手記不觸發事件，也不試抽隨機結果。需要時可再展開地點與做法。相鄰海格只檢查船身能否放入，實際移動還要計入風、洋流和累積位移。日文與繁中新撰提示放在[獨立的 JSONL](../src/ui/extra.jsonl)，和原版訊息分開。[提示測試](../tests/test_story_hints.gd)核對章節、目的港、操作焦點與進度不變。

### 已知例外

- [近岸測試](../tests/test_coastal_sailing.gd)涵蓋三種副官無法通行的情況。最近點與港口在局部海圖確實不連通時才檢查下一個可達點。遠端航點投影落在陸地時才沿同一條邊找水格。原程序在 `0x35D2E` 有時將受阻的小數位移回報為成功，使副官反覆繞回同一格。只有不同操舵指令各自重現相同受阻狀態，才調用 `0x2887A` 的分段重試。手動航行維持原判定。
- 其他艦隊到達近海圖邊界時，依 `0x2880C` 比對實際航路點。若圖外的目標投影正好是船位，`0x28144–0x28153` 會回傳海圖左上角。開羅外海的原規則對照測試中，兩支艦隊直到第 90 天仍在同一處繞行。現版僅在投影等於船位時繼續朝真正的航路點操舵，沿用原來的船速、碰撞和輪值。
- [艦隊外交](../src/naval_diplomacy.gd)依 `0x1ED20–0x1EDC8` 將交戰國之間的關係降低 2 或 3，對海盜只調整國家那一側。原程序讀取的 `DS:C05A` 由 `0x3844B` 在停港派遣時寫入，可能仍是別國。防守提督的艦隊編號也可能已被 `0x1EACB` 清成 255。兩種模式都依交戰前的兩個艦隊編號取得國別，避免扣到第三國或讀到表外。
- [計算機測試](../tests/test_amount_pad.gd)涵蓋兩種錯誤。原程序在 `0x09C83` 可直接回傳前一個小計，確認時會遺漏尚未結算的數字。現版先算完整個算式再核對上限。`0x098E4` 的 32 位元乘積若溢位，現版限制在有號範圍內，避免繞回小額交易。填回金額後仍須在店面確認交易。
- 原程序按有號差額計價。若船況超過設計值，使修理總額為零或負值，不接受修理，避免玩家獲利又降低船況。公會若找不到任何合格候選人便停止抽選，避免無限重試。

## 初次啟動會下載的元件

[Play.cmd](../Play.cmd) 以 Windows PowerShell 執行[啟動腳本](../tools/start.ps1)，執行原則參數只用於該次程序。專用 Python 和虛擬環境位於專案的 `.runtime`，無須系統管理員權限，也無須將工具加入系統 PATH。各元件依各自的上游授權提供，下表連到來源說明。

| 用途 | 來源 |
| --- | --- |
| 本機轉換工具 | [CPython 3.12.10 x64，NuGet](https://www.nuget.org/packages/python/3.12.10) |
| 遊戲執行環境 | [Godot 4.7.2 Windows x64](https://godotengine.org/download/archive/4.7.2-stable/) |
| 樂曲混音 | [NumPy 2.5.5](https://pypi.org/project/numpy/2.5.5/) |
| 合成器 | [FluidSynth 2.6.4](https://github.com/FluidSynth/fluidsynth/releases/tag/v2.6.4) |
| 響度與峰值量測 | [imageio-ffmpeg 0.6.0 隨附的 FFmpeg](https://pypi.org/project/imageio-ffmpeg/0.6.0/) |
| GM 音色庫 | [Debian fluid-soundfont 的 FluidR3 GM](https://packages.debian.org/bookworm/fluid-soundfont-gm) |

[下載清單](../tools/runtime.json)記錄來源和 SHA-256。[環境準備程式](../tools/starter.py)會先核對下載結果，在獨立目錄安裝，執行[音訊試算](../tools/check_audio.py)及[場景載入檢查](../tools/check_starter.gd)，通過才更新 `.runtime/active.json`。完整的本機環境可以重複使用。搬移專案或更換相依套件後可能需要重新準備。

## 玩家自備與本機生成

[匯入器](../tools/import_steam.py)唯讀開啟玩家自備的 Steam 日文版，驗證資源、資料表與選單配置，將素材和規則轉換為 Godot 可用的格式。原始程式不會被啟動。匯入器只在轉換期間使用暫存工作目錄。轉換完成會核對封包路徑、檔案類型、完整性和文字範本，再交由遊戲切換快取。

Godot 的 `user://` 對應 Windows 的 `%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\`。

| 路徑 | 本機內容 |
| --- | --- |
| `steam/active.txt` | 目前啟用的資料夾識別碼 |
| `steam/<id>/` | `materials.zip`、匯入摘要與該次原文範本 |
| `translations/` | 含自製介面的完整範本與玩家自行製作的譯稿 |

遊戲原始程式、匯出的圖像與文字、依樂譜產生的原音及現代配器、玩家譯稿與存檔均未隨專案提供，也不在本專案的 MIT 授權範圍內。請勿將這些資料提交至 Git。

## 開發者驗證

### Windows 玩家包

在專案目錄執行 `python -B tools/build_release.py`。建置需要 Git 和 Python 標準函式庫。版本取自已提交的 `project.godot`，封裝器只從同一個 Git 提交取檔。輸出為 `dist/Daikoukai2-Starter-v<版本>-windows-x64.zip`，檔案註解記錄來源提交，主控台會顯示 SHA-256。若輸出位置已有不同內容的同名檔案，請另選 `--out` 目錄。

玩家解壓縮後，最上層有 `Play.cmd`、`Update.cmd`、`update.json`、[三語離線指南](START-HERE.html)、[AI 翻譯指引](../ai_translation_prompt.md) 和 `app`。遊戲程式、工具、插畫與授權聲明都在 `app` 內。首次啟動仍須下載上列元件。玩家包的專用執行環境位於 `app/.runtime`，原始碼目錄直接啟動時則位於 `.runtime`。

[分場翻譯](translation.html)與[虛構練習〈第二盞燈〉](scene.md)放在玩家包的 `app/docs/`。[設定畫面](showcase/language-settings.webp)只顯示專案介面和可選語言名稱。這三份檔案都不含玩家譯稿。離線頁面讀取使用者選擇的檔案，匯出工作副本。Muse Code 和 Codex CLI 由玩家自行選用，啟動器不會安裝或執行它們。

### 更新與還原

從 v0.1.2 起，Windows 玩家包有兩種更新方式。舊版已成功啟動過的玩家，可以先把官方新版 ZIP 解壓縮到另一處，關閉遊戲，執行新版的 `Update.cmd`，選取原本有 `Play.cmd` 的資料夾。新版本也能在標題畫面按「環境設定 → 檢查更新」。只有按下按鈕才查詢 GitHub 的最新正式版，選擇下載才取得對應的 Windows x64 ZIP。檔案大小與 SHA-256 必須符合該次 Release，確認「結束並更新」才會關閉遊戲。

[更新工具](../tools/update.py)使用與[封裝器](../tools/build_release.py)相同的[檔案清單規則](../tools/release_files.py)。它會等遊戲結束，取得啟動鎖，核對新版清單、檔案、執行環境與版本順序，在暫存區試跑音訊、匯入器與 Godot 場景，再備份及安裝。寫入後會重新核對並試跑，成功後請自行執行原路徑的 `Play.cmd`。存檔、設定、快取和個人譯稿均在玩家資料夾以外。若執行環境不相容、程式檔有本機修改或無法確認舊版狀態，直接從另一個全新解壓縮的資料夾執行 `Play.cmd` 即可。

更新失敗會嘗試還原。若中途斷電，請先關閉遊戲，從另一份完整的玩家包執行 `Update.cmd` 選取原資料夾。遇到 `app/.runtime/update.pending` 會先還原後停止，確認可啟動後才重新更新。成功備份位於原資料夾下的 `.backup-<舊版號>-<識別碼>`。若要撤回最近一次更新，先備份玩家資料，確定原路徑沒有待還原的 `update.pending`，將最近一份備份中的 `restore.json` 複製成 `app/.runtime/update.pending`，再依同一方式還原。請保留備份的原始名稱及內容。舊版可能無法讀取新版新增的存檔欄位或圖卡 ID。

### 音訊工具與自動測試

玩家直接使用 `Play.cmd` 即可。要自行重建音訊工具，可在 Visual Studio 2022 的 x64 Native Tools Command Prompt 執行下列指令。

```bat
tools\build_renderer.cmd
certutil -hashfile build\ym2203-render.exe SHA256
```

建置結果位於 `build\ym2203-render.exe`，會保留隨附版本。要使用自建版本，先核對原始碼與建置環境，再替換 `tools\ym2203-render.exe` 並同步更新下載清單的 `renderer` 值。執行 `Play.cmd -PrepareOnly` 檢查執行環境。此步驟不匯入遊戲。

在已有 NumPy 的開發環境中執行 `python -B -m unittest discover -s tests` 可檢查匯入器、音訊處理與啟動器。若有自備日文版，可先把環境變數 `DAIKOUKAI2_STEAM` 指到安裝資料夾，加入實際來源測試。

在已匯入日文素材的獨立測試設定檔中，可用 Godot 的 `--script` 分別執行[港內選單](../tests/test_port_menu.gd)、[設施對話與捐款](../tests/test_room_layout.gd)、[進店與交易](../tests/test_shop_services.gd)和[酒館換行](../tests/test_tavern_layout.gd)測試。這些測試會直接設定測試進度，無須從頭走劇情。

[Godot 首次匯入測試](../tests/test_steam_import.gd)須使用空白的獨立測試設定檔。用啟動器準備的環境執行，第一次在 `--script res://tests/test_steam_import.gd` 後加上 `-- "<Steam game folder>"`，第二次不帶資料夾參數，以確認快取可重開。另有[語言切換](../tests/test_language.gd)、[設施背景](../tests/test_room_art.gd)與[音訊版本](../tests/test_audio.gd)測試。這些檢查無法涵蓋實體喇叭音質與所有劇情分支。
