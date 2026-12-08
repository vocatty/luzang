# 旅藏（LuZang）

一款專為 **iOS ＋ 電腦跨端**設計的繁體中文 AI 智慧收藏與防失效封存 App，主打**旅遊（美食餐廳、旅遊景點、伴手禮購物）**並完整對齊 全方位旅遊與生活分類架構。

---

## 核心特色

1. **全繁體中文介面・保留原圖與原文不硬翻**：介面與詳細攻略皆為台灣繁體中文；但商品包裝、店面招牌、菜單照片 100% 原樣封存，並保留日／韓／英原文店名與品名，避免強行翻譯導致語意失真或現場找不到店。
2. **防失效詳盡封存介紹**：每筆收藏保留「完整獨立可讀中文攻略＋原始貼文／YouTube 字幕備份＋本地與雲端封存圖片」，就算原 IG／Threads／YouTube 連結失效也能完整閱讀出發。
3. **旅遊實用專屬欄位**：自動整理地址、交通車站、營業時間、價位、退稅、保存期限與攜帶注意，並特別強調**付款方式（現金／刷卡／電子支付）**與**適合季節／限定期間**；清楚區分「原文整理」、「地圖查證補充」與「手動編輯」。
4. **三合一快速收藏入口**：
   - **從各媒體分享至 App**：iOS 原生 **Share Extension**（IG / Threads / TikTok / YouTube / Safari / 相簿點「分享 → 收到旅藏」）；電腦端支援**一鍵書籤工具（Bookmarklet）**。
   - **貼上網址**：支援「一鍵貼上剪貼簿」與電腦版任意處直接 `Ctrl+V / Cmd+V` 貼上連結。
   - **新增照片／截圖**：支援多選上傳、拖曳與 `Ctrl+V / Cmd+V` 直接貼截圖。
5. **反爬蟲備援＋合輯一對多拆單**：遇 IG／Threads 登入牆自動標記「待補充」，可一鍵補傳截圖或貼上文字重算；遇「東京必買 10 大伴手禮」等合輯影片會自動拆出可勾選子項目，並一鍵獨立成專屬卡片。
6. **智慧重複偵測與自動去重**：收藏入庫、補件、子項目獨立成卡片與雲端同步時，自動比對正規化網址、中文／原文店名品名與座標；發現重複的店家、美食或商品會**自動合併較完整細節並刪除重複項，只保留一份**，另提供一鍵「🧹 去重」掃描全庫。
7. **個人免費優先・可選填各家 AI API Key**：免 API Key 時，iPhone 端使用本機免費 **Apple Vision OCR＋Apple Foundation Models（iOS 26+，舊機自動降級規則整理）＋MapKit 查證**；電腦端使用免費結構化整理＋OpenStreetMap 查證。設定頁可隨時選填 **Gemini、ChatGPT（OpenAI）、Claude 或相容端點（Ollama／OpenRouter／Groq）** API Key 升級（Key 僅存於本機 Keychain／瀏覽器，絕不上傳雲端）。
8. **跨裝置多空間雲端同步（預設 Google Drive，可自由切換）**：支援 **Google Drive（預設）**、**Apple iCloud**、**WebDAV（Synology／QNAP NAS、Nextcloud、pCloud、Koofr）**、**Dropbox**、**OneDrive**、**自訂 REST 端點**與**本機離線＋JSON 備份**。
9. **互動地圖與一鍵導航**：Web 端採免費 OpenStreetMap／Leaflet，iOS 端採原生 MapKit，支援分類色標與一鍵開啟 **Google Maps / Apple Maps** 導航。

---

## 一、如何推到私人 Git Repo 並遷移到另一台電腦

本專案已預先建立 `.gitignore`（自動排除 `.env`、API Key、快取與 Xcode 個人設定）並初始化本機 Git。

### 步驟 1：推送到你的私人 GitHub / GitLab Repo

先在 GitHub 或 GitLab 建立一個新的 **Private Repository**（例如 `luzang`，不要勾選自動建立 README），然後在本機專案目錄執行：

```bash
cd /home/kuangyen/.gemini/antigravity/scratch/luzang
git remote add origin <你的私人 Repo URL，例如 git@github.com:你的帳號/luzang.git>
git branch -M main
git push -u origin main
```

### 步驟 2：在另一台電腦（Mac / Windows / Linux）拉下來繼續執行

```bash
git clone <你的私人 Repo URL>
cd luzang
```

> **提示**：你的個人收藏卡片與封存圖片都同步在你的 Google Drive（或自選雲端空間），搬到新電腦後只需登入同一個雲端空間就會自動同步回來；API Key 基於安全不進 Git，到新電腦的設定頁重填即可。

---

## 二、在電腦端啟動（免 Node.js！只要 Python 或 Docker）

電腦端 Web App 採零建置原生 ES Modules 撰寫並由無狀態解析後端直接託管，**完全不需安裝 Node.js**。

### 方法 A：Docker 一行啟動（推薦）

```bash
cp .env.example .env   # 選填：不填任何 Key 也能直接以免費模式啟動
docker compose up --build -d
```

