# 素材、授權與執行環境

## 隨專案提供

- 專案作者撰寫的程式碼、建置腳本與測試採 [MIT 授權](../LICENSE)。以下另外列出的元件與素材各有自己的適用範圍。
- [資源編解碼器](../tools/resource_codecs/)沿用原工具的 `archives.py` 和 `images.py`，來源提交為 `e39c16856dfc6a9d6dce7d4b23c3e8ea84e0d95a`。保留其[原 MIT 聲明](../tools/resource_codecs/LICENSE)。
- [Steam 素材讀取](../tools/steam_resources.py)及[文字索引](../tools/steam_text.py)參照同作者的 `daikoukai2-localization` 提交 `9155658` 中的 BIN 資料轉換、LZSS、CRC 和文字目錄格式。本專案自行解析 PE 資源表、檢查磁區與檔案配置、建立快取。建置和執行都不需要另一個 repo。
- [音訊工具](../tools/ym2203_render.cpp)使用 [ymfm 原始碼](https://github.com/aaronsgiles/ymfm/tree/7c14828549bcfc0fde5347aa32518eb25386d68b)。隨附 YM2203 所需原始碼與 [BSD 3-Clause 聲明](../third_party/ymfm/LICENSE)。隨附的 `tools/ym2203-render.exe` 也包含此元件。
- [港口設施背景](../art/rooms/)、[黃銅窗框](../src/ui/brass-frame.png)與[港口裝飾圖](../src/ui/harbor-engravings.png)為專案插畫，另行管理，未納入程式碼的 MIT 授權。設施背景以生成式繪圖製作，按區域與設施分成 78 張 WebP，由本機匯入資料決定使用哪一張。
- [白帆船徽](../src/ui/carrack.png)由本專案以生成式繪圖製作，與其他專案插畫分開管理。Windows 的 `Play.exe` 和遊戲視窗共用[多尺寸圖示](../src/ui/carrack.ico)，其中 16 至 256 像素各尺寸都使用簡化版。圖示沒有使用原作圖像或館藏版畫。
- [日文介面](../src/ui/ja.json)供自製操作畫面使用。[空白範例](language-placeholder.json)只示範 JSON 結構。玩家使用自己的安裝資料在本機產生完整對照表。
- 港內選單的分類參照玩家自備的日文說明書第 18 至 21 頁，以及匯入後的 `MENU.DAT` 第 26、27 組。片頭與選角共用的十張圖卡來自本機 `OPGRAPH`，可用[個人 JSON](languages.md#片頭圖卡)覆蓋文字。專案不附原圖或圖卡譯文。
- README 的[日文](showcase/tavern-ja.webp)與[繁中](showcase/tavern-zh-TW.webp)示範用本專案的酒館背景、對話介面、AI 生成的虛構人物和自寫台詞製作。擷取時未載入原遊戲資料或玩家的譯稿。這組宣傳圖片不含在 Windows 玩家包內，與其他插畫一樣不適用於程式碼的 MIT 授權。

## 航海、交易與港內服務的規則來源

以下位置是日文版 `MAIN.EXE` 的檔案位移，供核對靜態分析。執行時由 Godot 處理規則。原始圖像、程式和玩家譯稿均留在本機。

- [城鎮常駐資訊](../src/ui/port_hud.gd)參照日文說明書第 8、38、44 頁及 `GRAPH.DAT` 第 5 幀。`0xC9C8–0xCA66` 顯示日期和十二小時制時間。`0xCA7B–0xCAEC` 取交易、戰鬥、冒險名聲的最大值，再把隨身持金除以 10,000，餘數為金幣、商為金塊。銀行存款另計。Starter 另保留主角姓名。`0xCB65–0xCBAE` 依序顯示商業價值、待結算商業投資、工業價值、待結算工業投資和平均物價。`0x1F79C` 把十類商品指數的總和整除以十，`0xCB95` 再加 50。
- [人物對話](../src/tavern_crew.gd)的酒館和旅館名單在 `0x2AEDB`、`0x2D25A` 使用相同的 0x86 選單，`0x1848F` 只列姓名。請酒後依 `0x2AA26–0x2AA91` 檢查好感度大於 30 且前五項能力最高值大於 75 時，才以台詞提示該項專長。兩套規則皆依 `0x2AF06`、`0x2D27D` 確認人選後才顯示問候。酒館依 `0x2AE81` 返回面談選項，旅館依 `0x2D251` 返回名單。[海上交涉](../src/sea_contacts.gd)依 `0x24436`、`0x24454`、`0x24497` 顯示對方提督。[議價](../src/exchange.gd)依 `0x28DB4` 顯示出面還價的主角或主計長。
- [人像](../src/portrait_parts.gd)依 `0xC06F` 檢查人物紀錄第 26、27 位元組。固定人像沿用原本的圖集。組合人像依 `0xBFD6` 選擇國籍，依 `0xBEFE` 合併五層色盤索引。[賭桌](../src/tavern_game.gd)依 `0x32E93`、`0x3318F` 和 `0xBFFA` 分別抽取每位對手的組合編號和圖組。重繪沿用同一張臉。
- [船位與靠港](../src/voyage.gd)依 `0x3573E` 檢查 2×2 海格。`0x35AF9–0x35DE3` 以每格 60 單位累積航速與洋流，受阻時以相同船速依序嘗試順時針與逆時針各 45 度。`0x202CD` 檢查船身周圍 12 個位置，`0x2C008` 保留靠港時的座標與餘數。[船隊補給](../src/ship_stores.gd)依 `0x2BE63` 檢查每艘船的駕船人數，依 `0x2C025`、`0x1D926` 和 `0x1D382–0x1D60B` 於出港和海上換日分配食物與水。
- [海上繪圖](../src/sailing.gd)依 `0x0B293–0x0B2D1`、`0x0733A` 畫每格 16 像素的地圖。`0x0B2EA–0x0B37D` 與 `0x0B446–0x0B529` 以整數船位減去視窗起點，再由 `0x0777E` 將 32×32 船圖左上角對齊西北格。格內餘數只影響航行和測速。依 `0x26C2A–0x26D26`，水格也會選用帶岸線的圖塊，例如塞維亞出口 `(138,376)` 的下排是 7、8 號。可否航行依四格圖塊判定。
- [地形與岸線](../tools/import_world.py)依 `0x2734C–0x275D5` 展開圖塊。岸形查表使用原始遮罩，`0x26C8C` 判斷沙地則讀當下的上下左右四格，包含同一輪已畫過的西側和北側。最後復原特殊圖塊。未標記的村莊依 `0x2758B` 檢查西北格左側的沙地。Starter 預先產生各地區的中心結果，避免捲動時重算邊緣造成同一格忽綠忽黃。
- [海上視野](../src/sailing.gd)依 `0xB2D7`、`0xB42C–0xB553` 在晴天和無風時按縱座標與艦隊槽位繪製船隻，檢查完整船身、通航和可見旗標。暴風或濃霧從預報期就只畫玩家船。`0xB1A2` 在 72×72 海圖的載入起點改變時更新探索記錄。
- 海上左下補給欄依 `MAIN.EXE` 的 `0xC41C–0xC425`、`0xC58F–0xC5A3` 與 `0xC6FB–0xC765`，逐船加總在役艦艇的水、食料、資材、砲彈，各用 16 位元累計。水和食料在合計後才除以十取整桶，資材與砲彈按件顯示。原廠數字從 Y=264 起每隔 32 像素以 `%5d` 靠右排列。Starter 沿用艦隊補給譯名和相同行距，保留實際庫存的小數及原有消耗規則。底部指令列空間不足時，入港或登陸按鈕改排到上一列，補給欄固定在左下。
- 原廠海上儀表依 `0xB393–0xB3C4` 呼叫 `0xB57D–0xB601` 與 `0xD322`，在固定位置繪製日期、風向、海流、航向和航速。`0x1E2A6–0x1E345` 處理天候生效時的通報，日期旁沒有常駐的天氣文字。Starter 在時間右側保留天氣欄，預報期間留空，鼠患和壞血病另列於船況表下方。
- 關閉顯示特效時，海圖和港口共用 `0x1DAC2` 的四小時時段。海上暴風用夜色，濃霧依 `0x1DB12` 取 `DS:A6E4` 的第五套色盤。`0x1E3F6–0x1E41C`、`0x1F525` 與 `0xDCCD` 控制起霧和換色，每個航行時段讓各色分量朝目標移動一階。進入畫面時直接顯示當時色盤。
- `0xB2D1` 先畫海圖，`0xB2D7` 再依天候篩選艦隊。已知港口依 `0x27554` 的港口記錄旗標繪製，濃霧不會隱藏它們。尚未發現且可探索的普通港口依 `0x354CC–0x3551A` 和 `0x16E75` 先檢查東西、南北各差兩格以內的近距離發現。`0x35366` 從濃霧預報期就停用遠距瞭望，望遠鏡也不例外。
- 開啟顯示特效時，Starter 以原廠日間色盤至濃霧色盤的最大分量差作為八階濃淡變化的基準。海水和地形隨霧漸淡，散霧時恢復原色。顏色取自 `DS:A6E4` 產生的濃霧圖塊，保留現代海面的明暗和地形起伏。原廠海水的 9 號與 12 號色在霧中相同，故取第 0 號海面圖塊中央的色調，避免把點陣紋路疊在波浪上。缺少霧色圖塊的舊素材包會淡成中性色。霧層依船距和日照調整透光度，夜裡只加亮海圖已繪出的聚落圖樣。這些視覺效果不改變發現、航行和天候判定。
- 原廠 `0xC3DE–0xC402` 用風向和航向的差值查 `DS:075E` 帆速表，風向針指向風吹去的方向。`0x1E385–0x1E397` 在濃霧期間保留風向和風力。Starter 的動態霧效沿用這組資料，低層細霧依風力等比例移動，最大風力時每秒移動一個船身長度，大片霧層移動較慢。無風時霧紋停留原地，海浪仍會起伏。關閉顯示特效時只使用原廠色盤。
- [海戰地形](../src/naval_deployment.gd)依 `0x12F60` 讀最終海圖，`0x12CD2–0x12F08` 按八鄰格選岸形並保留阻擋位。`0x10430–0x10551` 取低五位選擇玩家提供的 HDAT 地形圖，最後一列下方補畫下一列的上半部。
- 舊素材包的海圖會在載入時修正，舊存檔若停靠在新增沙地上，讀取時會改用乾地待命並照常驗證。既有檔案不會被改寫。若舊素材包缺少海上原廠色盤，關閉特效時會沿用舊配色，從「素材一覧」重新匯入一次即可取得新色盤。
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

## Windows Base 與匯入工具

安裝與升級都使用 `*-windows-x64-base.zip`。完整解壓縮後執行 `Play.exe`。同一個 Windows 帳號有相容的匯入資料就能直接遊玩。第一次匯入會自動尋找已安裝的 Steam 日文版，先確認路徑再匯入。套件不附 Steam 檔案、遊戲曲目、玩家譯稿或存檔。

[本機偵測](../src/steam_install.gd)優先使用上次手選且已成功匯入的資料夾。Windows 的啟動器會讀取目前使用者的 Steam 安裝位置，搭配常見位置、`steamapps/libraryfolders.vdf` 和 `appmanifest_628170.acf` 尋找 `Daikoukai2.exe`。偵測僅供選擇來源，匯入時仍會檢查素材格式。也可自行選擇資料夾。切換提示語言不會變更遊戲語言。`user://import.cfg` 只記錄手選路徑及提示語言，留在本機。

[C++ 啟動器](../tools/build/Play.cpp)核對核心檔案後直接啟動隨附的 Godot。平常啟動不使用 PowerShell 或 Python，也不會下載工具。只有初次匯入、自行重匯，或新版需要重建素材而缺少工具時，才會詢問是否從 GitHub 下載 `*-windows-x64-tools.zip`。將同版工具 ZIP 放在 `Play.exe` 旁即可離線安裝，無須解壓縮。`app/.runtime/base.json` 記錄檔名、大小與雜湊。安裝目錄 `app/.runtime/import-<識別碼>` 依工具內容命名，只有版號或打包時間改變時，原資料夾可以沿用已安裝的工具。

若想手動安裝，可從同一份 GitHub Release 取得 `*-tools.zip`，將內容直接解壓縮至 `Play.exe` 旁的 `app\.runtime\`。保留 ZIP 內的 `import-<識別碼>\tools\` 層級。匯入時會檢查工具是否完整可用。安裝新工具前會先在暫存目錄驗證，若是修復已知工具的缺檔，舊目錄會保留在 `.runtime\previous-kit-*`。遇到不明檔案或連結會停止。

[工具安裝程式](../tools/build/kit.ps1)核對 ZIP 長度、SHA-256 及各檔案，在暫存區驗證專用 Python、NumPy、音色庫、文字擷取、音訊工具及引擎。通過才啟用並記錄在 `app/.runtime/import.json`。匯入成功後可保留工具，或將它們移到資源回收筒。若發現其他檔案、連結或內容遭修改，會停止清理。移除工具後仍可直接遊玩及更新，玩家檔案與手動保留的 ZIP 不受影響。

[素材格式](../tools/import_format.json)與遊戲版號分開管理。只有快取內容必須重建時才提高 `revision`。未記錄版次的舊快取按第一版驗證。第二版由[本機匯入器](../tools/import_combat.py)讀取玩家自備的 `KAO.LZW`，將最後一個封存項目之後的七組人像零件轉成 `combat/portrait-parts.bin`。第一版需重新匯入一次才可繼續遊戲。若版次不足，啟動時會說明原因，玩家選取 Steam 資料夾後才準備工具。重建後沿用相容的語言設定。從外部選取的 JSON 通過匯入檢查後，保留原始位元組並在 `translations/` 存一份。同名不同內容時加上識別碼，既有檔案與範本都會保留。

標題畫面的「環境設定」提供[資料管理](../src/player_data.gd)。匯出可選重新產生的空白範本、遊戲存檔和 `audio.cfg`，會建立有日期的新資料夾。匯入備份只還原勾選類別內能通過讀取檢查的同名檔案，覆蓋前將原檔移到 `user://Daikoukai2-backup-*`。私人譯稿、工具、Steam 原檔、已轉換的素材及 `import.cfg` 不會加入這份備份。已選語言只記錄檔名，移機時需另外保留譯稿。

清除資料會在確認後將選取項目移到資源回收筒。只辨識已知格式且內容完整的素材目錄，以及 `translations` 裡內容逐位元組符合目前範本的 `translation-template.json`。個人譯稿和另存的備份會保留。清除或還原環境設定、清除使用中的素材後，請依提示結束遊戲並重新啟動。

### 原始碼目錄的首次啟動

[Play.cmd](../Play.cmd) 以 Windows PowerShell 執行[啟動腳本](../tools/start.ps1)，執行原則參數只用於該次程序。專用 Python 和虛擬環境位於專案的 `.runtime`，無須系統管理員權限，也無須將工具加入系統 PATH。各元件依各自的上游授權提供，下表連到來源說明。

| 用途 | 來源 |
| --- | --- |
| 本機轉換工具 | [CPython 3.12.10 x64，NuGet](https://www.nuget.org/packages/python/3.12.10) |
| 遊戲執行環境 | [Godot 4.7.2 Windows x64](https://godotengine.org/download/archive/4.7.2-stable/) |
| 樂曲混音 | [NumPy 2.5.5](https://pypi.org/project/numpy/2.5.5/) |
| 合成器 | [FluidSynth 2.6.4](https://github.com/FluidSynth/fluidsynth/releases/tag/v2.6.4) |
| 響度、峰值量測與 Ogg 編碼 | [imageio-ffmpeg 0.6.0 隨附的 FFmpeg](https://pypi.org/project/imageio-ffmpeg/0.6.0/) |
| GM 音色庫 | [Debian fluid-soundfont 的 FluidR3 GM](https://packages.debian.org/bookworm/fluid-soundfont-gm) |

[下載清單](../tools/runtime.json)記錄來源和 SHA-256。[環境準備程式](../tools/starter.py)會先核對下載結果，在獨立目錄安裝，執行[音訊試算](../tools/check_audio.py)及[場景載入檢查](../tools/check_starter.gd)，通過才更新 `.runtime/active.json`。完整的本機環境可以重複使用。搬移專案或更換相依套件後可能需要重新準備。

## 玩家自備與本機生成

[匯入器](../tools/import_steam.py)唯讀開啟玩家自備的 Steam 日文版，驗證資源、資料表與選單配置，將素材和規則轉換為 Godot 可用的格式。原始程式不會被啟動。匯入器只在轉換期間使用暫存工作目錄。轉換完成會核對封包路徑、檔案類型、完整性和文字範本，再交由遊戲切換快取。

兩套音樂的最終快取使用 Ogg Vorbis，短音效維持 WAV。混音完成後才壓縮，並核對音訊末頁的樣本數。循環點仍取自匯入資料，分軌曲目各自保留循環，略過播放時用不到的整首混音。既有 WAV 快取仍可使用。重新匯入會建立另一份快取並保留舊資料，更新本身不會刪除舊快取。

Godot 的 `user://` 對應 Windows 的 `%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\`。

| 路徑 | 本機內容 |
| --- | --- |
| `steam/active.txt` | 目前啟用的資料夾識別碼 |
| `steam/<id>/` | `materials.zip`、匯入摘要與該次原文範本 |
| `translations/` | 含自製介面的完整範本、玩家自製的譯稿與匯入時選取的 JSON 副本 |

遊戲原始程式、匯出的圖像與文字、依樂譜產生的原音及現代配器、玩家譯稿與存檔均未隨專案提供，也不在本專案的 MIT 授權範圍內。請勿將這些資料提交至 Git。

## 開發者驗證

### Windows 玩家包

建置需要 Windows x64、Git、Python 與下列已備妥的依賴。[封裝器](../tools/build_release.py)從同一份 Git 提交讀取 `project.godot` 版號及玩家檔案。ZIP 註解會記錄來源提交，主控台列出 SHA-256。輸出預設在 `dist/`。若已有同名但不同內容的檔案，請另選 `--out` 目錄。

Base 解壓縮後，最上層有 `Play.exe`、`Update.cmd`、`update.json`、[三語離線指南](START-HERE.html)、[AI 翻譯指引](../ai_translation_prompt.md) 和 `app`。遊戲程式、引擎、插畫與授權聲明都在 `app` 內。`update.json` 列出隨主包安裝的檔案，匯入工具另包，玩家資料另存。

[分場翻譯](translation.html)與[虛構練習〈第二盞燈〉](scene.md)放在玩家包的 `app/docs/`。[設定畫面](showcase/language-settings.webp)只顯示專案介面和可選語言名稱。這三份檔案都不含玩家譯稿。離線頁面讀取使用者選擇的檔案，匯出工作副本。Muse Code 和 Codex CLI 由玩家自行選用，啟動器不會安裝或執行它們。

### 建置 Windows x64 Base

[Windows player 工作流程](../.github/workflows/windows.yml)在修改版號或建置流程的 PR 上執行，也可以從 GitHub Actions 手動執行。它用 PR 最新提交或手動選取的版本，在 Windows 上分別編譯引擎和匯入工具，再建立玩家包並測試更新與還原。通過後，從 `windows-player` 下載三個 ZIP。工作流程沒有發布權限。發行前需在本機用自備的 Steam 日文版驗證實際匯入和遊玩，並確認 ZIP 註解中的提交與發布標籤指向同一版本。

同一份 Git 提交會建置 Base、匯入工具與音訊工具原始碼三個 ZIP。以下命令只在建置端執行。準備獨立的依賴建置目錄，工具路徑以該目錄為基準。請使用沒有空格的短路徑，保留建置腳本、來源和工具原始碼包供同版發布。

1. 從 [Godot 4.7.2](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable) 取得 `godot-4.7.2-stable.tar.xz`，比對官方 SHA-256，解壓縮至同名目錄。使用 VS 2022 x64 和 SCons，在該原始碼目錄執行 `scons platform=windows target=template_release d3d12=no arch=x86_64 profile=<repo>/tools/build/windows_player.py`。保留 OpenGL 相容模式、字型、手把、網路更新、Ogg 播放及 SVG 支援。Godot 以 SVG 繪製內建控制項圖示。[啟動檢查](../tools/check_starter.gd)會檢查數量欄的上下箭頭都有可見像素，避免精簡版只留下空白按鈕。啟動檢查以 `--path`、`--script` 讀取本機專案。這份專案使用明確的 preload，沒有 `class_name`，所以執行範本的全域腳本清單為空。
2. 依 [音訊工具來源清單](../tools/build/REBUILD.txt) 取得上游原始碼，核對 [校驗值](../tools/build/audio.sha256)。保留原始的 `fluidsynth-2.6.4.tar.gz` 供打包，解開 FluidSynth 和 libsndfile，將 GCEM 存成 `gcem.zip`。在 MSYS2 UCRT64 執行 `bash <repo>/tools/build/audio.sh`，再於 VS 2022 x64 開發者命令提示字元執行 `<repo>\tools\build\synth.cmd`。FFmpeg 為獨立的 LGPL 2.1 或更新版本程序，只啟用本機檔案協定、音量分析與所需編碼。FluidSynth 和 libsndfile 使用可替換的 DLL。採用與上游 Windows 版相同的單精度合成設定。
3. 在同一個 VS 開發者命令提示字元啟用專案的 Python 3.12 x64 虛擬環境。建置端需有 NumPy 以讀取現有配器設定。從依賴建置目錄執行 `<repo>\tools\build\numpy.cmd` 產生 `numpy-lite` 下的專用 wheel。保留 NumPy 內建的線性代數運算，省去外接 OpenBLAS。請使用具備再散布權利的 VS 工具與執行階段。
4. 在已提交的 Starter 原始碼目錄以同一虛擬環境執行 `python -B tools/build_release.py --base <依賴建置目錄> --cache <套件目錄>`。快取只需要 [清單](../tools/runtime.json) 內的 Python NuGet 和 FluidR3 原始封存檔。建置器按雜湊驗證輸入，沿用既有配器選出樂器與鼓組，保留對應取樣和立體聲聲道。原授權隨音色庫提供。
5. 建置程式使用 VS 2022 C++ x64 編譯 `Play.exe`，執行 `Play.exe -Check`，再以本機工具 ZIP 試裝及驗證匯入環境。三個 ZIP 都放在同一個 Release，保留固定檔名和對等的下載方式。`*-audio-sources.zip` 提供音訊工具原始碼，玩家無須下載。來源包含 FFmpeg、libogg、libvorbis、FluidSynth、GCEM、libsndfile 與建置指令。相關聲明位於 `app/.runtime/win-base/licenses` 與工具包的 `import-*/tools/licenses`。請參照 [FFmpeg 的授權說明](https://ffmpeg.org/legal.html) 和 [LGPL 2.1](https://raw.githubusercontent.com/FFmpeg/FFmpeg/n7.1.6/COPYING.LGPLv2.1)。

### 更新與還原

從 v0.1.2 或早期試玩版升級，請將 Base 解壓縮到新資料夾，執行 `Play.exe`。v0.1.2 的內建更新器不認得 Base 格式，早期試玩版則要求新包也含有 `Play.cmd`。若要沿用已成功啟動過的舊資料夾，請關閉遊戲，從別處解壓縮的新版執行 `Update.cmd`，選取舊版有 `update.json` 的資料夾。舊清單內的 `Play.cmd` 會先通過檔案檢查，再隨舊版一起備份。還原時會一併復原。從 v0.2.0 起，在標題畫面按「環境設定 → 檢查更新」才會查詢 GitHub 最新正式版。點選下載後只取得對應的 Base ZIP，核對大小與 SHA-256，再由玩家確認「結束並更新」。

[更新器](../tools/update.ps1)使用 Windows PowerShell 與隨附引擎。等待遊戲結束並取得啟動鎖後，核對新舊清單、檔案、版本順序，先在暫存區檢查啟動器與引擎、介面及場景，再備份及安裝。寫入後會再次核對與試跑。成功後請用原路徑的 `Play.exe` 啟動。更新不執行 Python，不下載工具，也不處理玩家資料。若程式檔已修改、缺檔或無法確認舊版狀態，請改將 Base 解壓縮到新資料夾。

每版以 `update.json` 的 `files` 列出受管理的相對路徑與各檔案的 SHA-256。建置時將路徑依序碼排序，以 LF 連接後按 UTF-8 計算 SHA-256，存為 `app/.runtime/base.json` 的 `layout`。安裝前會比對新版清單，並在暫存區用新版 `Play.exe -Check` 核對 `base.json`。這樣即使某個檔案和清單項目一起遺漏也能偵測。舊版更新器不必預先列出新版的介面檔名。

更新失敗會嘗試還原。若中途斷電，請先關閉遊戲，從另一份完整的玩家包執行 `Update.cmd` 選取原資料夾。遇到 `app/.runtime/update.pending` 會先還原後停止，確認可啟動後才重新更新。成功備份位於原資料夾下的 `.backup-<舊版號>-<識別碼>`。若要撤回最近一次更新，先備份玩家資料，確定原路徑沒有待還原的 `update.pending`，將最近一份備份中的 `restore.json` 複製成 `app/.runtime/update.pending`，再依同一方式還原。請保留備份的原始名稱及內容。舊版可能無法讀取新版新增的存檔欄位或圖卡 ID。

### 音訊工具與自動測試

Base 玩家直接使用 `Play.exe` 即可。要自行重建音訊工具，可在 Visual Studio 2022 的 x64 Native Tools Command Prompt 執行下列指令。

```bat
tools\build_renderer.cmd
certutil -hashfile build\ym2203-render.exe SHA256
```

建置結果位於 `build\ym2203-render.exe`，會保留隨附版本。要使用自建版本，先核對原始碼與建置環境，再替換 `tools\ym2203-render.exe` 並同步更新下載清單的 `renderer` 值。執行 `Play.cmd -PrepareOnly` 檢查執行環境。此步驟不匯入遊戲。

在 Windows 建置端執行 `python -B tests/check_base.py <本機建置的 Base ZIP>`，讓同一版工具 ZIP 放在旁邊。這項測試在暫存目錄核對兩包清單，測試拒絕驗證失敗的更新、未安裝匯入工具時升級、舊啟動腳本的移除與還原及重新啟動檢查。只使用自己建置的可信任 ZIP。

在已有 NumPy 的開發環境中執行 `python -B -m unittest discover -s tests` 可檢查匯入器、音訊處理與啟動器。若有自備日文版，可先把環境變數 `DAIKOUKAI2_STEAM` 指到安裝資料夾，加入實際來源測試。

在已匯入日文素材的獨立測試設定檔中，可用 Godot 的 `--script` 分別執行[港內選單](../tests/test_port_menu.gd)、[設施對話與捐款](../tests/test_room_layout.gd)、[進店與交易](../tests/test_shop_services.gd)、[酒館換行](../tests/test_tavern_layout.gd)和[航海者面談、賭桌與議價](../tests/test_interviews.gd)測試。這些測試會直接設定測試進度，無須從頭走劇情。

[Godot 首次匯入測試](../tests/test_steam_import.gd)須使用空白的獨立測試設定檔。用啟動器準備的環境執行，第一次在 `--script res://tests/test_steam_import.gd` 後加上 `-- "<Steam game folder>"`，第二次不帶資料夾參數，以確認快取可重開。另有[語言切換](../tests/test_language.gd)、[設施背景](../tests/test_room_art.gd)與[音訊版本](../tests/test_audio.gd)測試。這些檢查無法涵蓋實體喇叭音質與所有劇情分支。
