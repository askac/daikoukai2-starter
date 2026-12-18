# Daikoukai2 Starter

自備 Steam 日文版《大航海時代 II》，在 Windows 上以 Godot 執行。這是非官方、仍在開發中的專案。六位主角都能開局，尚未驗證所有事件與結局都能走完。

## Windows 快速開始

1. 準備好已安裝的 Steam 日文版。將此專案完整解壓縮到可寫入的獨立資料夾，例如 `D:\Games\Daikoukai2-Starter`。請和 Steam 安裝目錄分開。
2. 在 Windows x64 雙擊 **[Play.cmd](Play.cmd)**。第一次需要連線下載約 269 MiB。工具會在專案的 `.runtime` 裡準備 Godot、專用 Python 環境與音樂工具。建議為下載、轉換與快取預留 3 GB。
3. 看到「ゲーム素材の取り込み」時，保留「原版の日本語を使用」，按 **ゲームフォルダーを選んで取り込む**，選取含有 `Daikoukai2.exe` 的資料夾。匯入器只讀取素材，不執行或修改該程式。首次轉換會花幾分鐘。
4. 在標題畫面選 **ゲーム開始**，選主角、輸入名字或保留預設值。方向鍵移動，Enter 確認，Esc 返回。以後直接開啟 `Play.cmd` 即可沿用快取。

**環境設定 → 語言/言語/Language** 可以一起切換遊戲文字和自製介面。初次預設使用日文。按「翻訳ファイル」可開啟本機翻譯資料夾，依[翻譯說明](docs/languages.md)另存自製 JSON 即可增加語言。圖片上的標題和字幕會保留匯入時的樣子。

配樂預設使用「現代アレンジ」，能在環境設定切回「オリジナル音源」。已安排 18 首現代配器，包含片頭與主選單。其餘曲目沿用原音。港口設施對話會依區域和地點選用 78 張新繪背景。

## 日本語で始める

1. Windows x64 と Steam 日本語版『大航海時代 II』をご用意ください。この非公式プロジェクトは開発中です。
2. ZIP をゲーム本体とは別の書き込み可能なフォルダーに展開し、`Play.cmd` を起動します。初回のみ、実行環境と音源のダウンロードにインターネット接続が必要です。
3. 「ゲームフォルダーを選んで取り込む」を押し、`Daikoukai2.exe` を含むフォルダーを選びます。元のプログラムは起動も変更もしません。
4. タイトルで「ゲーム開始」を選びます。方向キーで移動し、Enter で決定、Esc で戻ります。次回も `Play.cmd` を使用します。

「環境設定」で音楽や言語を変更できます。「翻訳ファイル」で開いたフォルダーに自作の JSON を保存すると、言語一覧から選べます。画像内の文字は変わりません。

## 本機資料與疑難排解

- 玩家資料位於 `%APPDATA%\Godot\app_userdata\Daikoukai2 Starter\`。複製備份時請包含存檔、設定、`translations` 和 `steam`。匯入結果與譯稿只留在本機。
- 匯入時若顯示資料格式不相容，先確認選取的是 Steam 日文版原始安裝資料夾。可從「素材一覧」重新匯入。完成檢查後才會啟用新快取。
- 啟動環境出現問題時，在專案資料夾的命令提示字元執行 `Play.cmd -PrepareOnly` 可單獨檢查環境。關閉遊戲後，將 `.runtime` 改名為 `.runtime-backup` 並重開 `Play.cmd` 可重新下載。保留舊資料夾直到驗證成功。
- 專案不附 Steam 遊戲、匯入的圖文音樂、字型、個人翻譯或存檔。隨附的音訊工具可從原始碼重建。請參閱[來源、相依套件與驗證方法](docs/materials.md)。

## 授權

本專案自製程式碼與腳本採用 [MIT 授權](LICENSE)。[資源編解碼器](tools/resource_codecs/LICENSE)與 [ymfm](third_party/ymfm/LICENSE) 各自保留原授權。自製插畫、第三方套件、原遊戲素材及個人翻譯均不在本專案 MIT 授權範圍內。[來源與適用範圍](docs/materials.md)

The [MIT license](LICENSE) covers the project's own code and scripts. Artwork, third-party components, game data and personal translations are outside its scope.