啟動後打開瀏覽器前往：`http://localhost:8000`

### 方法 B：本機 Python 3.12 直接啟動

```bash
python3 -m venv backend/.venv
source backend/.venv/bin/activate   # Windows 請用 backend\.venv\Scripts\activate
pip install -r backend/requirements.txt

PYTHONPATH=backend uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

啟動後打開瀏覽器前往：`http://localhost:8000`

### 執行後端自動化測試

```bash
PYTHONPATH=backend pytest -v backend/tests/test_backend.py
```

---

## 三、在 Mac 上建置原生 iOS App（含 Share Extension）

1. 在 Mac 安裝 **Xcode（16+；若要體驗 iPhone 本機 Apple Foundation Models 建議 Xcode 26+ 與 iOS 26+）** 與 **XcodeGen**：
   ```bash
   brew install xcodegen
   ```
2. 調整 `ios/project.yml` 與 `ios/LuZang/Resources/LuZang.entitlements`、`ios/ShareExtension/ShareExtension.entitlements` 內的 Bundle Identifier 與 App Group（把 `com.luzang` 換成你自己的前綴，例如 `com.yourname.luzang`，並同步更新 `AppConstants.appGroupId` 與 `ShareViewController.swift` 內的 `appGroupId`）。
3. 生成 Xcode 專案並開啟：
   ```bash
   cd ios
   xcodegen generate
   open LuZang.xcodeproj
   ```
4. 在 Xcode 中為 `LuZang` 與 `ShareExtension` 兩個 Target 選擇你的 **Signing Team**，接上 iPhone 按下 `Run (⌘R)` 即可安裝！
5. 安裝完成後，打開 Instagram / Threads / YouTube / Safari / 相簿，點「分享」→「更多」將「**收到旅藏**」置頂，就能一鍵一鍵完成收藏！

---

## 四、雲端同步空間設定說明

### 1. Google Drive（預設・免費跨平台）
1. 前往 [Google Cloud Console](https://console.cloud.google.com/) 建立免費專案，啟用 **Google Drive API**。
2. 於「OAuth 同意畫面」設為 External 並將自己的 Gmail 加入 Test Users。
3. 於「憑證」建立 **OAuth 用戶端 ID（網頁應用程式）**，在「已授權的 JavaScript 來源」填入 `http://localhost:8000`（以及你未來部署的網域）。
4. 將取得的 **Client ID** 貼入網頁版「設定 → 跨裝置儲存同步空間 → Google Drive」，按「測試並立即同步」即可於你的 Google Drive 建立 `LuZang/library.json` 並雙向同步。

### 2. Apple iCloud
- **iPhone 原生端**：在 Xcode 開啟 `iCloud Documents` Capability 後，於 App 設定頁切換為 **Apple iCloud Drive** 即可直接讀寫 `iCloud Drive/LuZang/library.json`。
- **電腦 Web 端**：於設定頁切換為 Apple iCloud 並填入 CloudKit Container ID 與 Web API Token（需 Apple 開發者帳號），或於 Mac 直接透過「匯入／匯出 JSON」讀寫 iCloud Drive 中的 `library.json`。

### 3. 其他自選空間（WebDAV / Dropbox / OneDrive / 自訂端點）
- 支援任何提供 **WebDAV** 的空間（Synology／QNAP NAS、Nextcloud、OwnCloud、pCloud、Koofr、InfiniCLOUD 等），網頁端會自動透過本機無狀態 `/api/storage/webdav` 代理避開 CORS 限制，帳密絕不落盤。
- 亦可於設定頁切換為 **Dropbox**、**OneDrive** 或**自訂 REST 端點**。

---

## 專案目錄結構

```text
luzang/
├── shared/schema/item.schema.json  # Web / iOS / 雲端同步共用 JSON 資料契約
├── backend/                        # Python Starlette 無狀態解析服務（零個人資料庫）
│   ├── app/
│   │   ├── main.py                 # API 入口＋託管 Web 介面＋無狀態 WebDAV 代理
│   │   ├── models.py               # Pydantic 資料模型
│   │   ├── dedup.py                # 智慧重複偵測與自動合併去重引擎
│   │   ├── extractors/fetcher.py   # YouTube 字幕／網頁正文／社群反爬蟲偵測／原圖封存
│   │   ├── ai/providers.py         # 免費規則／Gemini／OpenAI／Claude／自訂相容端點
│   │   └── geo/nominatim.py        # 免費 OpenStreetMap 地址與座標查證
│   └── tests/test_backend.py       # 自動化測試
├── web/                            # 電腦端零建置響應式 Web App（全繁中類 旅藏 介面）
│   ├── index.html
│   ├── css/styles.css              # 溫潤圖卡瀑布流／列表／深淺色模式
│   └── js/                         # app.js, dedup.js, mapView.js, api.js, sync/*
└── ios/                            # 原生 SwiftUI iOS App + Share Extension
    ├── project.yml                 # XcodeGen 設定檔
    ├── LuZang/                    # 主 App（本機免費 AI、MapKit、多空間同步、自動去重）
    └── ShareExtension/             # 系統分享選單擴充
```
