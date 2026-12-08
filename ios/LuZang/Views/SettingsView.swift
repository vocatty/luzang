import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var vm: LibraryViewModel

    @State private var googleToken: String = KeychainHelper.load(key: "storage_google_access_token")
    @State private var webdavPassword: String = KeychainHelper.load(key: "storage_webdav_password")
    @State private var dropboxToken: String = KeychainHelper.load(key: "storage_dropbox_token")
    @State private var onedriveToken: String = KeychainHelper.load(key: "storage_onedrive_token")
    @State private var customRestToken: String = KeychainHelper.load(key: "storage_custom_rest_token")
    @State private var aiApiKey: String = ""

    var body: some View {
        NavigationStack {
            Form {
                // 區塊 1：可選多空間跨裝置同步（預設 Google Drive）
                Section {
                    Picker("同步儲存空間", selection: $vm.settings.storageProvider) {
                        ForEach(StorageProviderKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    TextField("雲端同步資料夾名稱", text: $vm.settings.syncFolderName)

                    switch vm.settings.storageProvider {
                    case .googleDrive:
                        TextField("Google OAuth Client ID（可選）", text: $vm.settings.googleOAuthClientId)
                            .textInputAutocapitalization(.never)
                        SecureField("Google Drive Access Token（Keychain 安全保存）", text: $googleToken)
                    case .icloud:
                        Text("將原生同步至 iCloud Drive 的 Documents/\(vm.settings.syncFolderName)/library.json（需 Xcode 啟用 iCloud 權限）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .webdav:
                        TextField("WebDAV 伺服器網址（如 https://nas/dav）", text: $vm.settings.webdavUrl)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                        TextField("WebDAV 帳號", text: $vm.settings.webdavUsername)
                            .textInputAutocapitalization(.never)
                        SecureField("WebDAV 密碼", text: $webdavPassword)
                    case .dropbox:
                        SecureField("Dropbox Access Token", text: $dropboxToken)
                    case .onedrive:
                        SecureField("OneDrive Graph Access Token", text: $onedriveToken)
                    case .customRest:
                        TextField("自訂儲存 URL (GET/PUT JSON)", text: $vm.settings.customRestUrl)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                        SecureField("Bearer Token（可選）", text: $customRestToken)
                    case .local:
                        Text("目前僅儲存在本機 iPhone，不上傳外部空間。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button("☁️ 儲存並立即同步") {
                        saveAllSecrets()
                        Task { await vm.syncWithCloud() }
                    }
                } header: {
                    Text("跨裝置儲存同步空間（預設 Google Drive，可自由切換）")
                }

                // 區塊 2：混合免費 AI + 多供應商 BYOK API Key
                Section {
                    Picker("AI 分類整理引擎", selection: $vm.settings.aiProvider) {
                        ForEach(AIProviderKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .onChange(of: vm.settings.aiProvider) { _, newProv in
                        aiApiKey = KeychainHelper.load(key: "ai_api_key_\(newProv.rawValue)")
                    }

                    if vm.settings.aiProvider == .onDeviceFree {
                        Text("完全免費免 API Key！使用 iPhone 內建 Apple Vision OCR＋Apple Foundation Models（iOS 26+，舊機自動降級規則整理）＋免費 MapKit 查地址與座標。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        SecureField("API Key（僅存於 iOS Keychain）", text: $aiApiKey)
                        TextField("模型名稱（留空使用預設型號）", text: $vm.settings.aiModel)
                            .textInputAutocapitalization(.never)
                        if vm.settings.aiProvider == .custom {
                            TextField("OpenAI 相容端點 Base URL", text: $vm.settings.customAIBaseUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                        }
                    }
                } header: {
                    Text("AI 分類引擎（免 Key 本機免費優先・可選填各家 API Key）")
                }

                // 區塊 3：選填無狀態解析後端與一鍵去重
                Section {
                    TextField("無狀態解析服務位址（選填，如 http://192.168.1.10:8000）", text: $vm.settings.backendParserUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                    Button("🧹 立即掃描並刪除重複店家／美食／商品") {
                        vm.deduplicateNow()
                    }
                    Button("💾 儲存所有設定") {
                        saveAllSecrets()
                        vm.showToast("設定已安全儲存於本機 Keychain")
                    }
                } header: {
                    Text("解析服務與資料整理")
                }
            }
            .navigationTitle("系統設定")
            .onAppear {
                aiApiKey = KeychainHelper.load(key: "ai_api_key_\(vm.settings.aiProvider.rawValue)")
            }
        }
    }

    private func saveAllSecrets() {
        KeychainHelper.save(googleToken, key: "storage_google_access_token")
        KeychainHelper.save(webdavPassword, key: "storage_webdav_password")
        KeychainHelper.save(dropboxToken, key: "storage_dropbox_token")
        KeychainHelper.save(onedriveToken, key: "storage_onedrive_token")
        KeychainHelper.save(customRestToken, key: "storage_custom_rest_token")
        if vm.settings.aiProvider != .onDeviceFree {
            KeychainHelper.save(aiApiKey, key: "ai_api_key_\(vm.settings.aiProvider.rawValue)")
        }
        vm.saveToDisk()
    }
}
