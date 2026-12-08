import Foundation
import Photos
import SwiftUI
import UIKit

private struct PendingIngestTask {
    let url: String?
    let text: String?
    let imagesData: [Data]
    let videoFileURL: URL?
    let collectionIds: [String]

    init(url: String?, text: String?, imagesData: [Data], videoFileURL: URL? = nil, collectionIds: [String]) {
        self.url = url
        self.text = text
        self.imagesData = imagesData
        self.videoFileURL = videoFileURL
        self.collectionIds = collectionIds
    }
}

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published var items: [SavedItem] = []
    @Published var collections: [TripCollection] = []
    @Published var categories: [String] = AppConstants.defaultCategories
    @Published var settings: AppSettings = AppSettings()

    @Published var selectedCategory: String? = nil
    @Published var selectedCountry: String? = nil {
        didSet {
            if oldValue != selectedCountry { selectedCity = nil }
        }
    }
    @Published var selectedCity: String? = nil
    @Published var selectedCollectionId: String? = nil
    @Published var onlyNeedsSupplement: Bool = false
    @Published var sortByDistance: Bool = false
    @Published var searchQuery: String = ""
    @Published var viewAsList: Bool = true
    @Published var isProcessing: Bool = false
    @Published var queuePendingCount: Int = 0
    @Published var queueTotalCount: Int = 0
    @Published var queueCompletedCount: Int = 0
    @Published var aiProgressValue: Double = 0.0
    @Published var aiProgressStage: String = ""
    @Published var toastMessage: String? = nil
    @Published var pendingClipboardURL: String? = nil
    @Published var pendingScreenshotsCount: Int = 0
    @Published var pendingDeleteAssetIds: [String] = []

    private var detectedScreenshotAssets: [PHAsset] = []
    private var pendingQueue: [PendingIngestTask] = []
    private var isQueueRunning = false

    private let aiService = AIOrganizerService()
    private let syncService = CloudSyncService()

    private var localLibraryURL: URL {
        let doc = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return doc.appendingPathComponent("luzang_library.json")
    }

    private var localSettingsURL: URL {
        let doc = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return doc.appendingPathComponent("luzang_settings.json")
    }

    init() {
        loadFromDisk()
    }

    var filteredItems: [SavedItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if item.deleted { return false }
            if onlyNeedsSupplement && item.completeness != "needs_supplement" { return false }
            if let cat = selectedCategory, item.category != cat { return false }
            if let country = selectedCountry, item.country != country { return false }
            if let city = selectedCity, item.city != city { return false }
            if let colId = selectedCollectionId, !item.collectionIds.contains(colId) { return false }
            if !q.isEmpty && !matchesSearch(item, query: q) { return false }
            return true
        }
    }

    private func matchesSearch(_ item: SavedItem, query q: String) -> Bool {
        let fields: [String?] = [
            item.title,
            item.originalName,
            item.category,
            item.country,
            item.city,
            item.area,
            item.detailedGuide,
            item.placeInfo?.address,
            item.placeInfo?.paymentMethods,
            item.placeInfo?.seasonalNote,
            item.souvenirInfo?.whereToBuy,
            item.souvenirInfo?.paymentMethods,
            item.souvenirInfo?.seasonalNote
        ]
        return fields.contains { value in
            guard let value, !value.isEmpty else { return false }
            return value.localizedCaseInsensitiveContains(q)
        }
    }

    var hasActiveFilter: Bool {
        selectedCategory != nil
            || selectedCountry != nil
            || selectedCity != nil
            || selectedCollectionId != nil
            || onlyNeedsSupplement
            || sortByDistance
    }

    func clearAllFilters() {
        selectedCategory = nil
        selectedCountry = nil
        selectedCity = nil
        selectedCollectionId = nil
        onlyNeedsSupplement = false
        sortByDistance = false
    }

    var availableCountries: [String] {
        let base = items.filter { item in
            if item.deleted { return false }
            if let cat = selectedCategory, item.category != cat { return false }
            return true
        }
        var list = Array(Set(base.compactMap { $0.country }.filter { !$0.isEmpty })).sorted()
        if let sel = selectedCountry, !list.contains(sel) { list.insert(sel, at: 0) }
        return list
    }

    var availableCities: [String] {
        guard let country = selectedCountry else { return [] }
        return cities(for: country)
    }

    func cities(for country: String) -> [String] {
        let base = items.filter { item in
            if item.deleted { return false }
            if item.country != country { return false }
            if let cat = selectedCategory, item.category != cat { return false }
            return true
        }
        var list = Array(Set(base.compactMap { $0.city }.filter { !$0.isEmpty })).sorted()
        if let sel = selectedCity, !list.contains(sel) { list.insert(sel, at: 0) }
        return list
    }

    func countForCategory(_ category: String?) -> Int {
        items.filter { item in
            if item.deleted { return false }
            if onlyNeedsSupplement && item.completeness != "needs_supplement" { return false }
            if let country = selectedCountry, item.country != country { return false }
            if let city = selectedCity, item.city != city { return false }
            if let category, item.category != category { return false }
            return true
        }.count
    }

    func countForCountry(_ country: String) -> Int {
        items.filter { item in
            if item.deleted { return false }
            if item.country != country { return false }
            if let cat = selectedCategory, item.category != cat { return false }
            return true
        }.count
    }

    func countForCity(_ city: String, in country: String) -> Int {
        items.filter { item in
            if item.deleted { return false }
            if item.country != country || item.city != city { return false }
            if let cat = selectedCategory, item.category != cat { return false }
            return true
        }.count
    }

    var visibleCategories: [String] {
        let used = Set(items.filter { !$0.deleted }.map { $0.category })
        var ordered = AppConstants.defaultCategories
        for cat in categories where !ordered.contains(cat) && cat != "影音文章" {
            if used.contains(cat) || !["生活靈感", "食譜料理", "其他", "待分類"].contains(cat) {
                ordered.append(cat)
            }
        }
        for cat in used.sorted() where !ordered.contains(cat) && cat != "影音文章" {
            ordered.append(cat)
        }
        return ordered
    }

    func addCustomCategory(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "影音文章" else { return }
        if !categories.contains(trimmed) {
            categories.append(trimmed)
            saveToDisk()
            showToast("已新增分類「\(trimmed)」")
        }
    }

    private func ensureCategoryRegistered(_ category: String) {
        let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "影音文章" else { return }
        if !categories.contains(trimmed) {
            categories.append(trimmed)
        }
    }

    private func autoAssignCountryCollection(for item: SavedItem) -> SavedItem {
        guard item.collectionIds.isEmpty,
              let country = item.country?.trimmingCharacters(in: .whitespacesAndNewlines),
              !country.isEmpty else {
            return item
        }
        var updated = item
        if let existing = collections.first(where: { $0.name == country || $0.name.contains(country) }) {
            updated.collectionIds.append(existing.id)
        } else {
            let newCol = TripCollection(name: country, icon: flagEmoji(for: country))
            collections.append(newCol)
            updated.collectionIds.append(newCol.id)
        }
        return updated
    }

    private func flagEmoji(for country: String) -> String {
        switch country {
        case "日本": return "🇯🇵"
        case "越南": return "🇻🇳"
        case "韓國": return "🇰🇷"
        case "台灣", "臺灣": return "🇹🇼"
        case "泰國": return "🇹🇭"
        case "新加坡": return "🇸🇬"
        case "香港": return "🇭🇰"
        case "澳門": return "🇲🇴"
        case "馬來西亞": return "🇲🇾"
        case "印尼": return "🇮🇩"
        case "法國": return "🇫🇷"
        case "英國": return "🇬🇧"
        case "義大利": return "🇮🇹"
        case "美國": return "🇺🇸"
        case "澳洲": return "🇦🇺"
        default: return "🌍"
        }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }

    func loadFromDisk() {
        if let sData = try? Data(contentsOf: localSettingsURL),
           let s = try? JSONDecoder().decode(AppSettings.self, from: sData) {
            settings = s
        }
        if let data = try? Data(contentsOf: localLibraryURL),
           let bundle = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            items = bundle.items
            collections = bundle.collections
            let filteredCats = bundle.categories.filter { $0 != "影音文章" && $0 != "其他" && $0 != "生活靈感" && $0 != "食譜料理" }
            categories = filteredCats.isEmpty ? AppConstants.defaultCategories : filteredCats
        } else {
            collections = [TripCollection(id: "col-tokyo-2027", name: "2027 東京美食伴手禮行", icon: "🗼")]
            items = Self.starterDemoItems()
            saveToDisk()
        }
    }

    func saveToDisk() {
        let bundle = LibraryBundle(
            schemaVersion: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            items: items,
            collections: collections,
            categories: categories
        )
        if let data = try? JSONEncoder().encode(bundle) {
            try? data.write(to: localLibraryURL, options: [.atomic])
        }
        if let sData = try? JSONEncoder().encode(settings) {
            try? sData.write(to: localSettingsURL, options: [.atomic])
        }
    }

    /// 接收來自 IG / Threads / TikTok / YouTube / Safari / 相簿的 Share Extension 佇列（含無 App Group 剪貼簿備援）
    func ingestPendingSharesFromExtension() async {
        var tasks: [PendingIngestTask] = []

        let prefix = "COLLIST_SHARE_V1:"
        if let pbStr = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pbStr.isEmpty {
            if pbStr.hasPrefix(prefix) {
                let b64 = String(pbStr.dropFirst(prefix.count))
                if let pbData = Data(base64Encoded: b64),
                   let payload = try? JSONDecoder().decode(PendingSharePayload.self, from: pbData) {
                    UIPasteboard.general.string = ""
                    tasks.append(PendingIngestTask(url: payload.url, text: payload.text, imagesData: [], collectionIds: []))
                }
            } else if pbStr.hasPrefix("http://") || pbStr.hasPrefix("https://") {
                let lastSeen = UserDefaults.standard.string(forKey: "luzang_last_clipboard_url")
                if lastSeen != pbStr {
                    pendingClipboardURL = pbStr
                }
            }
        }
        await checkRecentScreenshots()

        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupId) {
            let inboxDir = container.appendingPathComponent(AppConstants.pendingSharesFolder, isDirectory: true)
            if let files = try? FileManager.default.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil) {
                for file in files where file.pathExtension == "json" {
                    guard let data = try? Data(contentsOf: file),
                          let payload = try? JSONDecoder().decode(PendingSharePayload.self, from: data) else {
                        continue
                    }
                    var imgDatas: [Data] = []
                    for imgName in payload.imageFileNames {
                        let imgURL = inboxDir.appendingPathComponent(imgName)
                        if let imgData = try? Data(contentsOf: imgURL) {
                            imgDatas.append(imgData)
                        }
                        try? FileManager.default.removeItem(at: imgURL)
                    }
                    var videoURL: URL?
                    if let videoName = payload.videoFileName, !videoName.isEmpty {
                        let candidate = inboxDir.appendingPathComponent(videoName)
                        if FileManager.default.fileExists(atPath: candidate.path) {
                            videoURL = candidate
                        }
                    }
                    try? FileManager.default.removeItem(at: file)
                    tasks.append(PendingIngestTask(url: payload.url, text: payload.text, imagesData: imgDatas, videoFileURL: videoURL, collectionIds: []))
                }
            }
        }
        guard !tasks.isEmpty else { return }
        enqueueTasks(tasks, sourceLabel: "分享內容")
    }

    func addNewItem(url: String?, text: String?, imagesData: [Data], collectionIds: [String]) async {
        enqueueTasks([PendingIngestTask(url: url, text: text, imagesData: imagesData, collectionIds: collectionIds)], sourceLabel: "新增收藏")
    }

    func addMultipleImageItems(imagesData: [Data], sharedUrl: String?, sharedNote: String?, collectionIds: [String]) async {
        let tasks = imagesData.map { img in
            PendingIngestTask(url: sharedUrl, text: sharedNote, imagesData: [img], collectionIds: collectionIds)
        }
        enqueueTasks(tasks, sourceLabel: "多張獨立截圖")
    }

    func importPendingClipboardURL() async {
        guard let url = pendingClipboardURL else { return }
        UserDefaults.standard.set(url, forKey: "luzang_last_clipboard_url")
        pendingClipboardURL = nil
        await addNewItem(url: url, text: nil, imagesData: [], collectionIds: [])
    }

    func dismissPendingClipboardURL() {
        if let url = pendingClipboardURL {
            UserDefaults.standard.set(url, forKey: "luzang_last_clipboard_url")
        }
        pendingClipboardURL = nil
    }

    func handlePasteToSearchOrImport() {
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
            showToast("剪貼簿目前沒有文字或網址。")
            return
        }
        if clip.hasPrefix("http://") || clip.hasPrefix("https://") {
            UserDefaults.standard.set(clip, forKey: "luzang_last_clipboard_url")
            pendingClipboardURL = nil
            Task {
                await addNewItem(url: clip, text: nil, imagesData: [], collectionIds: [])
            }
        } else {
            searchQuery = clip
            showToast("已貼上「\(String(clip.prefix(18)))」並搜尋！")
        }
    }

    func checkRecentScreenshots() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        let fetchOptions = PHFetchOptions()
        let twoHoursAgo = Date().addingTimeInterval(-7200)
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d AND (mediaSubtype & %d) != 0 AND creationDate >= %@",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaSubtype.photoScreenshot.rawValue,
            twoHoursAgo as NSDate
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 8

        let result = PHAsset.fetchAssets(with: fetchOptions)
        let seen = Set(UserDefaults.standard.stringArray(forKey: "luzang_seen_screenshot_ids") ?? [])
        var fresh: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if !seen.contains(asset.localIdentifier) {
                fresh.append(asset)
            }
        }
        detectedScreenshotAssets = fresh
        pendingScreenshotsCount = fresh.count
    }

    func importDetectedScreenshots() async {
        let assets = detectedScreenshotAssets
        guard !assets.isEmpty else { return }
        var seen = Set(UserDefaults.standard.stringArray(forKey: "luzang_seen_screenshot_ids") ?? [])
        assets.forEach { seen.insert($0.localIdentifier) }
        UserDefaults.standard.set(Array(seen.suffix(120)), forKey: "luzang_seen_screenshot_ids")
        pendingScreenshotsCount = 0
        detectedScreenshotAssets = []

        var tasks: [PendingIngestTask] = []
        var importedIds: [String] = []
        for asset in assets {
            if let data = await loadImageData(for: asset) {
                tasks.append(PendingIngestTask(url: nil, text: nil, imagesData: [data], collectionIds: []))
                importedIds.append(asset.localIdentifier)
            }
        }
        guard !tasks.isEmpty else { return }
        enqueueTasks(tasks, sourceLabel: "相簿新截圖")
        pendingDeleteAssetIds = importedIds
    }

    func dismissDetectedScreenshots() {
        var seen = Set(UserDefaults.standard.stringArray(forKey: "luzang_seen_screenshot_ids") ?? [])
        detectedScreenshotAssets.forEach { seen.insert($0.localIdentifier) }
        UserDefaults.standard.set(Array(seen.suffix(120)), forKey: "luzang_seen_screenshot_ids")
        detectedScreenshotAssets = []
        pendingScreenshotsCount = 0
    }

    func deleteImportedScreenshotsFromPhotos() async {
        let ids = pendingDeleteAssetIds
        pendingDeleteAssetIds = []
        guard !ids.isEmpty else { return }
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard fetchResult.count > 0 else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(fetchResult)
        }
        showToast("已從手機相簿清理已封存的截圖！")
    }

    private func loadImageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.isSynchronous = false
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, _ in
                cont.resume(returning: data)
            }
        }
    }

    private func enqueueTasks(_ tasks: [PendingIngestTask], sourceLabel: String) {
        guard !tasks.isEmpty else { return }
        pendingQueue.append(contentsOf: tasks)
        queuePendingCount += tasks.count
        queueTotalCount += tasks.count
        isProcessing = true
        showToast("✅ 已收到\(sourceLabel)（待處理 \(queuePendingCount) 筆），背景 AI 分類中...")
        startQueueIfNeeded()
    }

    private func startQueueIfNeeded() {
        guard !isQueueRunning else { return }
        isQueueRunning = true
        Task {
            var bgTaskId: UIBackgroundTaskIdentifier = .invalid
            bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "LuZangAIQueue") {
                if bgTaskId != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTaskId)
                    bgTaskId = .invalid
                }
            }

            var importedCount = 0
            var mergedCount = 0
            var lastCategory = ""
            var lastKeptTitle = ""

            while !pendingQueue.isEmpty {
                let task = pendingQueue.removeFirst()
                let total = max(1, queueTotalCount)
                let baseRatio = Double(queueCompletedCount) / Double(total)
                let slice = 1.0 / Double(total)
                aiProgressValue = max(0.08, baseRatio + slice * 0.15)
                aiProgressStage = "正在讀取來源文字、OCR 與語音內容..."

                let stageTicker = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled else { return }
                    if self.aiProgressValue < baseRatio + slice * 0.55 {
                        self.aiProgressValue = baseRatio + slice * 0.55
                        self.aiProgressStage = "AI 整理分類與拆解店家資訊中..."
                    }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    guard !Task.isCancelled else { return }
                    if self.aiProgressValue < baseRatio + slice * 0.85 {
                        self.aiProgressValue = baseRatio + slice * 0.85
                        self.aiProgressStage = "正透過 MapKit / OpenStreetMap / Photon 交叉驗證地址與電話..."
                    }
                }

                let organizedList = await aiService.organizeAll(
                    url: task.url,
                    pastedText: task.text,
                    imagesData: task.imagesData,
                    videoFileURL: task.videoFileURL,
                    collectionIds: task.collectionIds,
                    settings: settings
                )
                stageTicker.cancel()
                if let videoURL = task.videoFileURL {
                    try? FileManager.default.removeItem(at: videoURL)
                }
                for organized in organizedList {
                    ensureCategoryRegistered(organized.category)
                    let dedup = DeduplicationService.insertOrDeduplicate(existing: items, incoming: organized)
                    items = dedup.items
                    if dedup.wasDuplicate {
                        mergedCount += 1
                        lastKeptTitle = dedup.keptItem.title
                    } else {
                        importedCount += 1
                        lastCategory = organized.category
                    }
                }
                saveToDisk()
                queueCompletedCount += 1
                queuePendingCount = max(0, queuePendingCount - 1)
                aiProgressValue = min(1.0, Double(queueCompletedCount) / Double(total))
                aiProgressStage = "已完成 \(queueCompletedCount) / \(total) 筆"
            }

            isQueueRunning = false
            isProcessing = false
            queueTotalCount = 0
            queueCompletedCount = 0
            aiProgressValue = 0.0
            aiProgressStage = ""

            if bgTaskId != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskId)
            }

            if importedCount + mergedCount == 1 {
                if mergedCount == 1 {
                    showToast("偵測重複「\(lastKeptTitle)」，已自動合併只留一份！")
                } else {
                    showToast("✨ 已完成分類至「\(lastCategory)」並封存！")
                }
            } else if importedCount + mergedCount > 1 {
                showToast("✨ 背景 AI 整理完成：新增 \(importedCount) 筆、自動合併 \(mergedCount) 筆！")
            }
        }
    }

    func supplement(item: SavedItem, additionalText: String?, additionalImages: [Data]) async {
        isProcessing = true
        aiProgressValue = 0.25
        aiProgressStage = "正在補件辨識文字與重整資料..."
        defer {
            isProcessing = false
            aiProgressValue = 0.0
            aiProgressStage = ""
        }

        let mergedText = [item.rawArchiveText, additionalText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        var rebuilt = await aiService.organize(
            url: item.sourceUrl,
            pastedText: mergedText,
            imagesData: additionalImages,
            collectionIds: item.collectionIds,
            settings: settings
        )
        rebuilt.id = item.id
        rebuilt.createdAt = item.createdAt
        rebuilt.archivedImages = Array((item.archivedImages + rebuilt.archivedImages).prefix(8))
        rebuilt.completeness = "complete"
        rebuilt.supplementReason = nil

        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = rebuilt
        }
        let dedup = DeduplicationService.deduplicateLibrary(items)
        items = dedup.items
        saveToDisk()
        showToast(dedup.removedCount > 0 ? "補件完成，並自動合併重複收藏！" : "補件成功！防失效詳盡介紹已更新。")
    }

    func promoteSubItem(parentId: String, subItemId: String) async {
        guard let pIdx = items.firstIndex(where: { $0.id == parentId }),
              let sIdx = items[pIdx].subItems.firstIndex(where: { $0.id == subItemId }) else { return }
        let parent = items[pIdx]
        let sub = parent.subItems[sIdx]

        let standalone = SavedItem(
            title: sub.title,
            originalName: sub.originalName,
            category: sub.category,
            country: parent.country,
            city: parent.city,
            collectionIds: parent.collectionIds,
            tags: [parent.country, parent.city, sub.category, "自合輯獨立"].compactMap { $0 },
            detailedGuide: "### \(sub.title)\n\(sub.summary)\n\n> 拆自合輯：《\(parent.title)》",
            highlights: sub.highlights,
            placeInfo: PlaceInfo(
                address: sub.location,
                latitude: sub.latitude,
                longitude: sub.longitude,
                priceRange: sub.price,
                paymentMethods: sub.paymentMethods,
                seasonalNote: sub.seasonalNote
            ),
            souvenirInfo: sub.category == "伴手禮購物"
                ? SouvenirInfo(brand: sub.originalName, whereToBuy: sub.location, priceAndTaxFree: sub.price, paymentMethods: sub.paymentMethods, seasonalNote: sub.seasonalNote)
                : nil,
            sourceUrl: parent.sourceUrl,
            sourcePlatform: parent.sourcePlatform,
            rawArchiveText: "拆自合輯：\(parent.title)\n\(sub.title)\n\(sub.summary)",
            archivedImages: Array(parent.archivedImages.prefix(1)),
            parentItemId: parent.id
        )
        let enriched = await aiService.enrichWithMapKit(standalone)
        let dedup = DeduplicationService.insertOrDeduplicate(existing: items, incoming: enriched)
        items = dedup.items
        if let refreshedIdx = items.firstIndex(where: { $0.id == parentId }),
           let refreshedSubIdx = items[refreshedIdx].subItems.firstIndex(where: { $0.id == subItemId }) {
            items[refreshedIdx].subItems[refreshedSubIdx].promotedItemId = dedup.keptItem.id
        }
        saveToDisk()
        showToast(dedup.wasDuplicate ? "已收藏過相同項目，自動合併只留一份！" : "已將「\(sub.title)」獨立成專屬卡片！")
    }

    func updateItem(_ updated: SavedItem) {
        if let idx = items.firstIndex(where: { $0.id == updated.id }) {
            var copy = updated
            copy.updatedAt = ISO8601DateFormatter().string(from: Date())
            items[idx] = copy
            saveToDisk()
        }
    }

    func deleteItem(id: String) {
        items.removeAll { $0.id == id }
        for idx in collections.indices {
            for dIdx in collections[idx].days.indices {
                collections[idx].days[dIdx].removeAll { $0 == id }
            }
        }
        saveToDisk()
        showToast("已刪除卡片")
    }

    // MARK: - 行程規劃（Day 1 / Day 2 排程操作）

    func addDay(to collectionId: String) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionId }) else { return }
        collections[idx].days.append([])
        saveToDisk()
    }

    func removeDay(from collectionId: String, dayIndex: Int) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionId }),
              collections[idx].days.count > 1,
              collections[idx].days.indices.contains(dayIndex) else { return }
        collections[idx].days.remove(at: dayIndex)
        saveToDisk()
    }

    func assignItem(_ itemId: String, to collectionId: String, dayIndex: Int) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionId }) else { return }
        while collections[idx].days.count <= dayIndex {
            collections[idx].days.append([])
        }
        if !collections[idx].days[dayIndex].contains(itemId) {
            collections[idx].days[dayIndex].append(itemId)
        }
        if let itemIdx = items.firstIndex(where: { $0.id == itemId }),
           !items[itemIdx].collectionIds.contains(collectionId) {
            items[itemIdx].collectionIds.append(collectionId)
        }
        saveToDisk()
    }

    func removeDayItems(at offsets: IndexSet, from collectionId: String, dayIndex: Int) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionId }),
              collections[idx].days.indices.contains(dayIndex) else { return }
        collections[idx].days[dayIndex].remove(atOffsets: offsets)
        saveToDisk()
    }

    func moveDayItems(from source: IndexSet, to destination: Int, in collectionId: String, dayIndex: Int) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionId }),
              collections[idx].days.indices.contains(dayIndex) else { return }
        collections[idx].days[dayIndex].move(fromOffsets: source, toOffset: destination)
        saveToDisk()
    }

    func addCollection(name: String, icon: String = "🧳") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        collections.append(TripCollection(name: trimmed, icon: icon))
        saveToDisk()
        showToast("已新增行程「\(trimmed)」")
    }

    func renameCollection(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[idx].name = trimmed
        saveToDisk()
        showToast("已更新行程名稱")
    }

    func deleteCollections(at offsets: IndexSet) {
        let idsToRemove = Set(offsets.map { collections[$0].id })
        collections.remove(atOffsets: offsets)
        cleanDeletedCollectionIds(idsToRemove)
    }

    func deleteCollection(id: String) {
        collections.removeAll { $0.id == id }
        cleanDeletedCollectionIds([id])
    }

    private func cleanDeletedCollectionIds(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        for idx in items.indices {
            items[idx].collectionIds.removeAll { ids.contains($0) }
        }
        if let sel = selectedCollectionId, ids.contains(sel) {
            selectedCollectionId = nil
        }
        saveToDisk()
        showToast("已刪除自訂行程資料夾")
    }

    func handleIncomingURL(_ url: URL) async {
        guard url.scheme?.lowercased() == "luzang" else { return }
        let host = url.host?.lowercased()
        if host == "ingest" {
            await ingestPendingSharesFromExtension()
            return
        }
        guard host == "share",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        let sharedUrl = comps.queryItems?.first(where: { $0.name == "url" })?.value
        let sharedText = comps.queryItems?.first(where: { $0.name == "text" })?.value
        if (sharedUrl ?? "").isEmpty && (sharedText ?? "").isEmpty { return }
        await addNewItem(url: sharedUrl, text: sharedText, imagesData: [], collectionIds: [])
    }

    func deduplicateNow() {
        let res = DeduplicationService.deduplicateLibrary(items)
        items = res.items
        saveToDisk()
        if res.removedCount == 0 {
            showToast("收藏庫很乾淨，沒有發現重複項目！")
        } else {
            showToast("自動去重完成：合併並刪除 \(res.removedCount) 筆重複項目，僅留一份！")
        }
    }

    func syncWithCloud() async {
        isProcessing = true
        defer { isProcessing = false }
        let localBundle = LibraryBundle(
            schemaVersion: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            items: items,
            collections: collections,
            categories: categories
        )
        do {
            let result = try await syncService.sync(localBundle: localBundle, settings: settings)
            items = result.bundle.items
            collections = result.bundle.collections
            categories = result.bundle.categories
            saveToDisk()
            let extra = result.dedupRemovedCount > 0 ? "（自動去重 \(result.dedupRemovedCount) 筆）" : ""
            showToast("\(result.message)\(extra)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func linkDriveFolder(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            settings.linkedFolderBookmark = bookmark
            settings.linkedFolderName = url.lastPathComponent
            saveToDisk()
            await syncWithCloud()
        } catch {
            showToast("無法記憶此資料夾權限：\(error.localizedDescription)")
        }
    }

    func unlinkDriveFolder() {
        settings.linkedFolderBookmark = nil
        settings.linkedFolderName = ""
        saveToDisk()
        showToast("已解除連結雲端資料夾")
    }

    func syncWithFilesApp(url: URL) async {
        isProcessing = true
        defer { isProcessing = false }
        let localBundle = LibraryBundle(
            schemaVersion: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            items: items,
            collections: collections,
            categories: categories
        )
        do {
            let result = try await syncService.syncWithLocalFile(url: url, localBundle: localBundle)
            items = result.bundle.items
            collections = result.bundle.collections
            categories = result.bundle.categories
            saveToDisk()
            let extra = result.dedupRemovedCount > 0 ? "（自動去重 \(result.dedupRemovedCount) 筆）" : ""
            showToast("\(result.message)\(extra)")
        } catch {
            showToast("檔案同步失敗：\(error.localizedDescription)")
        }
    }

    func exportBundleData() -> Data? {
        let localBundle = LibraryBundle(
            schemaVersion: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            items: items,
            collections: collections,
            categories: categories
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(localBundle)
    }

    private static func starterDemoItems() -> [SavedItem] {
        [
            SavedItem(
                id: "demo-kagari-ginza",
                title: "銀座 篝 本店｜米其林推薦濃郁雞白湯拉麵",
                originalName: "銀座 篝 本店 (Ginza Kagari)",
                category: "美食餐廳",
                country: "日本",
                city: "東京",
                area: "銀座",
                collectionIds: ["col-tokyo-2027"],
                tags: ["日本", "東京", "拉麵"],
                detailedGuide: "位於東京銀座巷弄內的超人氣雞白湯拉麵名店，湯頭滑順濃郁如法式濃湯，推薦開門前 30 分鐘排隊。",
                highlights: ["招牌 鶏白湯 Soba", "秋冬限定黑松露版本"],
                warnings: ["尖峰時間需排隊 45 分鐘以上"],
                placeInfo: PlaceInfo(
                    address: "東京都中央区銀座6-4-12 1F",
                    nearestStation: "銀座站 C2 出口步行 4 分鐘",
                    latitude: 35.6713,
                    longitude: 139.7615,
                    openingHours: "11:00–21:30",
                    priceRange: "¥1,300–¥2,200",
                    paymentMethods: "信用卡、Suica／交通 IC 卡",
                    seasonalNote: "秋冬松露雞白湯期間限定",
                    mustOrder: ["鶏白湯 Soba", "松露雞白湯 Soba"]
                ),
                sourcePlatform: "instagram"
            )
        ]
    }
}
