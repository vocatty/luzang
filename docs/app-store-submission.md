# 旅藏（Collist）App Store 上架準備清單與送審草稿

## 1. 目前已完成的第一階段基礎項
- [x] `ios/LuZang/Resources/PrivacyInfo.xcprivacy`（宣告 `UserDefaults` 與 `FileTimestamp` 用途，無追蹤與資料蒐集）
- [x] `ios/project.yml` 設定 `TARGETED_DEVICE_FAMILY: "1"`（首版鎖定僅支援 iPhone，免 iPad 版面適配與截圖）
- [x] `docs/privacy.html` 與 `docs/support.html`（可於 GitHub Repo `Settings -> Pages` 啟用 `main` / `docs` 目錄取得正式網址）

## 2. 驗證完成後的第二階段待辦
- [ ] 加入付費 Apple Developer Program（US$99/年）
- [ ] 在 Apple Developer 後台註冊 Bundle ID：`com.luzang.app`、`com.luzang.app.ShareExtension` 與 App Group：`group.com.luzang.shared`
- [ ] 實機拍攝 iPhone 6.9"（或 6.7"）與 6.5" App Store 截圖（建議 4~5 張）
- [ ] 透過 Xcode Archive 上傳 TestFlight 跑一輪實機測試再送審

## 3. App Store 審核備註（App Review Notes 建議直接複製）
```text
Hello Apple Review Team,

Collist (旅藏) is a local-first personal travel bookmarking and itinerary organizer.

1. No Login Required & Free Out-of-the-Box:
   All core features work immediately without creating an account or entering any external AI API key. It uses Apple on-device Vision OCR, Apple Foundation Models / rule-based extraction, and Apple MapKit to organize user-saved travel notes and places.

2. Share Extension & Media Handling:
   Users can share travel links, screenshots, or personal video clips via the Share Extension. Temporary media used for on-device OCR or speech-to-text is immediately deleted after text extraction—no third-party media files are downloaded for offline playback or redistribution.

3. Optional Cloud Sync:
   In Settings, users may optionally link their own iCloud Drive or Google Drive folder via the iOS Files picker for personal backup.
```
