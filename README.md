# DuoPlayer

**Native iPhone Duo & iOS network video player powered by VLCKit 4.0 + AVPlayer — SMB3/NAS/WebDAV/FTP/SFTP/IPTV streaming, half-fold tabletop control deck, dual subtitles, 10-band EQ, and edge-to-edge full-screen playback.**

[繁體中文說明](#繁體中文) · [English](#english)

---

## Screenshots

| Home | Book Dual-Pane | Full-Screen Demo | Tabletop Mode |
| --- | --- | --- | --- |
| ![Home](docs/screenshots/01-home.jpg) | ![Book Dual-Pane](docs/screenshots/02-book.jpg) | ![Player](docs/screenshots/03-player.jpg) | ![Tabletop](docs/screenshots/04-tabletop.jpg) |

---

## 繁體中文

### 為什麼做 DuoPlayer？

許多播放器還沒有為 **iPhone Duo** 摺疊螢幕設計專屬互動：展開雙頁會跨過轉軸、半折桌面模式畫面和按鈕打架、播網路影片常常連不到 macOS/NAS SMB3 共享資料夾。

DuoPlayer 以原生 **SwiftUI + UIKit** 打造，結合 **VLCKit 4.0**（萬用解碼與網路串流）與 **AVPlayer**（低功耗硬解、PiP、AirPlay）雙引擎，讓你在 iPhone Duo 的每一種姿態都能順暢看片。

### 核心功能

- **深度適配 iPhone Duo 三種姿態**
  - **外螢幕單手模式**：依系統 `reservedRegions` 避開鏡頭與開孔區，單手輕鬆操作。
  - **展開雙頁（Book）模式**：工具抽屜與播放視窗自動分置於轉軸兩側，不跨過摺痕。
  - **半折立桌（Tabletop）模式**：上半螢幕純粹播片，下半螢幕化身操控台（播放鍵、逐格微調、觸控板滑動調整進度與音量），可切換工具面板與左右交換。
  - **無縫續播畫布**：單一持久 `VLCDrawableHostView`／`AVPlayerLayerHostView`，收折／展開不斷播、不重置進度。
- **網路串流與區網發現**
  - **SMB2/SMB3（macOS 檔案共享／NAS）、WebDAV / WebDAVS、FTP、SFTP、HTTP / HTTPS、HLS (`.m3u8`)**。
  - **Bonjour 自動探索＋優先 IPv4 解析**：避免 `.local`／IPv6 link-local 導致連線失敗，自動處理主機名稱空白與 `DOMAIN\user` 帳號格式。
  - **IPTV M3U / M3U8 訂閱與本地匯入**：支援 `#EXTGRP` 分組與穩定頻道 ID。
  - **PIN 保護 Wi-Fi 傳檔**：僅綁定 Wi-Fi 介面、6 位數驗證碼、QR Code、檔名防覆蓋、串流直寫硬碟（單檔上限 4 GB）。
- **觀影體驗與專業調校**
  - **全螢幕貼邊與一鍵滿版切換**：支援「原比例 / 滿版無黑邊 / 拉伸滿版 / 16:9 / 4:3 / 21:9 / 1:1」，旋轉或收折展開自動重算。
  - **不干擾觀影手勢**：已停用 VLCKit 4.0 內建的「點一下就暫停」滑鼠事件，單點與中央雙點只切換控制列；左右邊緣雙點快退／快進；長按暫時加速；左半滑亮度、右半滑音量、橫滑拖曳進度。
  - **雙字幕與原生繁中渲染**：支援 SRT / VTT 自動編碼偵測（UTF-8 / Big5 / GB18030 / Shift-JIS / EUC-KR / Latin-1）、最多 2 條雙字幕 `[1]/[2]`、字幕對白點擊跳播與延遲微調。
  - **10 段等化器與軟體音量增強（100%–200%）**、**5 滑桿畫面調校與 5 組色彩預設**、**A-B 重複播放**、**逐格前後步進**、**截圖存入相簿與檔案**、**串流錄製**、**睡眠定時器**。
- **隱私與安全設計**
  - 所有伺服器密碼與 HTTP 授權 Cookie 皆存於系統 **iOS Keychain**（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），不寫入 JSON、紀錄檔或備份。
  - 零追蹤 SDK、零廣告、零開發者後端伺服器。
  - VLC 診斷日誌自動遮罩 `://user:pass@` 與密碼全文。

### 建置方式

環境需求：macOS、Xcode（iOS 27.1+ SDK 支援 iPhone Duo，最低部署版本 **iOS 17.0**）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、`curl`、`unzip`、`python3`。

```bash
git clone https://github.com/mickyyang-1407/duo-player.git
cd duo-player

# 1. 下載官方 VideoLAN VLCKit 4.0（僅解開 iOS 實機與模擬器 slice）
./scripts/fetch-vlckit.sh

# 2. 產生 Xcode 專案並開啟
xcodegen generate
open DuoPlayer.xcodeproj
```

在 Xcode 中選擇你自己的 Apple Development Team 與 Bundle ID 即可編譯安裝至實機或模擬器。

### 授權條款

- DuoPlayer 本身 Swift 程式碼採用 **MIT License**（見 [`LICENSE`](LICENSE)）。
- 本專案動態連結 VideoLAN **VLCKit 4.0**（**LGPL-2.1-or-later**），repo 內不含 VLCKit 二進位檔，詳見 [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md)。
- 隱私權說明見 [`PRIVACY.md`](PRIVACY.md)；安全性回報見 [`SECURITY.md`](SECURITY.md)。

---

## English

### Why DuoPlayer?

Most iOS media players weren't designed for foldable **iPhone Duo** layouts—panes cross the hinge, tabletop controls collide with the video, and connecting to macOS/NAS SMB3 shares often breaks silently.

DuoPlayer is a native **SwiftUI + UIKit** media player pairing **VLCKit 4.0** (broad format & network protocol support) with **AVPlayer** (low-power playback, PiP, AirPlay).

### Key Features

- **Deep iPhone Duo Posture Support**
  - **Cover screen**: dynamically respects system `reservedRegions` occlusions around camera cutouts.
  - **Unfolded Book Dual-Pane**: splits video and tool drawer cleanly across the hinge without overlapping the fold.
  - **Half-Fold Tabletop Control Deck**: keeps the upper screen pure for video and turns the lower half into a transport + frame-step + gesture trackpad deck with swappable panes.
  - **Zero-Interruption Reparenting Canvas**: re-parents the live `VLCDrawableHostView` / `AVPlayerLayerHostView` across fold/unfold transitions without dropping playback.
- **Network Streaming & LAN Discovery**
  - **SMB2/SMB3 (macOS File Sharing & NAS), WebDAV / WebDAVS, FTP, SFTP, HTTP / HTTPS, HLS (`.m3u8`)**.
  - **Bonjour discovery with IPv4 resolution**: avoids `.local` / link-local IPv6 hiccups, normalizes hostnames, supports `DOMAIN\user` / `DOMAIN;user` login formatting, and surfaces redacted diagnostic errors instead of empty folders.
  - **IPTV M3U / M3U8** subscription loading and local file import with `#EXTGRP` grouping and stable SHA-256 IDs.
  - **PIN-protected Wi-Fi transfer**: binds strictly to Wi-Fi interfaces, 6-digit session PIN, QR code, overwrite protection, streaming directly to disk (4 GB cap).
- **Refined Playback Experience**
  - **Edge-to-edge full-screen fill**: one-tap toggle between `Original` / `Fill Screen` / `Stretch` (plus `16:9`, `4:3`, `21:9`, `1:1`), auto-refitting on rotation and fold/unfold.
  - **No accidental tap-to-pause**: disables VLCKit 4.0's internal `mouse-events` click-to-pause recognizer; single tap and center double-tap only toggle HUD controls, while Play/Pause buttons (and Spacebar) control playback.
  - **Dual subtitles & crisp CJK rendering**: SRT/VTT auto encoding detection (`UTF-8`, `Big5`, `GB18030`, `Shift-JIS`, `EUC-KR`, `Latin-1`), up to 2 simultaneous tracks `[1]/[2]`, interactive dialogue jump list, and delay/scale sliders.
  - **10-band equalizer + 100%–200% software volume boost**, **5-slider color grading & presets**, **A-B loop**, **frame stepping**, **snapshot to Photos & Files**, **stream recording**, and **sleep timer**.
- **Privacy & Security First**
  - Server passwords and custom HTTP cookies live strictly in the **iOS Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
  - Zero analytics, zero ads, zero developer backend.
  - Redacted VLC diagnostic logging masks `://user:pass@` URLs and active passwords.

### Build from Source

Requirements: macOS, Xcode (iOS 27.1+ SDK for iPhone Duo APIs; deployment target **iOS 17.0**), [XcodeGen](https://github.com/yonaskolb/XcodeGen), `curl`, `unzip`, `python3`.

```bash
git clone https://github.com/mickyyang-1407/duo-player.git
cd duo-player

./scripts/fetch-vlckit.sh
xcodegen generate
open DuoPlayer.xcodeproj
```

### License

- DuoPlayer Swift source: **MIT License** ([`LICENSE`](LICENSE)).
- Dynamic framework dependency: **VLCKit 4.0** (**LGPL-2.1-or-later**), downloaded locally via `./scripts/fetch-vlckit.sh` ([`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md)).
- Privacy: [`PRIVACY.md`](PRIVACY.md) · Security: [`SECURITY.md`](SECURITY.md).
