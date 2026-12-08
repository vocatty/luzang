import AVFoundation
import Foundation
import MapKit
import NaturalLanguage
import Speech
import UIKit
import Vision

#if canImport(FoundationModels)
import FoundationModels
#endif

/// iOS 混合免費 AI 整理服務：
/// 1) 預設免 API Key：使用 iPhone 本機 Apple Vision OCR + Apple Foundation Models（iOS 26+，舊機自動降級規則整理）+ Apple MapKit 免費查地址座標
/// 2) 若於設定選填 Gemini / ChatGPT / Claude / 自訂相容端點 API Key，則自動升級高精度多模態長文整理
/// 3) 商品與店家照片 100% 保留原圖，不強制硬翻商品或店家原名，避免語意失真
actor AIOrganizerService {
    private let systemPrompt = """
    你是「旅藏（Collist）」的精簡整理助手。
    規則：
    1. 不需要輸出瀏覽次數、按讚數、評論數、資料來源平台或 AI 引擎名稱等不重要資訊。
    2. 日／韓／英／越／泰等非中文店名、商品名與「當地地址」請 100% 保留當地原文（不翻譯成中文），介面說明用台灣繁體中文。
    3. category 優先歸類為「美食餐廳」、「旅遊景點」、「伴手禮購物」三者之一；其他精準分類可動態建立，不要使用「影音文章」。
    4. detailedGuide「核心重點」最上方請優先列出：店名（保留原文）、聯絡方式（電話／Email／IG／LINE，有就寫）、營業時間，其餘只補 1～3 句精簡重點，詳細內容留給原文備份即可。
    5. 嚴禁捏造地址、聯絡方式、營業時間、價位、付款方式或限定季節；來源沒提一律填 null。聯絡方式可填入 placeInfo.contactInfo。
    6. 若素材來自手機截圖 OCR，務必忽略手機狀態列時間（如 14:13）、電量百分比、瀏覽次數及社群介面字詞（串文、最相關、查看動態、回覆），切勿誤判為店名。
    7. 若內容介紹 2 個以上不同品牌店家，或同品牌但不同地址／不同分店，請拆解填入 subItems 陣列並去重；若是同一家店內的多道必點菜色或多款伴手禮商品，請勿拆進 subItems，直接寫入同一張主卡片即可。
    8. 只輸出合法 JSON 物件，欄位對齊 title, originalName, category, country, city, area, tags, detailedGuide, highlights, warnings, placeInfo, souvenirInfo, subItems。
    """

    func organizeAll(
        url: String?,
        pastedText: String?,
        imagesData: [Data],
        videoFileURL: URL? = nil,
        collectionIds: [String],
        settings: AppSettings
    ) async -> [SavedItem] {
        let primary = await organize(
            url: url,
            pastedText: pastedText,
            imagesData: imagesData,
            videoFileURL: videoFileURL,
            collectionIds: collectionIds,
            settings: settings
        )
        guard primary.subItems.count >= 2 else {
            return [primary]
        }

        var expanded: [SavedItem] = []
        for sub in primary.subItems.prefix(12) {
            let subCat = sub.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? primary.category
                : sub.category
            let baseTags = [primary.country, primary.city, subCat]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
            let guideParts = [
                "### \(sub.title)",
                sub.originalName.flatMap { $0.isEmpty ? nil : "原文名稱：\($0)" },
                sub.location.flatMap { $0.isEmpty ? nil : "地址／地點：\($0)" },
                sub.summary.isEmpty ? nil : sub.summary
            ].compactMap { $0 }

            let standalone = SavedItem(
                title: sub.title,
                originalName: sub.originalName,
                category: subCat,
                country: primary.country,
                city: primary.city,
                area: primary.area,
                collectionIds: primary.collectionIds,
                tags: Array(Set(baseTags)),
                detailedGuide: guideParts.joined(separator: "\n"),
                highlights: sub.highlights.isEmpty ? primary.highlights : sub.highlights,
                warnings: primary.warnings,
                placeInfo: PlaceInfo(
                    address: sub.location,
                    latitude: sub.latitude,
                    longitude: sub.longitude,
                    priceRange: sub.price,
                    paymentMethods: sub.paymentMethods,
                    seasonalNote: sub.seasonalNote
                ),
                souvenirInfo: subCat == "伴手禮購物"
                    ? SouvenirInfo(
                        brand: sub.originalName,
                        whereToBuy: sub.location,
                        priceAndTaxFree: sub.price,
                        paymentMethods: sub.paymentMethods,
                        seasonalNote: sub.seasonalNote
                    )
                    : nil,
                sourceUrl: primary.sourceUrl,
                sourcePlatform: primary.sourcePlatform,
                rawArchiveText: primary.rawArchiveText,
                archivedImages: primary.archivedImages
            )
            let enriched = await enrichWithMapKit(standalone)
            expanded.append(enriched)
        }
        return expanded.isEmpty ? [primary] : expanded
    }

    func organize(
        url: String?,
        pastedText: String?,
        imagesData: [Data],
        videoFileURL: URL? = nil,
        collectionIds: [String],
        settings: AppSettings
    ) async -> SavedItem {
        // 1. 先將上傳截圖／照片原樣壓縮封存（不改圖、不強制翻譯照片內文）
        var archivedImages: [ArchivedImage] = []
        for (idx, raw) in imagesData.prefix(6).enumerated() {
            let compressed = compressJPEG(raw)
            let b64 = compressed.base64EncodedString()
            archivedImages.append(
                ArchivedImage(
                    fileName: "ios_\(UUID().uuidString.prefix(8))_\(idx).jpg",
                    mimeType: "image/jpeg",
                    dataUrl: "data:image/jpeg;base64,\(b64)",
                    caption: "原始封存照片／截圖（保留原貌）"
                )
            )
        }

        // 2. 若有設定無狀態解析後端，優先交給後端（可自動抓 YouTube 字幕與網頁正文）
        let backend = settings.backendParserUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !backend.isEmpty,
           let relayItem = await tryStatelessBackend(
                backendBase: backend,
                url: url,
                pastedText: pastedText,
                archivedImages: archivedImages,
                collectionIds: collectionIds,
                settings: settings
           ) {
            return await enrichWithMapKit(relayItem)
        }

        // 3. 本機直接讀取截圖 OCR（繁中／日／英／韓與多國語言）+ 抓取公開網頁摘要、短影音關鍵影格 OCR 與語音轉文字
        var ocrImagesData = imagesData
        let webMeta = await fetchLightweightWebMetadata(url: url)
        let platform = detectPlatform(url: url, hasImages: !imagesData.isEmpty)

        var tempDownloadedVideoURL: URL?
        defer {
            if let tempDownloadedVideoURL {
                try? FileManager.default.removeItem(at: tempDownloadedVideoURL)
            }
        }
        let activeVideoURL: URL?
        if let videoFileURL {
            activeVideoURL = videoFileURL
        } else if let remoteVideoUrl = webMeta.videoUrl,
                  let downloaded = await downloadTemporaryShortVideo(from: remoteVideoUrl) {
            tempDownloadedVideoURL = downloaded
            activeVideoURL = downloaded
        } else {
            activeVideoURL = nil
        }

        if let activeVideoURL {
            if ocrImagesData.isEmpty {
                let keyframes = extractKeyframesFromVideo(at: activeVideoURL, maxFrames: 10)
                if !keyframes.isEmpty {
                    ocrImagesData = keyframes
                    for (idx, frameData) in keyframes.prefix(3).enumerated() {
                        let compressed = compressJPEG(frameData)
                        let b64 = compressed.base64EncodedString()
                        archivedImages.append(
                            ArchivedImage(
                                fileName: "video_frame_\(UUID().uuidString.prefix(8))_\(idx).jpg",
                                mimeType: "image/jpeg",
                                dataUrl: "data:image/jpeg;base64,\(b64)",
                                caption: "短影音關鍵影格（全片採樣）"
                            )
                        )
                    }
                }
            }
        }

        let ocrText = await runVisionOCR(imagesData: ocrImagesData)
        var speechTranscript = ""
        if let activeVideoURL {
            let hasCaptions = (webMeta.description ?? "").contains("【影片字幕重點】")
            if !hasCaptions {
                let hintText = [webMeta.title, webMeta.description, pastedText, ocrText]
                    .compactMap { $0 }
                    .joined(separator: "\n")
                speechTranscript = await transcribeVideoSpeech(from: activeVideoURL, hintText: hintText)
            }
        }

        if archivedImages.isEmpty, let ogImgUrl = webMeta.imageUrl,
           let imgURL = URL(string: ogImgUrl),
           let (imgData, imgResp) = try? await URLSession.shared.data(from: imgURL),
           (imgResp as? HTTPURLResponse)?.statusCode == 200,
           !imgData.isEmpty {
            let compressed = compressJPEG(imgData)
            let b64 = compressed.base64EncodedString()
            archivedImages.append(
                ArchivedImage(
                    fileName: "cover_\(UUID().uuidString.prefix(8)).jpg",
                    mimeType: "image/jpeg",
                    dataUrl: "data:image/jpeg;base64,\(b64)",
                    caption: "自動封存來源封面圖"
                )
            )
        }

        var evidenceParts: [String] = []
        if let author = webMeta.author, !author.isEmpty {
            evidenceParts.append("【發帖人 ID】\(author)")
        }
        if let title = webMeta.title, !title.isEmpty { evidenceParts.append("【來源標題】\(title)") }
        if let desc = webMeta.description, !desc.isEmpty { evidenceParts.append("【網頁摘要】\(desc)") }
        if !speechTranscript.isEmpty {
            evidenceParts.append("【影片語音逐字稿】\n\(speechTranscript)")
        }
        if let pasted = pastedText?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
            let prioritized = prioritizeAuthorLines(in: pasted, author: webMeta.author)
            evidenceParts.append("【貼上內文／留言】\n\(prioritized)")
        }
        if !ocrText.isEmpty {
            let prioritizedOcr = prioritizeAuthorLines(in: ocrText, author: webMeta.author)
            evidenceParts.append("【圖片 OCR 原文辨識】\n\(prioritizedOcr)")
        }
        let combined = evidenceParts.joined(separator: "\n\n")

        // 4. 依據使用者選擇的 AI 引擎進行分類與詳盡整理
        let apiKey = KeychainHelper.load(key: "ai_api_key_\(settings.aiProvider.rawValue)")
        var item: SavedItem?

        if settings.aiProvider != .onDeviceFree && (!apiKey.isEmpty || settings.aiProvider == .custom) {
            item = await runCloudBYOK(
                provider: settings.aiProvider,
                apiKey: apiKey,
                model: settings.aiModel,
                customBaseUrl: settings.customAIBaseUrl,
                url: url,
                platform: platform,
                combinedText: combined,
                archivedImages: archivedImages,
                collectionIds: collectionIds
            )
        }

        if item == nil {
            item = await runAppleOnDeviceOrFallback(
                url: url,
                platform: platform,
                webTitle: webMeta.title,
                scrapeIncomplete: webMeta.incomplete && combined.count < 30,
                combinedText: combined,
                archivedImages: archivedImages,
                collectionIds: collectionIds
            )
        }

        // 5. 免費使用 Apple MapKit (MKLocalSearch) 查證補齊地址與地圖座標（並標註 verified_supplement）
        return await enrichWithMapKit(item!)
    }

    // MARK: - Apple Vision 本機離線 OCR（完全免費，自動偵測多國語言）

    func runVisionOCR(imagesData: [Data]) async -> String {
        guard !imagesData.isEmpty else { return "" }
        var texts: [String] = []
        let preferredLanguages = [
            "zh-Hant", "zh-Hans", "ja-JP", "en-US", "ko-KR",
            "th-TH", "vi-VN", "fr-FR", "de-DE", "es-ES", "it-IT", "pt-BR"
        ]
        for data in imagesData.prefix(10) {
            guard let cgImage = UIImage(data: data)?.cgImage else { continue }
            let recognized = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
                let req = VNRecognizeTextRequest { request, _ in
                    let obs = (request.results as? [VNRecognizedTextObservation]) ?? []
                    let pairs: [(text: String, height: CGFloat)] = obs.compactMap { item in
                        guard let str = item.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                              !str.isEmpty else { return nil }
                        return (str, item.boundingBox.height)
                    }
                    guard !pairs.isEmpty else {
                        cont.resume(returning: "")
                        return
                    }
                    let sortedHeights = pairs.map(\.height).sorted()
                    let medianHeight = sortedHeights[sortedHeights.count / 2]
                    let signThreshold = max(0.026, medianHeight * 1.35)

                    var signCandidates: [String] = []
                    var mainLines: [String] = []
                    var commentLines: [String] = []
                    var inComments = false

                    for p in pairs {
                        let lower = p.text.lowercased()
                        if lower.hasPrefix("最相關") || lower.hasPrefix("查看動態") || lower.hasPrefix("全部留言") || lower.hasPrefix("comments") {
                            inComments = true
                        }
                        if inComments {
                            commentLines.append(p.text)
                            continue
                        }
                        if p.height >= signThreshold && !self.isScreenshotNoiseLine(p.text) && p.text.count >= 3 {
                            signCandidates.append(p.text)
                        }
                        mainLines.append(p.text)
                    }

                    var sections: [String] = []
                    if !signCandidates.isEmpty {
                        sections.append("【畫面醒目大字／招牌】\n" + signCandidates.joined(separator: "\n"))
                    }
                    if !mainLines.isEmpty {
                        sections.append(mainLines.joined(separator: "\n"))
                    }
                    if !commentLines.isEmpty {
                        sections.append("【疑似留言區參考】\n" + commentLines.joined(separator: "\n"))
                    }
                    cont.resume(returning: sections.joined(separator: "\n"))
                }
                req.recognitionLevel = .accurate
                req.automaticallyDetectsLanguage = true
                req.usesLanguageCorrection = true
                if let supported = try? req.supportedRecognitionLanguages(), !supported.isEmpty {
                    var ordered: [String] = []
                    var seen = Set<String>()
                    for lang in preferredLanguages + supported where supported.contains(lang) && !seen.contains(lang) {
                        ordered.append(lang)
                        seen.insert(lang)
                    }
                    req.recognitionLanguages = ordered
                } else {
                    req.recognitionLanguages = preferredLanguages
                }
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try? handler.perform([req])
            }
            if !recognized.isEmpty { texts.append(recognized) }
        }
        return texts.joined(separator: "\n---\n")
    }

    nonisolated static func testAIConnection(
        provider: AIProviderKind,
        apiKey: String,
        model: String,
        customBaseUrl: String
    ) async -> (ok: Bool, message: String) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider != .custom && key.isEmpty {
            return (false, "請先填入 API Key")
        }
        do {
            switch provider {
            case .onDeviceFree:
                let st = appleIntelligenceStatus()
                return (st.available, st.message)
            case .gemini:
                let m = model.isEmpty ? "gemini-3.6-flash" : model
                guard let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent") else {
                    return (false, "模型名稱格式無效")
                }
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.timeoutInterval = 12
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                let body: [String: Any] = ["contents": [["role": "user", "parts": [["text": "Reply OK"]]]]]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) {
                    return (true, "Gemini 連線測試成功（模型：\(m)）")
                }
                let errText = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return (false, "連線失敗（HTTP \(code)）：\(String(errText.prefix(100)))")

            case .openai, .custom:
                let base = (provider == .custom && !customBaseUrl.isEmpty ? customBaseUrl : "https://api.openai.com/v1")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let m = model.isEmpty ? "gpt-4o-mini" : model
                guard let endpoint = URL(string: "\(base)/chat/completions") else {
                    return (false, "端點 URL 格式無效")
                }
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.timeoutInterval = 12
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
                let body: [String: Any] = ["model": m, "messages": [["role": "user", "content": "Reply OK"]], "max_tokens": 8]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) {
                    return (true, "\(provider.displayName) 連線測試成功（模型：\(m)）")
                }
                let errText = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return (false, "連線失敗（HTTP \(code)）：\(String(errText.prefix(100)))")

            case .claude:
                let m = model.isEmpty ? "claude-3-5-haiku-latest" : model
                guard let endpoint = URL(string: "https://api.anthropic.com/v1/messages") else {
                    return (false, "端點 URL 格式無效")
                }
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.timeoutInterval = 12
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                let body: [String: Any] = ["model": m, "max_tokens": 8, "messages": [["role": "user", "content": "Reply OK"]]]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) {
                    return (true, "Claude 連線測試成功（模型：\(m)）")
                }
                let errText = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return (false, "連線失敗（HTTP \(code)）：\(String(errText.prefix(100)))")
            }
        } catch {
            return (false, "連線發生錯誤：\(error.localizedDescription)")
        }
    }

    nonisolated static func appleIntelligenceStatus() -> (available: Bool, message: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (true, "Apple 本機智慧整理（Apple Intelligence）已就緒")
            case .unavailable(let reason):
                return (false, "Apple Intelligence 目前未啟用（\(reason)）")
            @unknown default:
                return (false, "Apple Intelligence 目前無法使用")
            }
        }
        #endif
        return (false, "此裝置／系統版本尚未啟用 Apple Intelligence，將使用本機規則整理")
    }

    // MARK: - Apple Foundation Models (iOS 26+) 本機免費 LLM + 舊版系統降級

    private func runAppleOnDeviceOrFallback(
        url: String?,
        platform: String,
        webTitle: String?,
        scrapeIncomplete: Bool,
        combinedText: String,
        archivedImages: [ArchivedImage],
        collectionIds: [String]
    ) async -> SavedItem {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                // 為避免超出 iPhone 本機模型 4K–8K token 視窗，將過長素材安全截斷／分塊
                let clipped = String(combinedText.prefix(3200))
                let prompt = """
                來源網址：\(url ?? "無")
                請整理以下素材為 JSON（繁體中文詳盡介紹，商品與店名保留原文不硬翻，含付款方式與限定季節）：
                \(clipped)
                """
                do {
                    let session = LanguageModelSession(instructions: systemPrompt)
                    let response = try await session.respond(to: prompt)
                    if let parsed = decodeLLMItem(
                        rawText: response.content,
                        url: url,
                        platform: platform,
                        rawArchive: combinedText,
                        images: archivedImages,
                        collectionIds: collectionIds,
                        providerLabel: "apple-on-device-foundation-models"
                    ) {
                        return parsed
                    }
                } catch {
                    // 超過 Context Window 或模型忙碌時安全降級至本機規則引擎
                }
            }
        }
        #endif

        return buildLocalRuleItem(
            url: url,
            platform: platform,
            webTitle: webTitle,
            scrapeIncomplete: scrapeIncomplete,
            combinedText: combinedText,
            archivedImages: archivedImages,
            collectionIds: collectionIds
        )
    }

    // MARK: - BYOK 雲端供應商（Gemini / ChatGPT / Claude / 自訂相容端點）

    private func runCloudBYOK(
        provider: AIProviderKind,
        apiKey: String,
        model: String,
        customBaseUrl: String,
        url: String?,
        platform: String,
        combinedText: String,
        archivedImages: [ArchivedImage],
        collectionIds: [String]
    ) async -> SavedItem? {
        let userPrompt = "來源平台：\(platform)\n來源網址：\(url ?? "無")\n\n\(combinedText)"

        do {
            let rawReply: String
            switch provider {
            case .gemini:
                let m = model.isEmpty ? "gemini-3.6-flash" : model
                guard let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent") else { return nil }
                var parts: [[String: Any]] = [["text": userPrompt + "\n\n如偵測到店家或景點名稱（含招牌或圖片內文字），請利用 Google 搜尋查證其正確店名、地址、聯絡電話與營業時間後，嚴格只輸出單一合法 JSON 物件。"]]
                for img in archivedImages.prefix(3) {
                    if let du = img.dataUrl, let comma = du.firstIndex(of: ",") {
                        let b64 = String(du[du.index(after: comma)...])
                        parts.append(["inlineData": ["mimeType": img.mimeType, "data": b64]])
                    }
                }
                // 先嘗試啟用 Google Search Grounding 即時查店；若不支援再無縫退回標準 JSON 模式
                let groundedBody: [String: Any] = [
                    "systemInstruction": ["parts": [["text": systemPrompt]]],
                    "contents": [["role": "user", "parts": parts]],
                    "tools": [["google_search": [:]]]
                ]
                if let groundedReply = try? await callGeminiEndpoint(endpoint: endpoint, apiKey: apiKey, body: groundedBody),
                   groundedReply.contains("{") {
                    rawReply = groundedReply
                } else {
                    let fallbackBody: [String: Any] = [
                        "systemInstruction": ["parts": [["text": systemPrompt]]],
                        "contents": [["role": "user", "parts": parts]],
                        "generationConfig": ["responseMimeType": "application/json"]
                    ]
                    rawReply = (try? await callGeminiEndpoint(endpoint: endpoint, apiKey: apiKey, body: fallbackBody)) ?? ""
                }

            case .openai, .custom:
                let base = (provider == .custom && !customBaseUrl.isEmpty ? customBaseUrl : "https://api.openai.com/v1")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let m = model.isEmpty ? "gpt-4o-mini" : model
                guard let endpoint = URL(string: "\(base)/chat/completions") else { return nil }
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
                var userBlocks: [[String: Any]] = [["type": "text", "text": userPrompt]]
                for img in archivedImages.prefix(3) {
                    if let du = img.dataUrl {
                        userBlocks.append(["type": "image_url", "image_url": ["url": du]])
                    }
                }
                let body: [String: Any] = [
                    "model": m,
                    "messages": [
                        ["role": "system", "content": systemPrompt],
                        ["role": "user", "content": userBlocks]
                    ],
                    "response_format": ["type": "json_object"]
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, _) = try await URLSession.shared.data(for: req)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let choices = json?["choices"] as? [[String: Any]]
                let msg = choices?.first?["message"] as? [String: Any]
                rawReply = msg?["content"] as? String ?? ""

            case .claude:
                let m = model.isEmpty ? "claude-3-5-haiku-latest" : model
                guard let endpoint = URL(string: "https://api.anthropic.com/v1/messages") else { return nil }
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                var blocks: [[String: Any]] = []
                for img in archivedImages.prefix(3) {
                    if let du = img.dataUrl, let comma = du.firstIndex(of: ",") {
                        let b64 = String(du[du.index(after: comma)...])
                        blocks.append([
                            "type": "image",
                            "source": ["type": "base64", "media_type": img.mimeType, "data": b64]
                        ])
                    }
                }
                blocks.append(["type": "text", "text": userPrompt])
                let body: [String: Any] = [
                    "model": m,
                    "max_tokens": 4096,
                    "system": systemPrompt,
                    "messages": [["role": "user", "content": blocks]]
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, _) = try await URLSession.shared.data(for: req)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let content = json?["content"] as? [[String: Any]]
                rawReply = content?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""

            case .onDeviceFree:
                return nil
            }

            return decodeLLMItem(
                rawText: rawReply,
                url: url,
                platform: platform,
                rawArchive: combinedText,
                images: archivedImages,
                collectionIds: collectionIds,
                providerLabel: "\(provider.rawValue):\(model.isEmpty ? "default" : model)"
            )
        } catch {
            return nil
        }
    }

    // MARK: - Apple MapKit 免費查證地址與經緯度

    func enrichWithMapKit(_ item: SavedItem) async -> SavedItem {
        let allowed = ["美食餐廳", "旅遊景點", "伴手禮購物", "待分類", "其他"].contains(item.category)
        guard allowed else { return item }

        let existingPlace = item.placeInfo
        let needsGeo = existingPlace?.latitude == nil || existingPlace?.longitude == nil
        let needsAddress = (existingPlace?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let needsContact = (existingPlace?.contactInfo ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let needsName = (item.originalName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard needsGeo || needsAddress || needsContact || needsName else { return item }
        if !item.subItems.isEmpty && existingPlace?.address == nil && existingPlace?.contactInfo == nil {
            return item
        }

        // 建立正向（店名／原名）與反向（地址／電話）多組查詢詞
        var queries: [String] = []
        let regionSuffix = [item.city, item.country].compactMap { $0 }.joined(separator: " ")

        if let orig = item.originalName?.trimmingCharacters(in: .whitespacesAndNewlines), !orig.isEmpty {
            queries.append(regionSuffix.isEmpty ? orig : "\(orig) \(regionSuffix)")
        }
        let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty, !["未命名收藏", "照片／截圖收藏"].contains(cleanTitle) {
            queries.append(regionSuffix.isEmpty ? cleanTitle : "\(cleanTitle) \(regionSuffix)")
        }
        if let addr = existingPlace?.address?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
            queries.append(regionSuffix.isEmpty ? addr : "\(addr) \(regionSuffix)")
        }
        if let whereToBuy = item.souvenirInfo?.whereToBuy?.trimmingCharacters(in: .whitespacesAndNewlines), !whereToBuy.isEmpty {
            queries.append(regionSuffix.isEmpty ? whereToBuy : "\(whereToBuy) \(regionSuffix)")
        }
        if let contact = existingPlace?.contactInfo?.trimmingCharacters(in: .whitespacesAndNewlines), !contact.isEmpty {
            let phoneOnly = contact.components(separatedBy: "/").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? contact
            if phoneOnly.range(of: #"\d{6,}"#, options: .regularExpression) != nil {
                if let addr = existingPlace?.address?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
                    queries.append([phoneOnly, addr, regionSuffix].filter { !$0.isEmpty }.joined(separator: " "))
                }
                queries.append(regionSuffix.isEmpty ? phoneOnly : "\(phoneOnly) \(regionSuffix)")
                queries.append(phoneOnly)
            }
        }

        var seenQueries = Set<String>()
        let uniqueQueries = queries.filter { !$0.isEmpty && seenQueries.insert($0).inserted }
        guard !uniqueQueries.isEmpty else { return item }

        var matchedMapItem: MKMapItem?
        for q in uniqueQueries.prefix(5) {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = q
            let search = MKLocalSearch(request: request)
            if let response = try? await search.start(), !response.mapItems.isEmpty {
                if let best = selectBestMapItem(from: Array(response.mapItems.prefix(5)), item: item) {
                    matchedMapItem = best
                    break
                }
            }
        }
        var updated = item
        var place = updated.placeInfo ?? PlaceInfo()

        if let first = matchedMapItem {
            if needsGeo {
                let coord = first.placemark.coordinate
                place.latitude = coord.latitude
                place.longitude = coord.longitude
                updated.fieldProvenance["coordinates"] = "verified_supplement"
            }

            if (place.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parts = [
                    first.placemark.administrativeArea,
                    first.placemark.locality,
                    first.placemark.thoroughfare,
                    first.placemark.subThoroughfare
                ].compactMap { $0 }
                if !parts.isEmpty {
                    place.address = parts.joined(separator: " ")
                    updated.fieldProvenance["address"] = "verified_supplement"
                }
            }

            if (place.contactInfo ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let phone = first.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
                let web = first.url?.absoluteString
                let contactParts = [phone, web].compactMap { $0 }.filter { !$0.isEmpty }
                if !contactParts.isEmpty {
                    place.contactInfo = contactParts.joined(separator: " / ")
                    updated.fieldProvenance["contactInfo"] = "verified_supplement"
                }
            }

            if let poiName = first.name?.trimmingCharacters(in: .whitespacesAndNewlines), !poiName.isEmpty {
                if (updated.originalName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    updated.originalName = poiName
                    updated.title = poiName
                } else if ["未命名收藏", "照片／截圖收藏"].contains(updated.title) || updated.title.count <= 4 {
                    updated.title = poiName
                }
                if updated.detailedGuide.contains("- **店名／名稱**：") {
                    updated.detailedGuide = updated.detailedGuide.replacingOccurrences(
                        of: #"- \*\*店名／名稱\*\*：[^\n]+"#,
                        with: "- **店名／名稱**：\(poiName)",
                        options: .regularExpression
                    )
                }
            }

            if (updated.country ?? "").isEmpty, let c = first.placemark.country, !c.isEmpty {
                updated.country = c
            }
            if (updated.city ?? "").isEmpty, let city = first.placemark.locality ?? first.placemark.administrativeArea, !city.isEmpty {
                updated.city = city
            }
            if updated.category == "待分類", let poiCat = first.pointOfInterestCategory {
                if [.restaurant, .cafe, .bakery, .brewery, .winery, .foodMarket].contains(poiCat) {
                    updated.category = "美食餐廳"
                } else if [.store].contains(poiCat) {
                    updated.category = "伴手禮購物"
                } else if [.park, .museum, .nationalPark, .beach, .aquarium, .zoo, .theater].contains(poiCat) {
                    updated.category = "旅遊景點"
                }
            }
        }

        // 若 MapKit 後仍缺座標、地址、聯絡方式或營業時間，使用免費 OpenStreetMap Nominatim 交叉補齊
        let stillNeedsGeo = place.latitude == nil || place.longitude == nil
        let stillNeedsAddr = (place.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let stillNeedsContact = (place.contactInfo ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let stillNeedsHours = (place.openingHours ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if stillNeedsGeo || stillNeedsAddr || stillNeedsContact || stillNeedsHours {
            if let osm = await fetchOpenStreetMapSupplement(queries: uniqueQueries) {
                if stillNeedsGeo, let lat = osm.lat, let lon = osm.lon {
                    place.latitude = lat
                    place.longitude = lon
                    updated.fieldProvenance["coordinates"] = "verified_supplement"
                }
                if stillNeedsAddr, let addr = osm.address, !addr.isEmpty {
                    place.address = addr
                    updated.fieldProvenance["address"] = "verified_supplement"
                }
                if stillNeedsContact, let contact = osm.contact, !contact.isEmpty {
                    place.contactInfo = contact
                    updated.fieldProvenance["contactInfo"] = "verified_supplement"
                }
                if stillNeedsHours, let hours = osm.hours, !hours.isEmpty {
                    place.openingHours = hours
                    updated.fieldProvenance["openingHours"] = "verified_supplement"
                }
                if (updated.originalName ?? "").isEmpty, let name = osm.name, !name.isEmpty {
                    updated.originalName = name
                    if ["未命名收藏", "照片／截圖收藏"].contains(updated.title) || updated.title.count <= 4 {
                        updated.title = name
                    }
                }
            }
        }

        // 若 MapKit + Nominatim 後仍缺座標、地址或店名，使用免費 Photon（OSM 開源模糊搜尋）補齊
        let finalNeedsGeo = place.latitude == nil || place.longitude == nil
        let finalNeedsAddr = (place.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let finalNeedsName = (updated.originalName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if finalNeedsGeo || finalNeedsAddr || finalNeedsName {
            if let photon = await fetchPhotonSupplement(queries: uniqueQueries, knownCountry: updated.country) {
                if finalNeedsGeo, let lat = photon.lat, let lon = photon.lon {
                    place.latitude = lat
                    place.longitude = lon
                    updated.fieldProvenance["coordinates"] = "verified_supplement"
                }
                if finalNeedsAddr, let addr = photon.address, !addr.isEmpty {
                    place.address = addr
                    updated.fieldProvenance["address"] = "verified_supplement"
                }
                if finalNeedsName, let name = photon.name, !name.isEmpty {
                    updated.originalName = name
                    if ["未命名收藏", "照片／截圖收藏"].contains(updated.title) || updated.title.count <= 4 {
                        updated.title = name
                    }
                }
                if (updated.country ?? "").isEmpty, let c = photon.country, !c.isEmpty {
                    updated.country = c
                }
                if (updated.city ?? "").isEmpty, let city = photon.city, !city.isEmpty {
                    updated.city = city
                }
            }
        }

        updated.placeInfo = place
        return updated
    }

    private func fetchPhotonSupplement(
        queries: [String],
        knownCountry: String?
    ) async -> (name: String?, address: String?, country: String?, city: String?, lat: Double?, lon: Double?)? {
        let countryFilter = (knownCountry ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for q in queries.prefix(2) {
            guard let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://photon.komoot.io/api/?q=\(encoded)&limit=3") else {
                continue
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            req.setValue("CollistApp/1.0 (https://github.com/vocatty/luzang)", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = root["features"] as? [[String: Any]],
                  !features.isEmpty else {
                continue
            }
            let picked = features.first { feat in
                guard !countryFilter.isEmpty,
                      let props = feat["properties"] as? [String: Any],
                      let c = (props["country"] as? String)?.lowercased() else {
                    return true
                }
                return c.contains(countryFilter) || countryFilter.contains(c)
            } ?? features.first

            guard let feature = picked else { continue }
            let props = feature["properties"] as? [String: Any]
            let geom = feature["geometry"] as? [String: Any]
            let coords = geom?["coordinates"] as? [Double]
            let lon = coords?.first
            let lat = coords?.count ?? 0 >= 2 ? coords?[1] : nil

            let name = (props?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let country = (props?["country"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let city = ((props?["city"] as? String) ?? (props?["state"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
            let addrParts = [
                props?["state"] as? String,
                props?["city"] as? String,
                props?["street"] as? String,
                props?["housenumber"] as? String
            ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let address = addrParts.isEmpty ? nil : addrParts.joined(separator: " ")
            return (name, address, country, city, lat, lon)
        }
        return nil
    }

    private func callGeminiEndpoint(endpoint: URL, apiKey: String, body: [String: Any]) async throws -> String {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return ""
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let cands = json?["candidates"] as? [[String: Any]]
        let content = cands?.first?["content"] as? [String: Any]
        let respParts = content?["parts"] as? [[String: Any]]
        return respParts?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
    }

    private func fetchOpenStreetMapSupplement(queries: [String]) async -> (name: String?, address: String?, contact: String?, hours: String?, lat: Double?, lon: Double?)? {
        for q in queries.prefix(2) {
            guard let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=1&extratags=1&namedetails=1&limit=3&q=\(encoded)") else {
                continue
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            req.setValue("CollistApp/1.0 (https://github.com/vocatty/luzang)", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let hit = list.first else {
                continue
            }
            let lat = (hit["lat"] as? String).flatMap(Double.init)
            let lon = (hit["lon"] as? String).flatMap(Double.init)
            let name = (hit["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let addr = (hit["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let extras = hit["extratags"] as? [String: Any]
            let phone = (extras?["phone"] as? String) ?? (extras?["contact:phone"] as? String)
            let web = (extras?["website"] as? String) ?? (extras?["contact:website"] as? String)
            let contactParts = [phone, web].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let hours = (extras?["opening_hours"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (name, addr, contactParts.isEmpty ? nil : contactParts.joined(separator: " / "), hours, lat, lon)
        }
        return nil
    }

    private func selectBestMapItem(from candidates: [MKMapItem], item: SavedItem) -> MKMapItem? {
        let knownCountry = (item.country ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let knownCity = (item.city ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let knownPhoneDigits = (item.placeInfo?.contactInfo ?? "").filter { $0.isNumber }
        let knownAddress = (item.placeInfo?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var bestItem: MKMapItem?
        var bestScore = Int.min

        for cand in candidates {
            var score = 0
            let candCountry = (cand.placemark.country ?? "").lowercased()
            let candCity = (cand.placemark.locality ?? cand.placemark.administrativeArea ?? "").lowercased()
            let candPhoneDigits = (cand.phoneNumber ?? "").filter { $0.isNumber }
            let candStreet = (cand.placemark.thoroughfare ?? "").lowercased()

            if !knownCountry.isEmpty && !candCountry.isEmpty {
                if candCountry.contains(knownCountry) || knownCountry.contains(candCountry) {
                    score += 3
                } else {
                    score -= 4
                }
            }
            if !knownCity.isEmpty && !candCity.isEmpty {
                if candCity.contains(knownCity) || knownCity.contains(candCity) {
                    score += 2
                }
            }
            if knownPhoneDigits.count >= 6 && candPhoneDigits.count >= 6 {
                if knownPhoneDigits.suffix(6) == candPhoneDigits.suffix(6) {
                    score += 6
                }
            }
            if !knownAddress.isEmpty && !candStreet.isEmpty && knownAddress.contains(candStreet) {
                score += 3
            }
            if cand.name != nil { score += 1 }

            if score > bestScore {
                bestScore = score
                bestItem = cand
            }
        }
        return bestScore >= 0 ? bestItem : nil
    }

    // MARK: - Helpers

    private func tryStatelessBackend(
        backendBase: String,
        url: String?,
        pastedText: String?,
        archivedImages: [ArchivedImage],
        collectionIds: [String],
        settings: AppSettings
    ) async -> SavedItem? {
        guard let endpoint = URL(string: "\(backendBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/ingest") else {
            return nil
        }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let apiKey = KeychainHelper.load(key: "ai_api_key_\(settings.aiProvider.rawValue)")
        let imgPayload: [[String: String]] = archivedImages.compactMap { img in
            guard let du = img.dataUrl else { return nil }
            return ["fileName": img.fileName, "mimeType": img.mimeType, "dataUrl": du]
        }
        let aiConfig: [String: Any] = [
            "provider": settings.aiProvider.rawValue,
            "apiKey": apiKey.isEmpty ? NSNull() : (apiKey as Any),
            "model": settings.aiModel.isEmpty ? NSNull() : (settings.aiModel as Any),
            "baseUrl": settings.customAIBaseUrl.isEmpty ? NSNull() : (settings.customAIBaseUrl as Any)
        ]
        let body: [String: Any] = [
            "url": url.map { $0 as Any } ?? NSNull(),
            "pastedText": pastedText.map { $0 as Any } ?? NSNull(),
            "images": imgPayload,
            "collectionIds": collectionIds,
            "enableGeocode": true,
            "aiConfig": aiConfig
        ]
        guard let encoded = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        req.httpBody = encoded

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        struct Wrapper: Decodable { let item: SavedItem }
        return try? JSONDecoder().decode(Wrapper.self, from: data).item
    }

    private func fetchLightweightWebMetadata(url: String?) async -> (title: String?, description: String?, imageUrl: String?, videoUrl: String?, author: String?, incomplete: Bool) {
        guard let raw = url, let parsed = URL(string: raw) else { return (nil, nil, nil, nil, nil, false) }
        var req = URLRequest(url: parsed)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .unicode) else {
            return (nil, nil, nil, nil, extractAuthorFromURL(parsed), true)
        }
        let jsonLD = extractJSONLDMetadata(in: html)
        let rawTitle = extractMetaContent(in: html, property: "og:title")
            ?? jsonLD.name
            ?? firstRegexMatch(in: html, pattern: #"<title[^>]*>([^<]+)</title>"#)
        let rawDesc = extractMetaContent(in: html, property: "og:description")
            ?? extractMetaContent(in: html, name: "description")
            ?? jsonLD.description
        let rawImage = extractMetaContent(in: html, property: "og:image")
        let rawVideo = extractMetaContent(in: html, property: "og:video:secure_url")
            ?? extractMetaContent(in: html, property: "og:video:url")
            ?? extractMetaContent(in: html, property: "og:video")
            ?? jsonLD.contentUrl
            ?? firstRegexMatch(in: html, pattern: #"<video[^>]+src=["']([^"']+\.mp4[^"']*)["']"#)
            ?? extractEmbeddedVideoURL(in: html)

        let title = rawTitle.map { decodeHTMLEntities($0) }
        var desc = rawDesc.map { decodeHTMLEntities($0) }
        if let extraLD = jsonLD.extraText, !extraLD.isEmpty {
            desc = [desc, extraLD].compactMap { $0 }.joined(separator: "\n")
        }
        let imageUrl = rawImage.map { decodeHTMLEntities($0) }
        let videoUrl = rawVideo.map { decodeHTMLEntities($0) }
        let author = extractAuthorFromURL(parsed) ?? jsonLD.author ?? extractAuthorFromTitle(title)

        let host = parsed.host?.lowercased() ?? ""
        let isRestricted = ["instagram.com", "threads.net", "threads.com", "tiktok.com", "facebook.com", "fb.watch", "x.com", "twitter.com", "xiaohongshu.com", "xhslink.com"].contains { host.contains($0) }
        if host.contains("youtube.com") || host.contains("youtu.be") {
            let captions = await extractYouTubeCaptions(from: html)
            if !captions.isEmpty {
                desc = [desc, "【影片字幕重點】\n\(captions)"].compactMap { $0 }.joined(separator: "\n\n")
            }
        } else if !isRestricted {
            let bodyExcerpt = extractPlainBodyExcerpt(from: html)
            if !bodyExcerpt.isEmpty {
                desc = [desc, bodyExcerpt].compactMap { $0 }.joined(separator: "\n")
            }
        }
        return (title, desc, imageUrl, videoUrl, author, isRestricted && (desc?.count ?? 0) < 80)
    }

    private func extractJSONLDMetadata(in html: String) -> (name: String?, description: String?, contentUrl: String?, author: String?, extraText: String?) {
        guard let regex = try? NSRegularExpression(pattern: #"<script[^>]+type=["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#, options: [.caseInsensitive]) else {
            return (nil, nil, nil, nil, nil)
        }
        let range = NSRange(html.startIndex..., in: html)
        var name: String?
        var description: String?
        var contentUrl: String?
        var author: String?
        var extras: [String] = []

        func inspect(_ obj: Any) {
            if let arr = obj as? [Any] {
                for item in arr { inspect(item) }
                return
            }
            guard let dict = obj as? [String: Any] else { return }
            if name == nil, let v = dict["name"] as? String, !v.isEmpty { name = v }
            if description == nil, let v = dict["description"] as? String, !v.isEmpty { description = v }
            if let v = dict["caption"] as? String, !v.isEmpty, v != description { extras.append(v) }
            if let v = dict["transcript"] as? String, !v.isEmpty { extras.append("【影片逐字稿】\(v)") }
            if contentUrl == nil, let v = dict["contentUrl"] as? String, v.hasPrefix("http") { contentUrl = v }
            if author == nil {
                if let a = dict["author"] as? [String: Any], let n = a["name"] as? String, !n.isEmpty {
                    author = n
                } else if let a = dict["author"] as? String, !a.isEmpty {
                    author = a
                }
            }
            if let loc = dict["locationCreated"] as? [String: Any], let n = loc["name"] as? String, !n.isEmpty {
                extras.append("【拍攝地點】\(n)")
            }
            if let graph = dict["@graph"] { inspect(graph) }
        }

        for match in regex.matches(in: html, range: range).prefix(6) where match.numberOfRanges > 1 {
            guard let r = Range(match.range(at: 1), in: html) else { continue }
            let rawJson = String(html[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = rawJson.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                inspect(obj)
            }
        }
        let extraText = extras.isEmpty ? nil : String(extras.joined(separator: "\n").prefix(1200))
        return (name, description, contentUrl, author, extraText)
    }

    private func extractEmbeddedVideoURL(in html: String) -> String? {
        let patterns = [
            #""video_url"\s*:\s*"(https?:[^"]+)""#,
            #""playAddr"\s*:\s*"(https?:[^"]+)""#,
            #""downloadAddr"\s*:\s*"(https?:[^"]+)""#,
            #"\\"video_url\\"\s*:\s*\\"(https?:[^"\\]+)\\""#
        ]
        for pat in patterns {
            if let raw = firstRegexMatch(in: html, pattern: pat) {
                let unescaped = raw
                    .replacingOccurrences(of: "\\u0026", with: "&")
                    .replacingOccurrences(of: "\\/", with: "/")
                if unescaped.hasPrefix("http") {
                    return unescaped
                }
            }
        }
        return nil
    }

    private func downloadTemporaryShortVideo(from urlString: String) async -> URL? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 18
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              !data.isEmpty, data.count <= 22 * 1024 * 1024 else {
            return nil
        }
        let mime = (resp as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
        if !mime.isEmpty && !mime.contains("video") && !mime.contains("octet-stream") && !urlString.lowercased().contains(".mp4") {
            return nil
        }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("luzang_sv_\(UUID().uuidString).mp4")
        guard (try? data.write(to: tempURL)) != nil else { return nil }
        return tempURL
    }

    private func extractKeyframesFromVideo(at videoURL: URL, maxFrames: Int) -> [Data] {
        let asset = AVURLAsset(url: videoURL)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)

        var frames: [Data] = []
        let dynamicCount = min(max(3, maxFrames), max(3, Int(ceil(duration / 4.0))))
        for idx in 0..<dynamicCount {
            let ratio: Double
            if dynamicCount == 1 {
                ratio = 0.25
            } else {
                ratio = 0.05 + (0.87 * Double(idx) / Double(dynamicCount - 1))
            }
            let time = CMTime(seconds: duration * ratio, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil),
               let data = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.72) {
                frames.append(data)
            }
        }
        return frames
    }

    private func transcribeVideoSpeech(from videoURL: URL, hintText: String) async -> String {
        let currentStatus = SFSpeechRecognizer.authorizationStatus()
        let authorized: Bool
        if currentStatus == .authorized {
            authorized = true
        } else if currentStatus == .notDetermined {
            authorized = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        } else {
            authorized = false
        }
        guard authorized else { return "" }

        let supported = SFSpeechRecognizer.supportedLocales()
        var orderedLocales: [Locale] = []
        var seenIds = Set<String>()

        func appendLocaleIfSupported(_ locale: Locale) {
            let id = locale.identifier
            if supported.contains(locale) {
                if seenIds.insert(id).inserted { orderedLocales.append(locale) }
                return
            }
            let langCode = locale.language.languageCode?.identifier ?? ""
            if !langCode.isEmpty,
               let matched = supported.first(where: { ($0.language.languageCode?.identifier ?? "") == langCode }) {
                if seenIds.insert(matched.identifier).inserted { orderedLocales.append(matched) }
            }
        }

        let trimmedHint = hintText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHint.isEmpty {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(trimmedHint.prefix(600)))
            let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
                .sorted { $0.value > $1.value }
            for (lang, confidence) in hypotheses where confidence >= 0.15 {
                let rawCode = lang.rawValue
                if rawCode == "zh-Hant" {
                    appendLocaleIfSupported(Locale(identifier: "zh-TW"))
                    appendLocaleIfSupported(Locale(identifier: "zh-HK"))
                } else if rawCode == "zh-Hans" {
                    appendLocaleIfSupported(Locale(identifier: "zh-CN"))
                } else {
                    appendLocaleIfSupported(Locale(identifier: rawCode))
                }
            }
        }

        appendLocaleIfSupported(Locale.current)
        for pref in Locale.preferredLanguages.prefix(3) {
            appendLocaleIfSupported(Locale(identifier: pref))
        }
        for fallbackId in ["zh-TW", "ja-JP", "ko-KR", "en-US", "th-TH", "vi-VN", "fr-FR", "es-ES", "de-DE", "it-IT", "id-ID"] {
            appendLocaleIfSupported(Locale(identifier: fallbackId))
        }

        let availableRecognizers = orderedLocalizers(from: orderedLocales)
        var bestResult = ""
        for recognizer in availableRecognizers.prefix(2) {
            let transcript = await runSpeechRecognition(videoURL: videoURL, recognizer: recognizer, timeoutSeconds: 22)
            if transcript.count > bestResult.count {
                bestResult = transcript
            }
            if bestResult.count >= 12 {
                break
            }
        }
        return bestResult
    }

    private func orderedLocalizers(from locales: [Locale]) -> [SFSpeechRecognizer] {
        var list: [SFSpeechRecognizer] = []
        for loc in locales {
            if let rec = SFSpeechRecognizer(locale: loc), rec.isAvailable {
                list.append(rec)
            }
            if list.count >= 4 { break }
        }
        return list
    }

    private func runSpeechRecognition(videoURL: URL, recognizer: SFSpeechRecognizer, timeoutSeconds: TimeInterval) async -> String {
        let request = SFSpeechURLRecognitionRequest(url: videoURL)
        request.shouldReportPartialResults = false
        request.taskHint = .dictation

        return await withCheckedContinuation { cont in
            let lock = NSLock()
            var finished = false
            var task: SFSpeechRecognitionTask?

            func finishOnce(_ text: String) {
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                cont.resume(returning: text)
            }

            task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    finishOnce(String(result.bestTranscription.formattedString.prefix(1400)))
                } else if error != nil {
                    finishOnce(String((result?.bestTranscription.formattedString ?? "").prefix(1400)))
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                task?.cancel()
                finishOnce("")
            }
        }
    }

    private func extractYouTubeCaptions(from html: String) async -> String {
        guard let baseUrlRaw = firstRegexMatch(in: html, pattern: #""captionTracks":\[\{"baseUrl":"([^"]+)""#) else {
            return ""
        }
        let cleanUrlStr = baseUrlRaw
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "\\/", with: "/")
        guard let url = URL(string: cleanUrlStr),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let xml = String(data: data, encoding: .utf8) else {
            return ""
        }
        guard let textRegex = try? NSRegularExpression(pattern: #"<text[^>]*>([^<]+)</text>"#) else { return "" }
        let range = NSRange(xml.startIndex..., in: xml)
        var lines: [String] = []
        for m in textRegex.matches(in: xml, range: range).prefix(60) where m.numberOfRanges > 1 {
            if let r = Range(m.range(at: 1), in: xml) {
                let s = decodeHTMLEntities(String(xml[r]))
                if !s.isEmpty { lines.append(s) }
            }
        }
        return String(lines.joined(separator: " ").prefix(1400))
    }

    private func extractAuthorFromURL(_ url: URL) -> String? {
        let path = url.path
        if let m = firstRegexMatch(in: path, pattern: #"/@([A-Za-z0-9._-]+)"#) {
            return "@\(m)"
        }
        return nil
    }

    private func extractAuthorFromTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        if let handle = firstRegexMatch(in: title, pattern: #"(@[A-Za-z0-9._-]+)"#) {
            return handle
        }
        if let name = firstRegexMatch(in: title, pattern: #"^([^:：\n]{2,30})\s*(?:在\s*Instagram|on\s*Instagram|在\s*Facebook|on\s*Facebook)"#) {
            return name.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func prioritizeAuthorLines(in text: String, author: String?) -> String {
        guard let author, !author.isEmpty else { return text }
        let cleanHandle = author.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let lines = text.components(separatedBy: .newlines)
        var authorLines: [String] = []
        var otherLines: [String] = []
        for (idx, line) in lines.enumerated() {
            if line.localizedCaseInsensitiveContains(cleanHandle) {
                authorLines.append("【發帖人優先】\(line)")
                if idx + 1 < lines.count {
                    let next = lines[idx + 1].trimmingCharacters(in: .whitespaces)
                    if !next.isEmpty && !next.localizedCaseInsensitiveContains(cleanHandle) {
                        authorLines.append("【發帖人補充】\(next)")
                    }
                }
            } else {
                otherLines.append(line)
            }
        }
        return (authorLines + otherLines).joined(separator: "\n")
    }

    private func extractPlainBodyExcerpt(from html: String) -> String {
        guard let pRegex = try? NSRegularExpression(pattern: #"<p\b[^>]*>([\s\S]{15,600}?)</p>"#, options: [.caseInsensitive]) else {
            return ""
        }
        let range = NSRange(html.startIndex..., in: html)
        var paragraphs: [String] = []
        for match in pRegex.matches(in: html, range: range).prefix(12) where match.numberOfRanges > 1 {
            guard let r = Range(match.range(at: 1), in: html) else { continue }
            let stripped = String(html[r])
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            let decoded = decodeHTMLEntities(stripped)
            if decoded.count >= 12 {
                paragraphs.append(decoded)
            }
        }
        return String(paragraphs.joined(separator: "\n").prefix(1200))
    }

    private func extractMetaContent(in html: String, property: String? = nil, name: String? = nil) -> String? {
        let attr = property != nil ? "property" : "name"
        let key = NSRegularExpression.escapedPattern(for: property ?? name ?? "")
        let p1 = "<meta[^>]+\\b\(attr)=[\"']\(key)[\"'][^>]+\\bcontent=[\"']([^\"']+)[\"']"
        let p2 = "<meta[^>]+\\bcontent=[\"']([^\"']+)[\"'][^>]+\\b\(attr)=[\"']\(key)[\"']"
        return firstRegexMatch(in: html, pattern: p1) ?? firstRegexMatch(in: html, pattern: p2)
    }

    private func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")

        if let hexRegex = try? NSRegularExpression(pattern: #"&#x([0-9A-Fa-f]+);"#) {
            let matches = hexRegex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for m in matches where m.numberOfRanges > 1 {
                if let fullR = Range(m.range, in: result),
                   let hexR = Range(m.range(at: 1), in: result),
                   let code = UInt32(result[hexR], radix: 16),
                   let scalar = UnicodeScalar(code) {
                    result.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        if let decRegex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let matches = decRegex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for m in matches where m.numberOfRanges > 1 {
                if let fullR = Range(m.range, in: result),
                   let decR = Range(m.range(at: 1), in: result),
                   let code = UInt32(result[decR]),
                   let scalar = UnicodeScalar(code) {
                    result.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildLocalRuleItem(
        url: String?,
        platform: String,
        webTitle: String?,
        scrapeIncomplete: Bool,
        combinedText: String,
        archivedImages: [ArchivedImage],
        collectionIds: [String]
    ) -> SavedItem {
        let lower = combinedText.lowercased()
        let category: String
        if ["伴手禮", "名產", "餅乾", "必買", "退稅", "機場", "購物", "逛街", "藥妝", "免稅", "souvenir", "shopping", "🛍"].contains(where: { lower.contains($0) }) {
            category = "伴手禮購物"
        } else if ["拉麵", "燒肉", "壽司", "美食", "餐廳", "咖啡", "甜點", "必吃", "營業時間", "小吃", "酒吧", "早午餐", "🍽", "🍜", "🍣", "☕", "🍰"].contains(where: { lower.contains($0) }) {
            category = "美食餐廳"
        } else if ["食譜", "食材", "做法", "料理", "食譜分享", "煮法", "recipe", "🍳"].contains(where: { lower.contains($0) }) {
            category = "食譜料理"
        } else if ["景點", "神社", "行程", "飯店", "住宿", "門票", "賞櫻", "賞楓", "旅遊", "旅行", "自由行", "攻略", "travel", "trip", "✈️", "🧳"].contains(where: { lower.contains($0) }) {
            category = "旅遊景點"
        } else {
            category = "待分類"
        }

        let cityPairs: [(String, String, String)] = [
            ("東京", "東京", "日本"), ("tokyo", "東京", "日本"), ("銀座", "東京", "日本"), ("ginza", "東京", "日本"),
            ("新宿", "東京", "日本"), ("shinjuku", "東京", "日本"), ("澀谷", "東京", "日本"), ("shibuya", "東京", "日本"), ("淺草", "東京", "日本"),
            ("京都", "京都", "日本"), ("kyoto", "京都", "日本"), ("大阪", "大阪", "日本"), ("osaka", "大阪", "日本"),
            ("北海道", "北海道", "日本"), ("hokkaido", "北海道", "日本"), ("札幌", "札幌", "日本"), ("sapporo", "札幌", "日本"),
            ("沖繩", "沖繩", "日本"), ("okinawa", "沖繩", "日本"), ("福岡", "福岡", "日本"), ("fukuoka", "福岡", "日本"), ("名古屋", "名古屋", "日本"),
            ("首爾", "首爾", "韓國"), ("seoul", "首爾", "韓國"), ("釜山", "釜山", "韓國"), ("busan", "釜山", "韓國"), ("濟州", "濟州", "韓國"),
            ("台北", "台北", "台灣"), ("taipei", "台北", "台灣"), ("台中", "台中", "台灣"), ("台南", "台南", "台灣"), ("高雄", "高雄", "台灣"),
            ("曼谷", "曼谷", "泰國"), ("bangkok", "曼谷", "泰國"), ("清邁", "清邁", "泰國"), ("chiang mai", "清邁", "泰國"), ("普吉", "普吉", "泰國"),
            ("胡志明", "胡志明", "越南"), ("ho chi minh", "胡志明", "越南"), ("saigon", "胡志明", "越南"),
            ("河內", "河內", "越南"), ("hanoi", "河內", "越南"), ("峴港", "峴港", "越南"), ("da nang", "峴港", "越南"),
            ("富國島", "富國島", "越南"), ("phu quoc", "富國島", "越南"), ("會安", "會安", "越南"), ("hoi an", "會安", "越南"),
            ("新加坡", "新加坡", "新加坡"), ("singapore", "新加坡", "新加坡"), ("香港", "香港", "香港"), ("澳門", "澳門", "澳門"),
            ("吉隆坡", "吉隆坡", "馬來西亞"), ("kuala lumpur", "吉隆坡", "馬來西亞"), ("峇里島", "峇里島", "印尼"), ("bali", "峇里島", "印尼"),
            ("巴黎", "巴黎", "法國"), ("paris", "巴黎", "法國"), ("倫敦", "倫敦", "英國"), ("london", "倫敦", "英國"),
            ("紐約", "紐約", "美國"), ("new york", "紐約", "美國"), ("雪梨", "雪梨", "澳洲"), ("sydney", "雪梨", "澳洲")
        ]
        var detectedCity: String?
        var detectedCountry: String?
        for (keyword, city, country) in cityPairs where lower.contains(keyword) {
            detectedCity = city
            detectedCountry = country
            break
        }
        if detectedCountry == nil {
            let countryPairs: [(String, String)] = [
                ("日本", "日本"), ("japan", "日本"),
                ("越南", "越南"), ("vietnam", "越南"), ("việt nam", "越南"),
                ("韓國", "韓國"), ("korea", "韓國"),
                ("台灣", "台灣"), ("臺灣", "台灣"), ("taiwan", "台灣"),
                ("泰國", "泰國"), ("thailand", "泰國"),
                ("馬來西亞", "馬來西亞"), ("malaysia", "馬來西亞"),
                ("印尼", "印尼"), ("indonesia", "印尼"),
                ("法國", "法國"), ("france", "法國"),
                ("英國", "英國"), ("uk", "英國"),
                ("義大利", "義大利"), ("italy", "義大利"),
                ("美國", "美國"), ("usa", "美國"),
                ("澳洲", "澳洲"), ("australia", "澳洲")
            ]
            for (kw, country) in countryPairs where lower.contains(kw) {
                detectedCountry = country
                break
            }
        }

        // Apple NaturalLanguage 命名實體辨識（輔助偵測地名與店家／品牌名）
        let ner = extractNamedEntities(from: combinedText)
        if detectedCity == nil, let nerPlace = ner.places.first, nerPlace.count >= 2, nerPlace.count <= 20 {
            if let mapped = cityPairs.first(where: { nerPlace.lowercased().contains($0.0) }) {
                detectedCity = mapped.1
                detectedCountry = detectedCountry ?? mapped.2
            }
        }

        let meaningfulLines = combinedText
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isScreenshotNoiseLine($0) }

        let storeHintKeywords = ["co., ltd", "ltd", "bureau", "exchange", "changer", "restaurant", "cafe", "coffee", "ramen", "hotel", "market", "店", "餐廳", "料理", "咖啡", "拉麵", "燒肉", "居酒屋", "神社", "寺", "公園", "博物館", "飯店", "酒店", "換匯", "銀行", "藥妝", "百貨"]
        let storeCandidateLine = meaningfulLines.first(where: { line in
            let lower = line.lowercased()
            return line.count >= 3 && line.count <= 50 && storeHintKeywords.contains(where: { lower.contains($0) })
        })
        let topicFromAuthorHeader = extractTopicFromAuthorLine(in: combinedText)
        let firstUsefulLine = meaningfulLines.first(where: { $0.count >= 3 }) ?? meaningfulLines.first

        let fallbackCandidate = storeCandidateLine
            ?? ner.orgs.first(where: { !isNoiseOrganization($0) })
            ?? topicFromAuthorHeader
            ?? firstUsefulLine

        let rawTitle = webTitle
            ?? fallbackCandidate.map { String($0.prefix(60)) }
            ?? (archivedImages.isEmpty ? (url ?? "未命名收藏") : "照片／截圖收藏")
        let title = cleanSocialTitle(rawTitle)

        let originalName = extractOriginalName(from: title + "\n" + String(combinedText.prefix(400)))
            ?? storeCandidateLine.flatMap { isLikelyForeignStoreName($0) ? $0 : nil }
            ?? ner.orgs.first(where: { !isNoiseOrganization($0) })
        let payment = firstRegexMatch(in: combinedText, pattern: #"(?:付款方式|支付方式)[：:]\s*([^\n]+)"#)
            ?? firstRegexMatch(in: combinedText, pattern: #"(只收現金|僅收現金|可刷卡[^\n，,。)）;；]*|支援\s*(?:刷卡|Suica|ICOCA|PayPay|Apple Pay)[^\n，,。)）;；]*)"#)
        let seasonal = firstRegexMatch(in: combinedText, pattern: #"(?:適合季節|限定期間|季節限定|期間限定)[：:]\s*([^\n]+)"#)
            ?? firstRegexMatch(in: combinedText, pattern: #"((?:春|夏|秋|冬|櫻花|楓葉|草莓|期間|季節|數量)限定[^\n，,。)）;；]*)"#)
        let address = firstRegexMatch(in: combinedText, pattern: #"(?:地址|住所|地點)[：:]\s*([^\n]+)"#)
            ?? firstRegexMatch(in: combinedText, pattern: #"📍\s*([^\n]+)"#)
        let hours = firstRegexMatch(in: combinedText, pattern: #"(?:營業時間|開放時間)[：:]\s*([^\n]+)"#)
            ?? firstRegexMatch(in: combinedText, pattern: #"⏰\s*([^\n]+)"#)
        let contact = extractContactInfo(from: combinedText, author: nil)
        let price = firstRegexMatch(in: combinedText, pattern: #"(?:價位|售價|價格|門票)[：:]\s*([^\n]+)"#)
            ?? firstRegexMatch(in: combinedText, pattern: #"💰\s*([^\n]+)"#)
        let subItems = extractSubItems(from: combinedText, defaultCategory: category, defaultCity: detectedCity)

        var highlights: [String] = []
        for rawLine in combinedText.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("【") { continue }
            if let first = trimmed.first, ["-", "•", "・", "★", "☆", "✅", "👉", "🔥"].contains(first), trimmed.count > 4 {
                highlights.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
            }
            if highlights.count >= 5 { break }
        }
        if highlights.isEmpty {
            let cleanBody = combinedText
                .replacingOccurrences(of: #"【[^】]+】"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let sentences = cleanBody
                .components(separatedBy: CharacterSet(charactersIn: "。！？\n"))
                .map { cleanSocialTitle($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 8 && !isScreenshotNoiseLine($0) }
            highlights = Array(sentences.prefix(4))
        }

        var warnings: [String] = []
        let warnKeywords = ["只收現金", "僅收現金", "排隊", "預約", "公休", "冷藏", "液體", "肉類", "檢疫", "提早售完", "限量"]
        for kw in warnKeywords {
            if let matchLine = combinedText.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { $0.contains(kw) && $0.count <= 140 }) {
                if !warnings.contains(matchLine) { warnings.append(matchLine) }
            }
            if warnings.count >= 4 { break }
        }

        // 方案 1：精簡條列版（最上方優先列出：店名原文、聯絡方式、營業時間；過濾瀏覽數與來源雜訊）
        var guideLines: [String] = []
        let storeDisplay = originalName ?? title
        guideLines.append("- **店名／名稱**：\(storeDisplay)")
        if let contact {
            guideLines.append("- **聯絡方式**：\(contact)")
        }
        if let hours {
            guideLines.append("- **營業時間**：\(hours)")
        }
        if !subItems.isEmpty {
            guideLines.append("合輯收錄（\(subItems.count) 項）：")
            guideLines.append(contentsOf: subItems.prefix(8).map { "- **\($0.title)**：\($0.summary)" })
        } else if !highlights.isEmpty {
            let extra = highlights.prefix(3).filter { !$0.contains(storeDisplay) }
            guideLines.append(contentsOf: extra.map { "- \($0)" })
        } else if combinedText.isEmpty {
            guideLines.append("- 來源文字較少，可點「補件」貼上貼文或截圖。")
        }
        let guide = guideLines.joined(separator: "\n")
        let compactArchive = combinedText.isEmpty ? nil : String(combinedText.prefix(800))

        var provenance: [String: String] = [:]
        if address != nil { provenance["address"] = "original" }
        if hours != nil { provenance["openingHours"] = "original" }
        if contact != nil { provenance["contactInfo"] = "original" }
        if price != nil { provenance["priceRange"] = "original" }
        if payment != nil { provenance["paymentMethods"] = "original" }
        if seasonal != nil { provenance["seasonalNote"] = "original" }

        let placeInfo = PlaceInfo(
            address: address,
            openingHours: hours,
            contactInfo: contact,
            priceRange: price,
            paymentMethods: payment,
            seasonalNote: seasonal
        )
        let souvenirInfo = category == "伴手禮購物"
            ? SouvenirInfo(whereToBuy: address, priceAndTaxFree: price, paymentMethods: payment, seasonalNote: seasonal)
            : nil

        return SavedItem(
            title: title,
            originalName: originalName,
            category: category,
            country: detectedCountry,
            city: detectedCity,
            collectionIds: collectionIds,
            tags: Array(NSOrderedSet(array: [detectedCountry, detectedCity, category].compactMap { $0 })) as? [String] ?? [],
            completeness: (scrapeIncomplete || combinedText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20) ? "needs_supplement" : "complete",
            supplementReason: (scrapeIncomplete || combinedText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20) ? "目前取得的貼文文字較少，點選下方可一鍵補傳截圖或貼文內容。" : nil,
            detailedGuide: guide,
            highlights: highlights,
            warnings: warnings,
            placeInfo: placeInfo,
            souvenirInfo: souvenirInfo,
            subItems: subItems,
            fieldProvenance: provenance,
            sourceUrl: url,
            sourcePlatform: platform,
            rawArchiveText: compactArchive,
            archivedImages: archivedImages,
            aiProviderUsed: "ios-on-device-free"
        )
    }

    private func extractNamedEntities(from text: String) -> (places: [String], orgs: [String]) {
        let sample = String(text.prefix(1200))
        guard !sample.isEmpty else { return ([], []) }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sample
        var places: [String] = []
        var orgs: [String] = []
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
            let token = String(sample[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 2 else { return true }
            if tag == .placeName, !places.contains(token) {
                places.append(token)
            } else if tag == .organizationName, !orgs.contains(token) {
                orgs.append(token)
            }
            return true
        }
        return (places, orgs)
    }

    private func extractContactInfo(from text: String, author: String?) -> String? {
        var contacts: [String] = []
        if let explicit = firstRegexMatch(in: text, pattern: #"(?:^|\n)\s*(?:電話|TEL|Phone|聯絡方式|聯繫|Email|Mail|LINE|官網)[：:]\s*([^\n]{3,60})"#) {
            let trimmed = explicit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.hasPrefix("\"") && !trimmed.hasPrefix("「") {
                contacts.append(trimmed)
            }
        }
        if let igHandle = firstRegexMatch(in: text, pattern: #"(?:^|\n)\s*(?:IG|Instagram\s*(?:帳號|ID)?)[：:]\s*(@?[A-Za-z0-9._]{2,35})"#) {
            contacts.append(igHandle.hasPrefix("@") ? igHandle : "@\(igHandle)")
        }
        if let email = firstRegexMatch(in: text, pattern: #"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})"#),
           !contacts.contains(where: { $0.contains(email) }) {
            contacts.append(email)
        }
        if let phone = firstRegexMatch(in: text, pattern: #"(\+?\d{1,4}[-\s]?\d{1,4}[-\s]?\d{3,4}[-\s]?\d{3,4})"#),
           phone.filter({ $0.isNumber }).count >= 8,
           !contacts.contains(where: { $0.contains(phone) }) {
            contacts.append(phone)
        }
        if let author, !author.isEmpty, contacts.isEmpty {
            contacts.append(author)
        }
        return contacts.isEmpty ? nil : contacts.prefix(2).joined(separator: " / ")
    }

    private func isScreenshotNoiseLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("【") { return true }
        let lower = trimmed.lowercased()

        // 過濾手機狀態列時間（如 14:13, 03:22）與電量／純數字
        let noiseRegexes = [
            #"^(?:上午|下午|am|pm)?\s*\d{1,2}:\d{2}(?::\d{2})?$"#,
            #"^\d{1,4}%?$"#,
            #"^[\d.,]+\s*[萬千kKmM]?次?(?:瀏覽|觀看|讚|留言|分享|likes?|views?|comments?)$"#,
            #"^(?:▶|♡|♥|•|·|\||<|>)+[\s\d.,]*$"#,
            #"^(?:ĐT|TEL|Tel|電話|手機|聯絡方式)[：:\s]+[\d\s+\-()]+$"#,
            #"^[A-Za-z0-9._-]+\s*(?:>[^0-9\n]{1,25})?\s*\d+\s*(?:秒|分|分鐘|小時|天|週|周|個月|年)(?:前)?$"#,
            #"^(?:回覆|replying to)\s+[A-Za-z0-9._@-]+$"#
        ]
        for pat in noiseRegexes {
            if trimmed.range(of: pat, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }

        let exactUINoise: Set<String> = [
            "串文", "貼文", "最相關", "最相關 <", "查看動態", "查看動態 >", "回覆", "留言", "分享", "追蹤", "追蹤中", "傳送",
            "threads", "@ threads", "@threads", "instagram", "tiktok", "facebook", "youtube", "shorts", "reels", "q", "5g", "4g", "lte", "wi-fi"
        ]
        if exactUINoise.contains(lower) { return true }
        return false
    }

    private func extractTopicFromAuthorLine(in text: String) -> String? {
        for raw in text.split(separator: "\n").prefix(12) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let topic = firstRegexMatch(in: line, pattern: #"^[A-Za-z0-9._-]+\s*>\s*([^\d\n]{2,20})\s*\d+\s*(?:小時|分鐘|天)"#) {
                let clean = topic.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    private func isNoiseOrganization(_ org: String) -> Bool {
        let lower = org.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let blocked: Set<String> = ["instagram", "threads", "tiktok", "youtube", "facebook", "twitter", "x", "line", "google"]
        if blocked.contains(lower) { return true }
        return isScreenshotNoiseLine(org)
    }

    private func isLikelyForeignStoreName(_ text: String) -> Bool {
        let hasASCII = text.range(of: #"[A-Za-z]{3,}"#, options: .regularExpression) != nil
        let hasCJK = text.range(of: #"[\u4E00-\u9FFF]"#, options: .regularExpression) != nil
        return hasASCII && !hasCJK && text.count >= 4 && text.count <= 50
    }

    private func cleanSocialTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 移除按讚數／留言數／觀看次數與 IG / Threads / FB / TikTok / YouTube 樣板前後綴
        let prefixPatterns = [
            #"^[\d,\.]+\s*(?:likes?|comments?|views?|次觀看|個讚)[,\s·•-]*"#,
            #"^[\d,\.]+\s*(?:likes?|comments?|views?|次觀看|個讚)[,\s·•-]*"#,
            #"^[^:：]{1,40}(?:在\s*Instagram|on\s*Instagram|在\s*Facebook|on\s*Facebook)[：:]\s*[「"']?"#,
            #"^(?:Threads\s*上的|[^|｜]+on\s*Threads)[：:\s]*"#
        ]
        for pat in prefixPatterns {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        let suffixPatterns = [
            #"\s*[-|｜]\s*(?:TikTok|Facebook|Instagram|Threads|YouTube)\s*$"#
        ]
        for pat in suffixPatterns {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "「」\"' \n"))
        return s.isEmpty ? raw : String(s.prefix(70))
    }

    private func decodeLLMItem(
        rawText: String,
        url: String?,
        platform: String,
        rawArchive: String,
        images: [ArchivedImage],
        collectionIds: [String],
        providerLabel: String
    ) -> SavedItem? {
        var clean = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("```") {
            clean = clean.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            clean = clean.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
        }
        guard let start = clean.firstIndex(of: "{"), let end = clean.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(clean[start...end])
        guard let data = slice.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let decoder = JSONDecoder()
        func decodeField<T: Decodable>(_ key: String, as type: T.Type) -> T? {
            guard let sub = dict[key], JSONSerialization.isValidJSONObject(sub),
                  let d = try? JSONSerialization.data(withJSONObject: sub) else { return nil }
            return try? decoder.decode(T.self, from: d)
        }

        let subItems = DeduplicationService.deduplicateSubItems(decodeField("subItems", as: [SubItem].self) ?? [])

        return SavedItem(
            title: (dict["title"] as? String) ?? "未命名收藏",
            originalName: dict["originalName"] as? String,
            category: (dict["category"] as? String) ?? "其他",
            subCategory: dict["subCategory"] as? String,
            country: dict["country"] as? String,
            city: dict["city"] as? String,
            area: dict["area"] as? String,
            collectionIds: collectionIds,
            tags: (dict["tags"] as? [String]) ?? [],
            completeness: "complete",
            detailedGuide: (dict["detailedGuide"] as? String) ?? rawArchive,
            highlights: (dict["highlights"] as? [String]) ?? [],
            warnings: (dict["warnings"] as? [String]) ?? [],
            placeInfo: decodeField("placeInfo", as: PlaceInfo.self),
            souvenirInfo: decodeField("souvenirInfo", as: SouvenirInfo.self),
            recipeOrGuideInfo: decodeField("recipeOrGuideInfo", as: RecipeOrGuideInfo.self),
            subItems: subItems,
            sourceUrl: url,
            sourcePlatform: platform,
            rawArchiveText: rawArchive.isEmpty ? nil : String(rawArchive.prefix(800)),
            archivedImages: images,
            aiProviderUsed: providerLabel
        )
    }

    private func detectPlatform(url: String?, hasImages: Bool) -> String {
        guard let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }) else {
            return hasImages ? "screenshot" : "manual"
        }
        if host.contains("youtube.com") || host.contains("youtu.be") { return "youtube" }
        if host.contains("instagram.com") { return "instagram" }
        if host.contains("threads.net") || host.contains("threads.com") { return "threads" }
        if host.contains("tiktok.com") { return "tiktok" }
        if host.contains("facebook.com") || host.contains("fb.watch") { return "facebook" }
        if host.contains("x.com") || host.contains("twitter.com") { return "x" }
        if host.contains("xiaohongshu.com") || host.contains("xhslink.com") { return "xiaohongshu" }
        if host.contains("pinterest.") || host.contains("pin.it") { return "pinterest" }
        return "web"
    }

    private func compressJPEG(_ raw: Data) -> Data {
        guard let img = UIImage(data: raw) else { return raw }
        let maxW: CGFloat = 1280
        if img.size.width <= maxW {
            return img.jpegData(compressionQuality: 0.82) ?? raw
        }
        let scale = maxW / img.size.width
        let newSize = CGSize(width: maxW, height: img.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in img.draw(in: CGRect(origin: .zero, size: newSize)) }
        return resized.jpegData(compressionQuality: 0.82) ?? raw
    }

    private func extractOriginalName(from text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"[（(]([^()（）\n]{2,45})[)）]"#),
              let foreignRegex = try? NSRegularExpression(pattern: #"[A-Za-z\u3040-\u30FF\uAC00-\uD7AF]"#) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) where match.numberOfRanges > 1 {
            guard let r = Range(match.range(at: 1), in: text) else { continue }
            let candidate = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.lowercased().hasPrefix("http") { continue }
            let cRange = NSRange(candidate.startIndex..., in: candidate)
            if foreignRegex.firstMatch(in: candidate, range: cRange) != nil {
                return candidate
            }
        }
        return nil
    }

    private func extractSubItems(from text: String, defaultCategory: String, defaultCity: String?) -> [SubItem] {
        // 策略 1：支援社群常用「📍 地址 + ⏰ 營業時間 + 💰 價位」分段的清單式推薦（例如西貢 10 間美食）
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let pinIndices = lines.indices.filter { lines[$0].hasPrefix("📍") }
        if pinIndices.count >= 2 {
            var pinSubItems: [SubItem] = []
            for (posIdx, pinLineIdx) in pinIndices.prefix(15).enumerated() {
                let rawAddr = lines[pinLineIdx].replacingOccurrences(of: "📍", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawAddr.isEmpty else { continue }

                let searchStart = posIdx == 0 ? max(0, pinLineIdx - 8) : (pinIndices[posIdx - 1] + 1)
                let preLines = Array(lines[searchStart..<pinLineIdx]).filter {
                    !$0.isEmpty && !$0.hasPrefix("⏰") && !$0.hasPrefix("💰") && !$0.hasPrefix("【") && !$0.hasPrefix("#") && !isScreenshotNoiseLine($0)
                }
                let nextPinIdx = posIdx + 1 < pinIndices.count ? pinIndices[posIdx + 1] : lines.count
                let postLines = Array(lines[(pinLineIdx + 1)..<min(nextPinIdx, pinLineIdx + 5)])
                let hoursLine = postLines.first(where: { $0.hasPrefix("⏰") })?.replacingOccurrences(of: "⏰", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                let priceLine = postLines.first(where: { $0.hasPrefix("💰") })?.replacingOccurrences(of: "💰", with: "").trimmingCharacters(in: .whitespacesAndNewlines)

                let introText = preLines.joined(separator: " ")
                let candidateName = extractStoreNameFromIntro(preLines: preLines, fallbackText: introText) ?? "推薦店家 \(posIdx + 1)"
                let summaryParts = [
                    hoursLine.map { "營業時間：\($0)" },
                    priceLine.map { "價位：\($0)" },
                    introText.isEmpty ? nil : String(introText.prefix(160))
                ].compactMap { $0 }

                pinSubItems.append(
                    SubItem(
                        title: candidateName,
                        originalName: isLikelyForeignStoreName(candidateName) ? candidateName : nil,
                        category: defaultCategory == "待分類" ? "美食餐廳" : defaultCategory,
                        summary: summaryParts.joined(separator: " · "),
                        location: rawAddr,
                        price: priceLine
                    )
                )
            }
            if pinSubItems.count >= 2 {
                return DeduplicationService.deduplicateSubItems(pinSubItems)
            }
        }

        // 策略 2：嚴格要求「行首」的數字編號（避免把內文中的 "2,500 reviews" 或 "0 rating" 誤拆）
        let markerPattern = #"(?:^|\n)\s*(?:(?:\d{1,2})[\.、\)\]]|[①②③④⑤⑥⑦⑧⑨⑩]|Top\s*\d+|No\.?\s*\d+)\s+"#
        guard let regex = try? NSRegularExpression(pattern: markerPattern, options: [.caseInsensitive]) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard matches.count >= 2 else { return [] }

        var subItems: [SubItem] = []
        for (idx, match) in matches.prefix(20).enumerated() {
            let startLoc = match.range.location + match.range.length
            let endLoc = idx + 1 < matches.count ? matches[idx + 1].range.location : nsText.length
            guard endLoc > startLoc else { continue }
            let chunk = nsText.substring(with: NSRange(location: startLoc, length: endLoc - startLoc))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ：:-\r\n"))
            let chunkLines = chunk.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard let head = chunkLines.first, head.count >= 2 else { continue }
            let detail = chunkLines.dropFirst().joined(separator: " ")
            let subText = "\(head) \(detail)"
            let pay = firstRegexMatch(in: subText, pattern: #"(只收現金|僅收現金|可刷卡[^\n，,。)）;；]*|支援\s*(?:刷卡|Suica|ICOCA|PayPay|Apple Pay)[^\n，,。)）;；]*)"#)
            let season = firstRegexMatch(in: subText, pattern: #"((?:春|夏|秋|冬|櫻花|楓葉|草莓|期間|季節|數量)限定[^\n，,。)）;；]*)"#)
            subItems.append(
                SubItem(
                    title: String(head.prefix(60)),
                    originalName: extractOriginalName(from: head),
                    category: defaultCategory,
                    summary: detail.isEmpty ? "摘錄自合輯推薦項目「\(head)」，可一鍵轉存獨立卡片補齊地址與詳細資訊。" : String(detail.prefix(240)),
                    location: defaultCity,
                    paymentMethods: pay,
                    seasonalNote: season
                )
            )
        }
        return DeduplicationService.deduplicateSubItems(subItems)
    }

    private func extractStoreNameFromIntro(preLines: [String], fallbackText: String) -> String? {
        if let handle = firstRegexMatch(in: fallbackText, pattern: #"(@[A-Za-z0-9._]{3,35})"#) {
            return handle
        }
        for line in preLines.reversed() {
            if let shortHead = firstRegexMatch(in: line, pattern: #"^([A-ZÀ-ỹ0-9][A-Za-zÀ-ỹ0-9\s'&\.-]{2,36}?)\s+(?:is the kind of|has earned|feels like|serves|offers|餐廳|是|位於)"#) {
                return shortHead.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if line.count >= 2 && line.count <= 40 && !line.contains("http") {
                return line
            }
        }
        return preLines.first.map { String($0.prefix(36)) }
    }

    private func firstRegexMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
