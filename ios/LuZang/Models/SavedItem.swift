import Foundation
import Security

enum AppConstants {
    static let appGroupId = "group.com.luzang.shared"
    static let pendingSharesFolder = "PendingShares"
    static let defaultCategories = [
        "美食餐廳", "旅遊景點", "伴手禮購物"
    ]

    static func categoryIcon(_ category: String) -> String {
        switch category {
        case "美食餐廳": return "🍜"
        case "旅遊景點": return "🗺️"
        case "伴手禮購物": return "🛍️"
        case "食譜料理": return "🍳"
        case "生活靈感": return "🏡"
        case "住宿飯店": return "🏨"
        case "待分類": return "📥"
        default: return "📌"
        }
    }
}

struct PlaceInfo: Codable, Equatable {
    var address: String?
    var nearestStation: String?
    var latitude: Double?
    var longitude: Double?
    var openingHours: String?
    var closedDays: String?
    var contactInfo: String?
    var priceRange: String?
    var paymentMethods: String?
    var seasonalNote: String?
    var reservationTip: String?
    var ticketPrice: String?
    var recommendedDuration: String?
    var mustOrder: [String] = []
}

struct SouvenirInfo: Codable, Equatable {
    var brand: String?
    var whereToBuy: String?
    var priceAndTaxFree: String?
    var paymentMethods: String?
    var seasonalNote: String?
    var flavorOrSpecs: String?
    var shelfLifeAndCarryTip: String?
}

struct RecipeOrGuideInfo: Codable, Equatable {
    var ingredients: [String] = []
    var steps: [String] = []
    var actionItems: [String] = []
}

struct SubItem: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var originalName: String?
    var category: String = "美食餐廳"
    var summary: String
    var location: String?
    var price: String?
    var paymentMethods: String?
    var seasonalNote: String?
    var highlights: [String] = []
    var latitude: Double?
    var longitude: Double?
    var checked: Bool = false
    var promotedItemId: String?
}

struct ArchivedImage: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var fileName: String
    var mimeType: String = "image/jpeg"
    var dataUrl: String?
    var remoteFileId: String?
    var caption: String?
}

struct SavedItem: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var originalName: String?
    var category: String = "其他"
    var subCategory: String?
    var country: String?
    var city: String?
    var area: String?
    var collectionIds: [String] = []
    var tags: [String] = []
    var completeness: String = "complete" // "complete" | "needs_supplement"
    var supplementReason: String?
    var detailedGuide: String
    var highlights: [String] = []
    var warnings: [String] = []
    var placeInfo: PlaceInfo?
    var souvenirInfo: SouvenirInfo?
    var recipeOrGuideInfo: RecipeOrGuideInfo?
    var subItems: [SubItem] = []
    var fieldProvenance: [String: String] = [:]
    var sourceUrl: String?
    var mergedSourceUrls: [String] = []
    var sourcePlatform: String = "web"
    var sourceAuthor: String?
    var rawArchiveText: String?
    var archivedImages: [ArchivedImage] = []
    var aiProviderUsed: String?
    var parentItemId: String?
    var createdAt: String = ISO8601DateFormatter().string(from: Date())
    var updatedAt: String = ISO8601DateFormatter().string(from: Date())
    var deleted: Bool = false
}

struct TripCollection: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var icon: String = "🧳"
    var days: [[String]] = [[]]

    init(id: String = UUID().uuidString, name: String, icon: String = "🧳", days: [[String]] = [[]]) {
        self.id = id
        self.name = name
        self.icon = icon
        self.days = days.isEmpty ? [[]] : days
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "🧳"
        let decodedDays = try c.decodeIfPresent([[String]].self, forKey: .days) ?? [[]]
        days = decodedDays.isEmpty ? [[]] : decodedDays
    }
}

struct LibraryBundle: Codable {
    var schemaVersion: Int = 1
    var updatedAt: String = ISO8601DateFormatter().string(from: Date())
    var items: [SavedItem] = []
    var collections: [TripCollection] = []
    var categories: [String] = AppConstants.defaultCategories
}

struct PendingSharePayload: Codable {
    var id: String = UUID().uuidString
    var url: String?
    var text: String?
    var imageFileNames: [String] = []
    var videoFileName: String?
    var createdAt: String = ISO8601DateFormatter().string(from: Date())
}

