# 素材、授權與執行環境

## 隨專案提供

- 專案作者撰寫的程式碼、建置腳本與測試採 [MIT 授權](../LICENSE)。以下另外列出的元件與素材各有自己的適用範圍。
- [資源編解碼器](../tools/resource_codecs/)沿用原工具的 `archives.py` 和 `images.py`，來源提交為 `e39c16856dfc6a9d6dce7d4b23c3e8ea84e0d95a`。保留其[原 MIT 聲明](../tools/resource_codecs/LICENSE)。
- [Steam 素材讀取](../tools/steam_resources.py)及[文字索引](../tools/steam_text.py)參照同作者的 `daikoukai2-localization` 提交 `9155658` 中的 BIN 資料轉換、LZSS、CRC 和文字目錄格式。本專案自行解析 PE 資源表、檢查磁區與檔案配置、建立快取。建置和執行都不需要另一個 repo。
- [音訊工具](../tools/ym2203_render.cpp)使用 [ymfm 原始碼](https://github.com/aaronsgiles/ymfm/tree/7c14828549bcfc0fde5347aa32518eb25386d68b)。隨附 YM2203 所需原始碼與 [BSD 3-Clause 聲明](../third_party/ymfm/LICENSE)。隨附的 `tools/ym2203-render.exe` 也包含此元件。
- [港口設施背景](../art/rooms/)、[黃銅窗框](../src/ui/brass-frame.png)與[港口裝飾圖](../src/ui/harbor-engravings.png)為專案插畫，另行管理，未納入程式碼的 MIT 授權。設施背景以生成式繪圖製作，按區域與設施分成 78 張 WebP，由本機匯入資料決定使用哪一張。
- [日文介面](../src/ui/ja.json)供自製操作畫面使用。[空白範例](language-placeholder.json)只示範 JSON 結構。玩家使用自己的安裝資料在本機產生完整對照表。
- README 的[日文](showcase/tavern-ja.webp)與[繁中](showcase/tavern-zh-TW.webp)示範用本專案的酒館背景、對話介面、AI 生成的虛構人物和自寫台詞製作。擷取時未載入原遊戲資料或玩家的譯稿。這組宣傳圖片不含在 Windows 玩家包內，與其他插畫一樣不適用於程式碼的 MIT 授權。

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

玩家解壓縮後，最上層是 `Play.cmd`、[三語離線指南](START-HERE.html) 與 `app`。遊戲程式、工具、插畫與授權聲明都在 `app` 內。首次啟動仍須下載上列元件。玩家包的專用執行環境位於 `app/.runtime`，原始碼目錄直接啟動時則位於 `.runtime`。

[分場翻譯](translation.html)與[虛構練習〈第二盞燈〉](scene.md)放在玩家包的 `app/docs/`。[設定畫面](showcase/language-settings.webp)只顯示專案介面和可選語言名稱。這三份檔案都不含玩家譯稿。離線頁面讀取使用者選擇的檔案，匯出工作副本。Muse Code 和 Codex CLI 由玩家自行選用，啟動器不會安裝或執行它們。

### 音訊工具與自動測試

玩家直接使用 `Play.cmd` 即可。要自行重建音訊工具，可在 Visual Studio 2022 的 x64 Native Tools Command Prompt 執行下列指令。

```bat
tools\build_renderer.cmd
certutil -hashfile build\ym2203-render.exe SHA256
```

建置結果位於 `build\ym2203-render.exe`，會保留隨附版本。要使用自建版本，先核對原始碼與建置環境，再替換 `tools\ym2203-render.exe` 並同步更新下載清單的 `renderer` 值。執行 `Play.cmd -PrepareOnly` 檢查執行環境。此步驟不匯入遊戲。

在已有 NumPy 的開發環境中執行 `python -B -m unittest discover -s tests` 可檢查匯入器、音訊處理與啟動器。若有自備日文版，可先把環境變數 `DAIKOUKAI2_STEAM` 指到安裝資料夾，加入實際來源測試。

[Godot 首次匯入測試](../tests/test_steam_import.gd)須使用空白的獨立測試設定檔。用啟動器準備的環境執行，第一次在 `--script res://tests/test_steam_import.gd` 後加上 `-- "<Steam game folder>"`，第二次不帶資料夾參數，以確認快取可重開。另有[語言切換](../tests/test_language.gd)、[設施背景](../tests/test_room_art.gd)與[音訊版本](../tests/test_audio.gd)測試。這些檢查無法涵蓋實體喇叭音質與所有劇情分支。
