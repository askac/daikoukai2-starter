# Use a translation · 翻訳の使い方 · 套用翻譯

[English](#english) · [日本語](#日本語) · [繁體中文（台灣）](#繁體中文) · [Muse Code / Codex CLI](story-translation.md)

![Settings in v0.1.1 with a local zh-TW.json, showing the language list and the folder button](showcase/language-settings.webp)

## English

**Already have a translation?** One UTF-8 JSON file can cover the game and its interface. No translation pack is included. You do not need an AI account to install or edit a file.

1. Extract the [Windows player ZIP](https://github.com/askac/daikoukai2-starter/releases/latest) and run **Play.cmd**. If asked to import, keep **原版の日本語を使用** and select the folder containing your own Japanese Steam copy of `Daikoukai2.exe`. An existing import on the same Windows account can be reused.
2. Press Enter to skip the intro. Choose **環境設定 → 翻訳ファイル**. This opens the translations folder. You can also paste the path below into **Win + R**.
3. Copy the JSON file directly into that folder. Keep a backup outside it. Leave `translation-template.json` untouched. The file `zh-TW.json` appears as **繁體中文**. Other filenames appear without the extension.
4. Open **語言/言語/Language**, choose your file and press **戻る**. The title menu reloads. Open the list again after adding a file. Reselect the same entry after editing it. Choose **日本語** to switch back.

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**New to translation?** Try the [one-button example](#trialjson). [Translate by scene](story-translation.md#english) when you want to work on dialogue. Missing entries use Japanese. Text drawn into artwork stays in the original image.

**Updates and troubleshooting.** Extract a new version into a separate folder. The first launch of that folder prepares its tools. Version 0.1.1 restores the first menu in your selected language. On 0.1.0, reselect the language and press **戻る** if the first menu stays Japanese. On a different PC, import the game there before copying your JSON. If your file is missing, check for a hidden `.txt` extension. If it is rejected, compare the indicated ID, `ja`, control codes and choice lines with a fresh template.

## 日本語

**手元に翻訳ファイルがある場合**　UTF-8 の JSON 一つでゲームの文章と操作画面を一緒に切り替えられます。翻訳ファイルは同梱していません。導入や手作業での編集に AI アカウントは不要です。

1. [Windows 版 ZIP](https://github.com/askac/daikoukai2-starter/releases/latest) を展開して **Play.cmd** を実行します。取り込み画面では「原版の日本語を使用」のまま、ご自身の Steam 日本語版の `Daikoukai2.exe` があるフォルダーを選びます。同じ Windows ユーザーで取り込み済みならそのまま進めます。
2. Enter でオープニングを飛ばし、**「環境設定 → 翻訳ファイル」** を押します。下のパスを **Win + R** で開くこともできます。
3. 開いたフォルダーの直下に訳稿をコピーします。バックアップは別の場所に保存し、`translation-template.json` は残しておきます。`zh-TW.json` は「繁體中文」、その他は拡張子を除いたファイル名で表示されます。
4. **「語言/言語/Language」** を開き、言語を選んで **「戻る」** を押します。追加後は一覧を開き直し、編集後は同じ項目をもう一度選びます。「日本語」を選ぶと原文に戻ります。

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**初めて訳す場合**　まずは[ボタン一つの例](#trialjson)で動作を確認できます。[台詞を場面ごとに翻訳する手順](story-translation.md#日本語)もあります。未訳の箇所は日本語で表示されます。画像に描かれた文字は変わりません。

**更新とトラブル対応**　新版は別のフォルダーに展開してください。初回はそのフォルダー用にツールを準備します。0.1.1 では起動直後のメニューにも保存した言語が反映されます。0.1.0 でメニューが日本語のままなら、同じ言語を選び直して「戻る」を押します。別の PC ではゲームを取り込んでから訳稿をコピーしてください。表示されない場合は拡張子が `.json.txt` になっていないか確認します。エラーが出たら、該当 ID の `ja`、制御記号、選択肢の行を新しいひな形と照合してください。

## 繁體中文

**已經有譯稿**　準備一份 UTF-8 的 JSON，就能一起切換劇情和自製介面。玩家包沒有附繁中譯稿。要套用檔案或自己編輯都不需要 AI 帳號。

1. 解壓縮 [Windows 玩家包](https://github.com/askac/daikoukai2-starter/releases/latest)，雙擊 **Play.cmd**。第一次匯入時保留「原版の日本語を使用」，選擇自備 Steam 日文版中有 `Daikoukai2.exe` 的資料夾。若已匯入，直接進主選單。
2. 按 Enter 跳過片頭，開啟 **「環境設定 → 翻訳ファイル」**。也可以按 **Win + R**，貼上下方路徑後按 Enter。
3. 把譯稿直接複製進這個資料夾。備份請放在別處，保留原有的 `translation-template.json`。`zh-TW.json` 會顯示為「繁體中文」，其他檔名會去掉副檔名後顯示。
4. 回到遊戲展開 **「語言/言語/Language」**，選擇「繁體中文」或自己的檔名，再按 **「戻る」**。主選單會重新載入。新增檔案後重開下拉選單，改稿後重新選同一項就能重讀。選「日本語」即可切回日文。

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\translations\
```

**更新版本或換電腦**　新版解壓縮到新資料夾，首次會為該資料夾準備工具。同一台電腦和 Windows 帳號會共用譯稿、存檔和語言設定。v0.1.1 會直接用上次的語言顯示主選單。v0.1.0 若重開後只有主選單跑回日文，重新選一次語言再按「戻る」。換電腦時，先在新電腦匯入自備遊戲，再複製自己的譯稿。

**找不到檔案或套用失敗**　確認檔案沒有放到子資料夾、遊戲安裝目錄或解壓縮目錄，也沒有多出 `.txt`。範本本身不列入選單。如果畫面顯示出錯的 ID，對照新版範本檢查原文、替換碼及選項行數。檢查失敗會保留目前語言。

要練習劇情翻譯，可以開啟[分場翻譯與 Muse Code、Codex CLI 提示詞](story-translation.md#繁體中文)。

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

[空白範例](language-placeholder.json)示範了四種 ID，不含遊戲原文。填寫時請從本機範本取得正確的 `ja`。

| 本機範本中的 ID 前綴 | 內容 |
| --- | --- |
| `UI/` | 自製介面、按鈕、提示及表格 |
| `DATA1/` | 人名、港名等資料 |
| `MENU.DAT/` | 遊戲選單 |
| `SNR1.MES/` 等 | 各劇本的對話與選項 |

- 檔案上限為 64 MiB，使用 UTF-8，開頭可含 BOM。最外層是 JSON 物件，每個 ID 對應一組 `ja`、`text` 字串。ID 和欄位都不能重複，大小寫要一致。
- `text` 留成 `""` 或省略整筆即可使用日文。範例中兩欄皆空也會略過。只含空格或換行的譯文會被拒絕。
- 保留所有替換碼、控制碼及原本順序，例如 `$n`、`$s`、`$d01`、`$r32`、`%s`、`%ld`、`%.1f`、`%%`、`§` 和 `\u001b`。雙引號寫成 `\"`，換行寫成 `\n`。一般對話會自動折行。選項需保持一行一項和原本順序，不能增減或留空。
- 若檔名或 ID 顯示錯誤，檢查 JSON、`ja` 和替換碼。檔案驗證失敗會維持目前語言。如果啟動時找不到上次選擇的檔案，則沿用該次匯入的預設語言。

## 範本與圖片

已測版本在本機產生 6,619 筆遊戲原文和 708 筆自製介面，共 7,327 筆。實際清單由匯入資料和[介面目錄](../src/ui/ja.json)決定。重新匯入會保留現有範本與工作稿。要取得新版範本，先把舊的 `translation-template.json` 移到別處備份，再按「翻訳ファイル」。

標題、片頭與結尾插圖裡已畫好的字保留原圖。這些字沒有文字 ID，切換語言也不會更動。完整日文對照表、個人譯稿與快取請留在本機。
