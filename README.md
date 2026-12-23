# Daikoukai2 Starter

[English](#english) · [日本語](#日本語) · [繁體中文（台灣）](#繁體中文) &nbsp; | &nbsp; **[Windows x64 ZIP · Download / ダウンロード / 下載](https://github.com/askac/daikoukai2-starter/releases/latest)**

[Translation how-to](docs/languages.md#english) · [翻訳の使い方](docs/languages.md#日本語) · [如何套用翻譯](docs/languages.md#繁體中文) · [Muse Code / Codex CLI](docs/story-translation.md)

[![A fictional tavern scene showing a user translation in Traditional Chinese](docs/showcase/tavern-zh-TW.webp)](docs/showcase/tavern-zh-TW.webp)

[Japanese example / 日本語の例 / 日文範例](docs/showcase/tavern-ja.webp) · [Traditional Chinese example / 繁体字中国語の例 / 繁中範例](docs/showcase/tavern-zh-TW.webp)

*Translation demo only. No language pack is included.*<br>
*翻訳の使用例です。翻訳ファイルは同梱していません。*<br>
*＊翻譯範例＊　自製酒館場景、虛構人物及示範台詞。未附繁中語言包。*

## English

Play with your own copy of [Uncharted Waters II on Steam (Japanese edition)](https://store.steampowered.com/app/628170/). This unofficial Godot project reads the installed game as a source of data. It leaves the original files untouched and never runs the original executable.

### Start playing on Windows

1. Install the Japanese Steam edition. From [Releases](https://github.com/askac/daikoukai2-starter/releases/latest), choose the **Windows x64** ZIP under Assets. Extract the entire folder to a writable location outside your Steam installation. Allow about 3 GB of free space.
2. Open **`START-HERE.html`** for the offline guide. Double-click **`Play.cmd`** to start. The first run downloads about 269 MiB for Godot, Python and audio tools. No separate setup is needed.
3. To find your game, right-click it in your Steam Library and choose **Manage → Browse local files**. In the starter, keep **原版の日本語を使用**, click **ゲームフォルダーを選んで取り込む** and select the folder containing `Daikoukai2.exe`. The first import takes a few minutes.
4. Select **ゲーム開始**, choose a captain and enter a name or keep the default. Use the arrow keys to move, Enter to confirm and Esc to go back. Run `Play.cmd` again to reuse your local import.

**Updating a Windows player folder**　Close the game and extract the new ZIP separately. Run the new `Update.cmd` and select the old folder containing `Play.cmd`. Starting with v0.1.2, use **環境設定 → 更新を確認** on the title screen to check GitHub, download, then confirm exit and installation. Start again with the original `Play.cmd`. Saves, translations and imports stay local. For monthly fleet replacements on an older import, reimport your Steam copy once via **素材一覧**.

**Music and artwork.** The project adds 78 illustrated interiors and 18 arrangements, including the opening and title menu. Open **環境設定** to switch between **現代アレンジ** and **オリジナル音源**. Other tracks use the original sound.

**Translations.** If you already have a JSON translation, open **環境設定 → 翻訳ファイル** and copy it into the folder that opens. Select it under **語言/言語/Language** and press **戻る**. The app remembers your choice and applies it to the first menu and the story. Untranslated lines stay in Japanese. [Illustrated instructions](docs/languages.md#english)

**Why is the captain profile in English?** The Japanese Steam edition stores these captions as English images. You can [write your own text for ten opening cards](docs/languages.md#opening-cards). Blank cards keep the original images. Keep a separate file without card IDs for v0.1.1 and earlier.

**Make your own.** Open `START-HERE.html` and follow **Translate a scene**. You can edit the JSON yourself or try the [fictional scene and prompts for Muse Code and Codex CLI](docs/story-translation.md#english). The offline page works without either agent. [AI translation prompt](ai_translation_prompt.md) defaults to Traditional Chinese (Taiwan) and lists the ten image captions.

**Status.** All six opening routes have been tested. This is an early build, and full playthroughs of every route have yet to be verified.

**License.** The project's own code and scripts use the [MIT license](LICENSE). [Resource codecs](tools/resource_codecs/LICENSE) and [ymfm](third_party/ymfm/LICENSE) retain their own notices. Artwork, other third-party components, game data and personal translations are outside the project license. The original game and personal translations are not distributed here.

## 日本語

[Steam 日本語版『大航海時代 II』](https://store.steampowered.com/app/628170/?l=japanese)をお持ちの方向けの非公式プロジェクトです。お手元のゲームから素材を読み込み、Godot で動作します。元のプログラムは実行せず、インストール済みのファイルも変更しません。

### Windows での遊び方

1. Steam 日本語版をインストールします。[リリースページ](https://github.com/askac/daikoukai2-starter/releases/latest)の Assets から **Windows x64** 版の ZIP をダウンロードしてください。Steam のゲーム本体とは別の、書き込み可能な場所にすべて展開します。空き容量は 3 GB が目安です。
2. **`START-HERE.html`** を開くと、オフラインで手順を確認できます。**`Play.cmd`** をダブルクリックしてください。初回は Godot、Python、音源ツールなどを自動でダウンロードします。通信量は約 269 MiB です。
3. Steam のライブラリでゲームを右クリックし、**管理 → ローカルファイルを閲覧** で場所を確認します。取り込み画面では「原版の日本語を使用」のまま **ゲームフォルダーを選んで取り込む** を押し、`Daikoukai2.exe` があるフォルダーを指定します。初回の処理には数分かかります。
4. **ゲーム開始** から主人公を選びます。名前はそのままでも、直接入力して変更しても構いません。方向キーで移動、Enter で決定、Esc で戻ります。次回も `Play.cmd` で起動できます。

**Windows 版の更新**　ゲームを閉じ、新しい ZIP を別の場所に展開します。新版の `Update.cmd` を実行し、`Play.cmd` が入っている旧版フォルダーを選びます。v0.1.2 以降はタイトルの「環境設定 → 更新を確認」で GitHub を確認し、ダウンロードしてから「終了して更新」を選べます。元の `Play.cmd` から再起動してください。セーブ、翻訳、素材は引き継がれます。以前の素材で月末の艦隊補充を有効にするには、「素材一覧」からご自身の Steam 版を一度取り込み直してください。

**音楽と背景**　施設の背景イラスト 78 枚と、オープニングやタイトルメニューを含む 18 曲のアレンジを追加しました。「環境設定」で「現代アレンジ」と「オリジナル音源」を切り替えられます。それ以外の曲には元の音源を使います。

**翻訳の使い方**　お手元の翻訳 JSON を「環境設定 → 翻訳ファイル」で開くフォルダーにコピーします。「語言/言語/Language」で選んで「戻る」を押してください。次回は最初のメニューから選んだ言語で表示されます。未訳の箇所は日本語のままです。[画面付きの手順](docs/languages.md#日本語)

**主人公の紹介が英語なのはなぜ？**　Steam 日本語版でも紹介文は英語の画像です。[オープニングのカード 10 枚に訳文を入れる](docs/languages.md#オープニングのカード)ことができます。空欄なら元の画像を表示します。v0.1.1 以前で遊ぶ場合は、カードの ID を含まないファイルを別に残してください。

**自分で翻訳するには**　`START-HERE.html` の「場面ごとに翻訳」から始めます。手作業で訳すことも、[架空の物語と Muse Code・Codex CLI の指示例](docs/story-translation.md#日本語)で練習することもできます。オフラインツールだけなら AI の導入は不要です。 [AI 翻訳用の指示書](ai_translation_prompt.md)は台湾の繁体字を既定とし、画像の文章 10 枚も案内しています。

**開発状況**　主人公 6 人の開始場面まで動作確認済みです。全ルートで最後まで進められるかは検証中です。

**ライセンス**　本プロジェクト独自のコードとスクリプトには [MIT ライセンス](LICENSE)が適用されます。[リソースコーデック](tools/resource_codecs/LICENSE)と [ymfm](third_party/ymfm/LICENSE) はそれぞれのライセンスに従います。イラスト、外部のソフトウェア、原作の素材、個人の翻訳は本プロジェクトの MIT ライセンスの対象外です。原作のデータや個人の翻訳は配布していません。

## 繁體中文

這是給自備 [Steam 日文版《大航海時代 II》](https://store.steampowered.com/app/628170/?l=tchinese)的玩家使用的非官方專案。匯入器讀取本機遊戲素材，交由 Godot 執行，不啟動原程式，也不改動 Steam 安裝檔。

### 在 Windows 開始遊玩

1. 安裝 Steam 日文版。從 [Releases](https://github.com/askac/daikoukai2-starter/releases/latest) 的 Assets 下載 **Windows x64** 玩家版 ZIP，完整解壓縮到 Steam 遊戲目錄以外、可以寫入的資料夾。建議預留 3 GB。
2. 雙擊 **`START-HERE.html`** 可離線閱讀圖文說明。雙擊 **`Play.cmd`** 即可啟動。第一次會自動下載 Godot、專用 Python 和音樂工具，約 269 MiB。
3. 在 Steam 收藏庫對遊戲按右鍵，選 **管理 → 瀏覽本機檔案**，記下開啟的位置。回到匯入畫面，保留「原版の日本語を使用」，按 **ゲームフォルダーを選んで取り込む**，選取含有 `Daikoukai2.exe` 的資料夾。首次匯入需等幾分鐘。
4. 選 **ゲーム開始**，選擇主角，直接輸入名字或保留預設值。用方向鍵移動，Enter 確認，Esc 返回。以後直接開啟 `Play.cmd` 就能沿用快取。

**更新 Windows 玩家包**　關閉遊戲，把新版 ZIP 解壓縮到另一個資料夾。執行新版的 `Update.cmd`，選取舊版中有 `Play.cmd` 的那一層。從 v0.1.2 起，也可在標題畫面選「環境設定 → 檢查更新」，下載後再按「結束並更新」。用原路徑的 `Play.cmd` 重開，存檔、譯稿和素材都會保留。舊版匯入資料若要啟用月底艦隊補船，從「素材一覧」重新匯入自備 Steam 版一次即可。

**音樂與畫面**　提供 78 張設施背景及 18 首現代配器，包含片頭和主選單。在「環境設定」可切換「現代アレンジ」和「オリジナル音源」，其餘曲目沿用原音。

**已有翻譯檔**　開啟「環境設定 → 翻訳ファイル」，把自己的 JSON 複製到跳出的資料夾。展開「語言/言語/Language」，選好語言後按「戻る」。下次啟動時，主選單和劇情都會沿用這個設定。未翻的地方保留日文。[看圖解與換電腦步驟](docs/languages.md#繁體中文)

**為什麼選角介紹還是英文？**　Steam 日文版的角色介紹本來就是英文圖片。可自行[替十張片頭圖卡填入譯文](docs/languages.md#片頭圖卡)，留空就沿用原圖。若還要玩 v0.1.1 或更早的版本，請另存一份不含圖卡 ID 的譯稿。

**想自己翻譯**　從 `START-HERE.html` 開啟「分場翻譯」，可以手動譯稿，也可以用[《第二盞燈》與 Muse Code、Codex CLI 提示詞](docs/story-translation.md#繁體中文)練習。使用離線頁面不需要安裝 AI 工具。[AI 翻譯指引](ai_translation_prompt.md)預設使用繁體中文（台灣），並列出十張需要讀圖的英文圖卡。

**開發進度**　六位主角都已測試開局。這是早期版本，尚未驗證所有路線與結局都能走完。

**授權**　自製程式碼和腳本採用 [MIT 授權](LICENSE)。[資源編解碼器](tools/resource_codecs/LICENSE)和 [ymfm](third_party/ymfm/LICENSE) 各自保留原授權。插畫、其他第三方元件、原遊戲與個人翻譯均不在本專案 MIT 授權範圍內。專案不提供原遊戲資料和個人譯稿。

## Local files · 保存先 · 本機資料

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\
```

- Back up this folder to keep saves, imports, settings and translations. For setup diagnostics, run `Play.cmd -PrepareOnly`.
- セーブデータ、取り込んだ素材、設定、翻訳を残すには、このフォルダーをバックアップしてください。環境の確認には `Play.cmd -PrepareOnly` を使います。
- 備份此資料夾即可保留存檔、已匯入的素材、設定和譯稿。可執行 `Play.cmd -PrepareOnly` 單獨檢查啟動環境。

[Blank JSON / 空の例 / 空白範例](docs/language-placeholder.json) · [Sources and build notes / 素材とビルド / 來源與建置](docs/materials.md)