enum StorageProviderKind: String, Codable, CaseIterable, Identifiable {
    case googleDrive = "google_drive"
    case icloud = "icloud"
    case webdav = "webdav"
    case dropbox = "dropbox"
    case onedrive = "onedrive"
    case customRest = "custom_rest"
    case local = "local"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .googleDrive: return "Google Drive"
        case .icloud: return "Apple iCloud Drive"
        case .webdav: return "WebDAV（NAS / Nextcloud / pCloud）"
        case .dropbox: return "Dropbox"
        case .onedrive: return "Microsoft OneDrive"
        case .customRest: return "自訂 REST 儲存空間"
        case .local: return "僅存於本機 iPhone（預設）"
        }
    }
}

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case onDeviceFree = "free"
    case gemini = "gemini"
    case openai = "openai"
    case claude = "claude"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .onDeviceFree: return "iPhone 本機免費 AI（免 API Key）"
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI / ChatGPT"
        case .claude: return "Anthropic Claude"
        case .custom: return "自訂 OpenAI 相容端點"
        }
    }
}

enum AppThemeMode: String, Codable, CaseIterable, Identifiable {
    case lightCream = "light_cream"
    case dark = "dark"
    case system = "system"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lightCream: return "暖米白（預設）"
        case .dark: return "深色模式"
        case .system: return "跟隨系統"
        }
    }
}

struct AppSettings: Codable {
    var themeMode: AppThemeMode = .lightCream
    var storageProvider: StorageProviderKind = .local
    var syncFolderName: String = "Collist"
    var linkedFolderBookmark: Data? = nil
    var linkedFolderName: String = ""
    var googleOAuthClientId: String = ""
    var dropboxClientId: String = ""
    var onedriveClientId: String = ""
    var googleRedirectScheme: String = "luzang"
    var webdavUrl: String = ""
    var webdavUsername: String = ""
    var customRestUrl: String = ""

    var aiProvider: AIProviderKind = .onDeviceFree
    var aiModel: String = ""
    var customAIBaseUrl: String = ""
    var backendParserUrl: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        themeMode = try c.decodeIfPresent(AppThemeMode.self, forKey: .themeMode) ?? .lightCream
        storageProvider = try c.decodeIfPresent(StorageProviderKind.self, forKey: .storageProvider) ?? .local
        let rawFolder = try c.decodeIfPresent(String.self, forKey: .syncFolderName) ?? "Collist"
        syncFolderName = (rawFolder.isEmpty || rawFolder == "LuZang") ? "Collist" : rawFolder
        linkedFolderBookmark = try c.decodeIfPresent(Data.self, forKey: .linkedFolderBookmark)
        linkedFolderName = try c.decodeIfPresent(String.self, forKey: .linkedFolderName) ?? ""
        googleOAuthClientId = try c.decodeIfPresent(String.self, forKey: .googleOAuthClientId) ?? ""
        dropboxClientId = try c.decodeIfPresent(String.self, forKey: .dropboxClientId) ?? ""
        onedriveClientId = try c.decodeIfPresent(String.self, forKey: .onedriveClientId) ?? ""
        googleRedirectScheme = try c.decodeIfPresent(String.self, forKey: .googleRedirectScheme) ?? "luzang"
        webdavUrl = try c.decodeIfPresent(String.self, forKey: .webdavUrl) ?? ""
        webdavUsername = try c.decodeIfPresent(String.self, forKey: .webdavUsername) ?? ""
        customRestUrl = try c.decodeIfPresent(String.self, forKey: .customRestUrl) ?? ""
        aiProvider = try c.decodeIfPresent(AIProviderKind.self, forKey: .aiProvider) ?? .onDeviceFree
        aiModel = try c.decodeIfPresent(String.self, forKey: .aiModel) ?? ""
        customAIBaseUrl = try c.decodeIfPresent(String.self, forKey: .customAIBaseUrl) ?? ""
        backendParserUrl = try c.decodeIfPresent(String.self, forKey: .backendParserUrl) ?? ""
    }
}

/// 敏感憑證（API Key、Access Token、WebDAV 密碼）僅存於 iOS Keychain，絕不寫入雲端同步檔。
enum KeychainHelper {
    static func save(_ value: String, key: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.luzang.app.secrets",
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.luzang.app.secrets",
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}
