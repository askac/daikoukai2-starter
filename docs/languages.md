# Use a translation · 翻訳の使い方 · 套用翻譯

[English](#english) · [日本語](#日本語) · [繁體中文（台灣）](#繁體中文) · [Muse Code / Codex CLI](story-translation.md) · [AI 翻譯指引（zh-TW）](../ai_translation_prompt.md)

![Settings in v0.1.1 with a local zh-TW.json, showing the language list and the folder button](showcase/language-settings.webp)

## English

**Already have a translation?** One UTF-8 JSON file can cover the game and its interface. No translation pack is included. You do not need an AI account to install or edit a file.

1. Extract the [Windows player ZIP](https://github.com/askac/daikoukai2-starter/releases/latest) and run **Play.exe**. For a first import, confirm your Japanese Steam installation, choose **English** and select **Import and play** without choosing a draft.
2. Press Enter to skip the intro. Choose **環境設定 → 翻訳ファイル**. This opens the translations folder. You can also paste the path below into **Win + R**.
3. Copy the JSON file directly into that folder. Keep a backup outside it. Leave `translation-template.json` untouched. The file `zh-TW.json` appears as **繁體中文**. Other filenames appear without the extension.
4. Open **語言/言語/Language**, choose your file and press **戻る**. The title menu reloads. Open the list again after adding a file. Reselect the same entry after editing it. Choose **日本語** to switch back.

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**New to translation?** Try the [one-button example](#trialjson). [Translate by scene](story-translation.md#english) when you want to work on dialogue. Missing entries use Japanese or the original card image.

**Updates and troubleshooting.** Close the game, extract the new ZIP separately and run its `Update.cmd` to select the old folder. For v0.1.2, use the new Base ZIP to upgrade. Starting with v0.2.0, you can also check for Base updates in Settings on the title screen. Both paths leave your drafts intact. Version 0.1.1 restores the first menu in your selected language. On 0.1.0, reselect the language and press **戻る** if the first menu stays Japanese. On a different PC, import the game there before copying your JSON. If your file is missing, check for a hidden `.txt` extension. If it is rejected, compare the indicated ID, `ja`, control codes and choice lines with a fresh template.

The optional modern rules add a two-level story guide to the system menu and an overhaul to the shipyard. The default is the original rules. New interface labels and tips are written separately in [extra.jsonl](../src/ui/extra.jsonl). Each line has a stable `id`, `source` set to `starter`, and matching `ja` and `zh-TW` text. These are newly written additions. The game uses the Chinese entries for `zh-TW.json` and `zh-TW-*.json` and Japanese for other selections. They stay out of the imported template and your drafts.

### Opening cards

The Japanese Steam edition stores the opening captions as English images. The starter reads them from your copy. Six profiles appear in both the prologue and the captain picker. Four more cards tell the story. The title logo and other artwork stay intact.

Add the entries you want from the [blank example](language-placeholder.json) to a **copy** of your translation. Keep `ja` empty for these ten IDs. Write a short paragraph in `text` or use `full name\nage and sex\nprofile` for a captain. Long lines wrap and the font shrinks to fit. Shorten the text if the last line is cut off. [Try a fictional profile](#cardjson).

**Using an older file?** Missing or blank entries keep the original images. Existing templates are preserved. There is no need to import the game again. v0.1.1 and earlier reject the entire file if it contains any new card ID, even a blank one. Keep your original file for those versions.

## 日本語

**手元に翻訳ファイルがある場合**　UTF-8 の JSON 一つでゲームの文章と操作画面を一緒に切り替えられます。翻訳ファイルは同梱していません。導入や手作業での編集に AI アカウントは不要です。

1. [Windows 版 ZIP](https://github.com/askac/daikoukai2-starter/releases/latest) を展開して **Play.exe** を実行します。初回は Steam 日本語版の検出先を確認し、個人翻訳を選択せずに **「取り込んで始める」** を押します。
2. Enter でオープニングを飛ばし、**「環境設定 → 翻訳ファイル」** を押します。下のパスを **Win + R** で開くこともできます。
3. 開いたフォルダーの直下に訳稿をコピーします。バックアップは別の場所に保存し、`translation-template.json` は残しておきます。`zh-TW.json` は「繁體中文」、その他は拡張子を除いたファイル名で表示されます。
4. **「語言/言語/Language」** を開き、言語を選んで **「戻る」** を押します。追加後は一覧を開き直し、編集後は同じ項目をもう一度選びます。「日本語」を選ぶと原文に戻ります。

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**初めて訳す場合**　まずは[ボタン一つの例](#trialjson)で動作を確認できます。[台詞を場面ごとに翻訳する手順](story-translation.md#日本語)もあります。空欄の場合は日本語の文章や元のカード画像が表示されます。

**更新とトラブル対応**　ゲームを閉じて新版を別の場所に展開し、新版の `Update.cmd` で旧版のフォルダーを選びます。v0.1.2 からの移行には新しい Base ZIP を使ってください。v0.2.0 以降はタイトルの「環境設定 → 更新を確認」からも Base を更新できます。どちらの方法でも訳稿はそのまま残ります。0.1.1 では起動直後のメニューにも保存した言語が反映されます。0.1.0 でメニューが日本語のままなら、同じ言語を選び直して「戻る」を押します。別の PC ではゲームを取り込んでから訳稿をコピーしてください。表示されない場合は拡張子が `.json.txt` になっていないか確認します。エラーが出たら、該当 ID の `ja`、制御記号、選択肢の行を新しいひな形と照合してください。

ゲームルールの初期設定は「原作」です。「現代版」を選ぶとシステムに「次の一歩」、造船所に「大修理」が加わります。新たに書き下ろした案内と項目名は [extra.jsonl](../src/ui/extra.jsonl) に日本語と繁体字で収録しています。`zh-TW.json` と `zh-TW-*.json` を選ぶと繁体字、それ以外では日本語で表示します。取り込んだ原文や個人の翻訳ファイルは変更しません。

### オープニングのカード

Steam 日本語版でも、オープニングの文章は英語の画像です。ご自身のゲームから取り込みます。主人公 6 人の紹介はオープニングと主人公選択で共通です。ほかに語りのカードが 4 枚あります。タイトルロゴなどの画像はそのまま残ります。

翻訳ファイルの**コピー**に、[空のサンプル](language-placeholder.json)から必要なカードの項目だけを追加してください。この 10 件は `ja` を空欄にして `text` に短い文章を入れます。主人公の紹介は `氏名\n年齢と性別\n紹介文` の形式にも対応します。自動で折り返し、文字の大きさを調整します。末尾が切れる場合は短くしてください。[架空の人物で試す](#cardjson)

**以前の翻訳を使う場合**　空欄や未追加のカードは元の画像で表示されます。既存のひな形は上書きされません。ゲームの再取り込みは不要です。v0.1.1 以前では、新しい ID が一つでも含まれていると、空欄でもファイル全体を読み込めません。旧版用に元のファイルを残してください。

## 繁體中文

**已經有譯稿**　準備一份 UTF-8 的 JSON，就能一起切換劇情和自製介面。玩家包沒有附繁中譯稿。要套用檔案或自己編輯都不需要 AI 帳號。

1. 解壓縮 [Windows 玩家包](https://github.com/askac/daikoukai2-starter/releases/latest)，雙擊 **Play.exe**。首次匯入請選「繁體中文」，確認自動找到的 Steam 日文版位置，先不選個人譯稿，按 **「匯入並開始遊戲」**。
2. 按 Enter 跳過片頭，開啟 **「環境設定 → 翻訳ファイル」**。也可以按 **Win + R**，貼上下方路徑後按 Enter。
3. 把譯稿直接複製進這個資料夾。備份請放在別處，保留原有的 `translation-template.json`。`zh-TW.json` 會顯示為「繁體中文」，其他檔名會去掉副檔名後顯示。
4. 回到遊戲展開 **「語言/言語/Language」**，選擇「繁體中文」或自己的檔名，再按 **「戻る」**。主選單會重新載入。新增檔案後重開下拉選單，改稿後重新選同一項就能重讀。選「日本語」即可切回日文。

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**更新版本或換電腦**　關閉遊戲，在另一個資料夾解壓縮新版，執行新版的 `Update.cmd` 選取舊版資料夾。從 v0.1.2 升級時請使用新版 Base ZIP。從 v0.2.0 起，也可以在標題畫面選「環境設定 → 檢查更新」下載 Base。同一台電腦和 Windows 帳號會共用譯稿、存檔和語言設定。v0.1.1 會直接用上次的語言顯示主選單。v0.1.0 若重開後只有主選單跑回日文，重新選一次語言再按「戻る」。換電腦時，先在新電腦匯入自備遊戲，再複製自己的譯稿。

**找不到檔案或套用失敗**　確認檔案沒有放到子資料夾、遊戲安裝目錄或解壓縮目錄，也沒有多出 `.txt`。範本本身不列入選單。如果畫面顯示出錯的 ID，對照新版範本檢查原文、替換碼及選項行數。檢查失敗會保留目前語言。

要練習劇情翻譯，可以開啟[分場翻譯與 Muse Code、Codex CLI 提示詞](story-translation.md#繁體中文)。

遊戲規則預設「原版」。選「現代化」後，系統選單會顯示「下一步」，造船廠會提供「大修」。新增的介面與提示另外放在 [extra.jsonl](../src/ui/extra.jsonl)。每行都有固定的 `id`、來源 `source`（`starter`）、新撰日文 `ja` 與繁中 `zh-TW`。選擇 `zh-TW.json` 或 `zh-TW-*.json` 時顯示繁中，其他選擇顯示日文。這些內容不會寫入匯入範本或私人譯稿。

### 片頭圖卡

Steam 日文版的片頭文字本來就是英文圖片，匯入器會從玩家自備的遊戲讀取。六位主角的介紹由片頭和選角畫面共用，另有四張旁白圖卡。標題標誌和其他插畫中的文字維持原樣。

先複製自己的譯稿，再從[空白範例](language-placeholder.json)挑出需要的圖卡，加到副本中。這十筆的 `ja` 一律留空，在 `text` 填入一小段文字即可。主角介紹也能寫成 `全名\n年齡和性別\n介紹`。長句會自動換行並縮小字級，若結尾仍遭截斷，請精簡內容。[試用虛構角色範例](#cardjson)

**沿用舊譯稿**　沒有圖卡欄位或 `text` 留空時，會顯示原圖。程式會保留舊範本，不需重新匯入遊戲。v0.1.1 或更早的版本只要遇到一筆新圖卡 ID，就算內容空白也會拒絕整份檔案。請保留不含新 ID 的舊稿。

## Card.json

Save this fictional example as `Card.json`. Select **Card**, press **戻る**, then choose **ゲーム開始** and highlight the third captain. A separate JSON file is a separate language. To use this entry with other edits, copy it into the same JSON object.

次の架空の例を `Card.json` として保存します。「Card」→「戻る」→「ゲーム開始」の順に選び、3 人目にカーソルを合わせます。ファイルごとに別の言語として扱われます。ほかの訳文と一緒に使うには、同じ JSON にこの項目を追加してください。

把下方虛構範例存成 `Card.json`，選「Card」→「戻る」→「ゲーム開始」，將游標移到第三位主角。每個 JSON 都是獨立的語言選項，若要和原有譯文一起用，請把這筆加到同一份譯稿。

```json
{
  "UI/main/Artwork:cards/catalina": {
    "ja": "",
    "text": "Mira Tide\n24, Female\nWhen the lighthouse went dark, Mira sailed out with a lantern and a bell."
  }
}
```

| ID after `UI/main/Artwork:cards/` | English | 日本語 | 繁體中文 |
| --- | --- | --- | --- |
| `opening` | Opening narration | 冒頭の語り | 開場旁白 |
| `otto`, `catalina`, `ernst`, `pietro`, `ali` | Captain profiles | 主人公の紹介 | 主角介紹 |
| `companions`, `rivals` | Two more narration cards | 仲間とライバル | 同伴與對手 |
| `joao` | Last captain profile in the prologue | 最後の主人公紹介 | 片頭最後一位主角介紹 |
| `closing` | Closing narration | 締めくくりの語り | 片頭結語 |

## Trial.json

Save the following as `Trial.json`, choose **Trial**, then press **戻る**. Only the start button changes to **Start game**.

次の例を `Trial.json` として保存し、「Trial」→「戻る」を選ぶと、開始ボタンだけが **Start game** に変わります。

將下方內容存成 `Trial.json`，選「Trial」再按「戻る」。只有主選單的「ゲーム開始」會變成 **Start game**。

```json
{
  "UI/main/Start/Actions/ChooseCaptain:text": {
    "ja": "ゲーム開始",
    "text": "Start game"
  }
}
```

## 建立第一份譯稿

1. 匯入 Steam 日文版。在「環境設定」按 **翻訳ファイル**，開啟 `%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\`。
2. 複製 `translation-template.json` 到同一個資料夾，將副本命名為 `English.json`、`zh-TW.json` 或你想顯示的名稱。請確認副檔名沒有多出 `.txt`。
3. 保留每筆的 ID 和 `ja`，只填寫 `text`。也可以刪去尚未翻譯的整筆記錄。
4. 展開語言清單，選擇新檔後按「戻る」。回到畫面後即可看到變更。修改檔案後可重新選取同一個項目。自訂主角名字和存檔會保留。

`zh-TW.json` 放好後會顯示「繁體中文」。其他名稱直接顯示檔名去掉副檔名的部分。要新增另一種語言，再複製一份空白範本即可。各語言分別以日文補齊缺少的欄位。請確認電腦已安裝對應文字的字型，並在實際介面確認長度和斷行。

## 格式

[空白範例](language-placeholder.json)示範了四種 ID，不含遊戲原文。除了[片頭圖卡](#片頭圖卡)的 `ja` 留空，其餘項目請從本機範本取得正確的 `ja`。

| 本機範本中的 ID 前綴 | 內容 |
| --- | --- |
| `UI/` | 自製介面、按鈕、提示及表格 |
| `DATA1/` | 人名、港名等資料 |
| `MENU.DAT/` | 遊戲選單 |
| `SNR1.MES/` 等 | 各劇本的對話與選項 |

- 檔案上限為 64 MiB，使用 UTF-8，開頭可含 BOM。最外層是 JSON 物件，每個 ID 對應一組 `ja`、`text` 字串。ID 和欄位都不能重複，大小寫要一致。
- `text` 留成 `""` 或省略整筆即可使用日文或原圖。範例中兩欄皆空也會略過。只含空格或換行的譯文會被拒絕。
- 保留所有替換碼、控制碼及原本順序，例如 `$n`、`$s`、`$d01`、`$r32`、`%s`、`%ld`、`%.1f`、`%%`、`§` 和 `\u001b`。雙引號寫成 `\"`，換行寫成 `\n`。一般對話會自動折行。選項需保持一行一項和原本順序，不能增減或留空。
- 若檔名或 ID 顯示錯誤，檢查 JSON、`ja` 和替換碼。檔案驗證失敗會維持目前語言。如果啟動時找不到上次選擇的檔案，則沿用該次匯入的預設語言。

## 範本與圖片

本機測試用的範本包含 6,619 筆遊戲原文、708 筆自製介面和 10 筆空白圖卡，共 7,337 筆。實際清單由匯入資料和[介面目錄](../src/ui/ja.json)決定。重新匯入會保留現有範本與工作稿。要取得新版範本，先把舊的 `translation-template.json` 移到別處備份，再按「翻訳ファイル」。

完整日文對照表、個人譯稿與快取請留在本機。
