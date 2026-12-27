# Daikoukai2 Starter

[English](#english) · [日本語](#日本語) · [繁體中文（台灣）](#繁體中文) &nbsp; | &nbsp; **[Windows x64 Base ZIP · Download / ダウンロード / 下載](https://github.com/askac/daikoukai2-starter/releases/latest)**

[Translation how-to](docs/languages.md#english) · [翻訳の使い方](docs/languages.md#日本語) · [如何套用翻譯](docs/languages.md#繁體中文) · [Muse Code / Codex CLI](docs/story-translation.md)

[![A fictional tavern scene showing a user translation in Traditional Chinese](docs/showcase/tavern-zh-TW.webp)](docs/showcase/tavern-zh-TW.webp)

[Japanese example / 日本語の例 / 日文範例](docs/showcase/tavern-ja.webp) · [Traditional Chinese example / 繁体字中国語の例 / 繁中範例](docs/showcase/tavern-zh-TW.webp)

*Translation demo only. No language pack is included.*<br>
*翻訳の使用例です。翻訳ファイルは同梱していません。*<br>
*＊翻譯範例＊　自製酒館場景、虛構人物及示範台詞。未附繁中語言包。*

## English

Play with your own copy of [Uncharted Waters II on Steam (Japanese edition)](https://store.steampowered.com/app/628170/). This unofficial Godot project reads the installed game as a source of data. It leaves the original files untouched and never runs the original executable.

### Start playing on Windows

1. Install the Japanese Steam edition. Under Assets on [Releases](https://github.com/askac/daikoukai2-starter/releases/latest), download only **`*-windows-x64-base.zip`**. Extract everything to a writable folder outside Steam. Allow about 3 GB of temporary space during import.
2. Double-click **`Play.exe`**. Compatible imports on the same Windows account load automatically. Otherwise, choose **English**, **日本語** or **繁體中文** on the import screen. This changes only the prompts.
3. Confirm the detected Steam installation and choose **Import and play**. To pick it yourself, use **Choose folder…** and select the folder containing `Daikoukai2.exe` (Steam Library → Manage → Browse local files). The starter checks the tools first and asks before downloading any missing tools (about 27.5 MiB). A matching `*-tools.zip` beside `Play.exe` supports offline installation. After import, keep the tools or recycle them.
4. Select **ゲーム開始**, choose a captain and enter a name or keep the default. Use the arrow keys to move, Enter to confirm and Esc to go back. Run `Play.exe` again to reuse your local import.

**Windows updates.** Close the game, extract the same Base ZIP into a new folder and run `Play.exe`. Saves, settings, translations and compatible imports follow your Windows account. Use this method for v0.1.2 and preview builds that include `Play.cmd`. Their built-in updaters cannot install this Base. To update an existing folder in place, run the new `Update.cmd` and select the old player folder. Starting with v0.2.0, **環境設定 → 更新を確認** downloads Base after confirmation. Normal updates need no Python. The game will tell you if an update requires a new import.

**Manage local data.** Title screen → **環境設定** offers **データ削除** (clear), **データ取込** (import) and **データ出力** (export). Saved games and game settings are separate opt-ins. See `START-HERE.html` for moving backups between PCs and keeping personal translations private.

**Music and artwork.** The project adds 78 illustrated interiors and 18 arrangements, including the opening and title menu. Open **環境設定** to switch between **現代アレンジ** and **オリジナル音源**. Other tracks use the original sound. New imports use Ogg Vorbis for music and WAV for sound effects. Existing WAV caches still work. The optional `*-audio-sources.zip` contains the audio tools’ source code.

**Translations.** If you already have a JSON translation, open **環境設定 → 翻訳ファイル** and copy it into the folder that opens. Select it under **語言/言語/Language** and press **戻る**. The app remembers your choice and applies it to the first menu and the story. Untranslated lines stay in Japanese. [Illustrated instructions](docs/languages.md#english)

**Why is the captain profile in English?** The Japanese Steam edition stores these captions as English images. You can [write your own text for ten opening cards](docs/languages.md#opening-cards). Blank cards keep the original images. Keep a separate file without card IDs for v0.1.1 and earlier.

**Make your own.** Open `START-HERE.html` and follow **Translate a scene**. You can edit the JSON yourself or try the [fictional scene and prompts for Muse Code and Codex CLI](docs/story-translation.md#english). The offline page works without either agent. [AI translation prompt](ai_translation_prompt.md) defaults to Traditional Chinese (Taiwan) and lists the ten image captions.

**Status.** All six opening routes have been tested. This is an early build, and full playthroughs of every route have yet to be verified.

**License.** The project's own code and scripts use the [MIT license](LICENSE). [Resource codecs](tools/resource_codecs/LICENSE) and [ymfm](third_party/ymfm/LICENSE) retain their own notices. Artwork, other third-party components, game data and personal translations are outside the project license. The original game and personal translations are not distributed here.

## 日本語

[Steam 日本語版『大航海時代 II』](https://store.steampowered.com/app/628170/?l=japanese)をお持ちの方向けの非公式プロジェクトです。お手元のゲームから素材を読み込み、Godot で動作します。元のプログラムは実行せず、インストール済みのファイルも変更しません。

### Windows での遊び方

1. Steam 日本語版をインストールします。[リリースページ](https://github.com/askac/daikoukai2-starter/releases/latest)の Assets から **`*-windows-x64-base.zip`** だけをダウンロードし、Steam のゲーム本体とは別の書き込み可能な場所にすべて展開してください。取り込み中の一時ファイル用に 3 GB 程度の空きを確保してください。
2. **`Play.exe`** をダブルクリックします。同じ Windows ユーザーの対応する素材は自動で読み込まれます。取り込み画面では日本語・繁體中文・English から案内の言語を選べます。ゲーム内の言語は変わりません。
3. Steam の検出先を確認し、**「取り込んで始める」** を押します。手動の場合は **「フォルダーを選ぶ…」** で `Daikoukai2.exe` のある場所を指定します（Steam の「管理 → ローカルファイルを閲覧」）。ツールを確認し、ダウンロード（約 27.5 MiB）が必要なときだけ許可を求めます。同じ版の `*-tools.zip` を `Play.exe` の横に置けばオフラインでも導入できます。取り込み後はツールを残すか、ごみ箱に移すか選べます。
4. **ゲーム開始** から主人公を選びます。名前はそのままでも、直接入力して変更しても構いません。方向キーで移動、Enter で決定、Esc で戻ります。次回も `Play.exe` で起動できます。

**Windows 版の更新**　ゲームを閉じ、同じ Base ZIP を新しいフォルダーに展開して `Play.exe` を開きます。v0.1.2 と `Play.cmd` が付属したプレビュー版では、内蔵の更新機能がこの Base に対応していないため、この手順で移行してください。同じ Windows ユーザーのセーブ、設定、翻訳、対応する素材を引き継げます。旧フォルダーを更新する場合は、新版の `Update.cmd` を開いて旧フォルダーを選択してください。v0.2.0 以降は「環境設定 → 更新を確認」からも Base をダウンロードできます。通常の更新に Python は不要です。素材の再取り込みが必要な場合は起動時にお知らせします。

**データ管理**　タイトルの「環境設定」に「データ削除」「データ取込」「データ出力」があります。セーブと環境設定は個別に選択できます。初期状態ではどちらも選択されません。バックアップの移行や個人翻訳の保管は `START-HERE.html` をご覧ください。

**音楽と背景**　施設の背景イラスト 78 枚と、オープニングやタイトルメニューを含む 18 曲のアレンジを追加しました。「環境設定」で「現代アレンジ」と「オリジナル音源」を切り替えられます。それ以外の曲には元の音源を使います。 新規取り込みでは音楽を Ogg Vorbis、効果音を WAV で保存します。従来の WAV も再生できます。音声ツールのソースコードを収めた `*-audio-sources.zip` は任意です。

**翻訳の使い方**　お手元の翻訳 JSON を「環境設定 → 翻訳ファイル」で開くフォルダーにコピーします。「語言/言語/Language」で選んで「戻る」を押してください。次回は最初のメニューから選んだ言語で表示されます。未訳の箇所は日本語のままです。[画面付きの手順](docs/languages.md#日本語)

**主人公の紹介が英語なのはなぜ？**　Steam 日本語版でも紹介文は英語の画像です。[オープニングのカード 10 枚に訳文を入れる](docs/languages.md#オープニングのカード)ことができます。空欄なら元の画像を表示します。v0.1.1 以前で遊ぶ場合は、カードの ID を含まないファイルを別に残してください。

**自分で翻訳するには**　`START-HERE.html` の「場面ごとに翻訳」から始めます。手作業で訳すことも、[架空の物語と Muse Code・Codex CLI の指示例](docs/story-translation.md#日本語)で練習することもできます。オフラインツールだけなら AI の導入は不要です。 [AI 翻訳用の指示書](ai_translation_prompt.md)は台湾の繁体字を既定とし、画像の文章 10 枚も案内しています。

**開発状況**　主人公 6 人の開始場面まで動作確認済みです。全ルートで最後まで進められるかは検証中です。

**ライセンス**　本プロジェクト独自のコードとスクリプトには [MIT ライセンス](LICENSE)が適用されます。[リソースコーデック](tools/resource_codecs/LICENSE)と [ymfm](third_party/ymfm/LICENSE) はそれぞれのライセンスに従います。イラスト、外部のソフトウェア、原作の素材、個人の翻訳は本プロジェクトの MIT ライセンスの対象外です。原作のデータや個人の翻訳は配布していません。

## 繁體中文

這是給自備 [Steam 日文版《大航海時代 II》](https://store.steampowered.com/app/628170/?l=tchinese)的玩家使用的非官方專案。匯入器讀取本機遊戲素材，交由 Godot 執行，不啟動原程式，也不改動 Steam 安裝檔。

### 在 Windows 開始遊玩

1. 安裝 Steam 日文版。從 [Releases](https://github.com/askac/daikoukai2-starter/releases/latest) 的 Assets 只下載 **`*-windows-x64-base.zip`**。完整解壓縮到 Steam 遊戲目錄以外、可以寫入的資料夾。建議預留 3 GB 給匯入時的暫存檔。
2. 雙擊 **`Play.exe`**。同一個 Windows 帳號已有相容素材時會直接載入。首次匯入可在畫面上方選「繁體中文」、「日本語」或「English」，只會切換匯入提示。
3. 確認自動找到的 Steam 位置，按 **「匯入並開始遊戲」**。也可按「自行選擇資料夾…」，指定含 `Daikoukai2.exe` 的資料夾（Steam 收藏庫 → 管理 → 瀏覽本機檔案）。啟動器會先檢查工具，需要下載時才詢問（約 27.5 MiB）。將同版 `*-tools.zip` 放在 `Play.exe` 旁即可離線安裝。匯入成功後，可保留工具或移到資源回收筒。
4. 選 **ゲーム開始**，選擇主角，直接輸入名字或保留預設值。用方向鍵移動，Enter 確認，Esc 返回。以後直接開啟 `Play.exe` 就能沿用快取。

**更新 Windows 版**　關閉遊戲，把同一種 Base ZIP 解壓縮到新資料夾，雙擊 `Play.exe`。v0.1.2 和附有 `Play.cmd` 的試玩版無法用內建更新器安裝這次的 Base，請用上述方式升級。同一個 Windows 帳號會沿用存檔、設定、譯稿和相容的素材。想更新原資料夾，請執行新版的 `Update.cmd`，選取舊版所在的資料夾。從 v0.2.0 起，也可以在「環境設定 → 檢查更新」下載 Base。一般更新不需要 Python，若新版需要重建素材，啟動時會說明。

**資料管理**　在標題畫面的「環境設定」可選「清除資料」、「匯入資料」或「匯出資料」。遊戲存檔和環境設定可分別勾選，預設都不勾。備份還原和私人譯稿的保存方式請見 `START-HERE.html`。

**音樂與畫面**　提供 78 張設施背景及 18 首現代配器，包含片頭和主選單。在「環境設定」可切換「現代アレンジ」和「オリジナル音源」，其餘曲目沿用原音。新匯入的音樂用 Ogg Vorbis 壓縮，音效保留 WAV，舊 WAV 快取可繼續使用。`*-audio-sources.zip` 提供音訊工具原始碼，遊玩時不必下載。

**已有翻譯檔**　開啟「環境設定 → 翻訳ファイル」，把自己的 JSON 複製到跳出的資料夾。展開「語言/言語/Language」，選好語言後按「戻る」。下次啟動時，主選單和劇情都會沿用這個設定。未翻的地方保留日文。[看圖解與換電腦步驟](docs/languages.md#繁體中文)

**為什麼選角介紹還是英文？**　Steam 日文版的角色介紹本來就是英文圖片。可自行[替十張片頭圖卡填入譯文](docs/languages.md#片頭圖卡)，留空就沿用原圖。若還要玩 v0.1.1 或更早的版本，請另存一份不含圖卡 ID 的譯稿。

**想自己翻譯**　從 `START-HERE.html` 開啟「分場翻譯」，可以手動譯稿，也可以用[《第二盞燈》與 Muse Code、Codex CLI 提示詞](docs/story-translation.md#繁體中文)練習。使用離線頁面不需要安裝 AI 工具。[AI 翻譯指引](ai_translation_prompt.md)預設使用繁體中文（台灣），並列出十張需要讀圖的英文圖卡。

**開發進度**　六位主角都已測試開局。這是早期版本，尚未驗證所有路線與結局都能走完。

**授權**　自製程式碼和腳本採用 [MIT 授權](LICENSE)。[資源編解碼器](tools/resource_codecs/LICENSE)和 [ymfm](third_party/ymfm/LICENSE) 各自保留原授權。插畫、其他第三方元件、原遊戲與個人翻譯均不在本專案 MIT 授權範圍內。專案不提供原遊戲資料和個人譯稿。

## Local files · 保存先 · 本機資料

```text
%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\
```

- Back up this folder to keep saves, imports, settings and translations. Run `Play.exe -Check` for a silent launcher check. Exit code 0 means it passed.
- セーブデータ、取り込んだ素材、設定、翻訳を残すには、このフォルダーをバックアップしてください。起動環境を確認するには `Play.exe -Check` を実行します。画面は表示されず、正常終了時の終了コードは 0 です。
- 備份此資料夾即可保留存檔、已匯入的素材、設定和譯稿。執行 `Play.exe -Check` 可檢查啟動環境，過程不開視窗，結束代碼 0 代表通過。

[Blank JSON / 空の例 / 空白範例](docs/language-placeholder.json) · [Sources and build notes / 素材とビルド / 來源與建置](docs/materials.md)
