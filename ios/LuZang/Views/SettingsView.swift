import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var vm: LibraryViewModel

    @State private var googleToken: String = KeychainHelper.load(key: "storage_google_access_token")
    @State private var webdavPassword: String = KeychainHelper.load(key: "storage_webdav_password")
    @State private var dropboxToken: String = KeychainHelper.load(key: "storage_dropbox_token")
    @State private var onedriveToken: String = KeychainHelper.load(key: "storage_onedrive_token")
    @State private var customRestToken: String = KeychainHelper.load(key: "storage_custom_rest_token")
    @State private var aiApiKey: String = ""

    @State private var isSigningInOAuth = false
    @State private var isTestingAI = false
    @State private var aiTestResult: (ok: Bool, message: String)? = nil
    @State private var showFileImporter = false
    @State private var showFolderPicker = false
    @State private var showFileExporter = false
    @State private var exportDoc: LuZangJSONDocument?
    @State private var guideProvider: OAuthDriveProvider?

    var body: some View {
        NavigationStack {
            Form {
                // 區塊 0：外觀主題（預設暖米白，可切換深色／跟隨系統）
                Section {
                    Picker("外觀主題", selection: $vm.settings.themeMode) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .onChange(of: vm.settings.themeMode) { _, _ in
                        vm.saveToDisk()
                    }
                } header: {
                    Text("介面外觀")
                }

                // 區塊 1：可選多空間跨裝置同步（預設本機，可選雲端）
                Section {
                    Picker("同步儲存空間", selection: $vm.settings.storageProvider) {
                        ForEach(StorageProviderKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }

                    if vm.settings.storageProvider == .local {
                        Text("目前資料自動儲存在手機本機。若需跨裝置同步，可於上方選擇 Google Drive、OneDrive、Dropbox、iCloud 或自建伺服器。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        TextField("雲端同步資料夾名稱（預設 Collist）", text: $vm.settings.syncFolderName)
                        HStack(spacing: 8) {
                            Text("預設快選：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(["Collist", "旅藏"], id: \.self) { preset in
                                Button(preset) {
                                    vm.settings.syncFolderName = preset
                                    vm.saveToDisk()
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(vm.settings.syncFolderName == preset ? .accentColor : .secondary)
                            }
                            Spacer()
                        }

                        switch vm.settings.storageProvider {
                        case .googleDrive, .dropbox, .onedrive, .icloud:
                            VStack(alignment: .leading, spacing: 8) {
                                if let driveProvider = oauthProvider(for: vm.settings.storageProvider) {
                                    Button {
                                        openDriveAppOrWeb(for: driveProvider)
                                    } label: {
                                        HStack {
                                            Text("🌐 開啟 \(vm.settings.storageProvider.displayName) App（查看／建立資料夾）")
                                                .font(.subheadline.weight(.semibold))
                                            Spacer()
                                        }
                                    }
                                }
                                Button {
                                    showFolderPicker = true
                                } label: {
                                    HStack {
                                        Text(vm.settings.linkedFolderBookmark == nil
                                             ? "📂 透過系統「檔案」連結 \(vm.settings.storageProvider.displayName) 資料夾"
                                             : "✅ 已連結：\(vm.settings.linkedFolderName)（點此更換）")
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                    }
                                }
                                Text(vm.settings.storageProvider == .icloud
                                     ? "選好資料夾後，首次同步會自動建立 \(vm.settings.syncFolderName.isEmpty ? "Collist" : vm.settings.syncFolderName)/library.json 並記憶路徑。"
                                     : "提示：若系統選擇器停在「我的 iPhone」，請點左上角「< 瀏覽」→ 選擇「\(vm.settings.storageProvider.displayName)」，再選取或新建資料夾即可雙向同步。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if vm.settings.linkedFolderBookmark != nil {
                                    Button("解除連結此資料夾", role: .destructive) {
                                        vm.unlinkDriveFolder()
                                    }
                                    .font(.caption)
                                }
                            }

                            if vm.settings.storageProvider != .icloud {
                                DisclosureGroup("⚙️ 進階：改用 OAuth API / 手動 Token") {
                                    if vm.settings.storageProvider == .googleDrive {
                                        TextField("Google OAuth Client ID", text: $vm.settings.googleOAuthClientId)
                                            .textInputAutocapitalization(.never)
                                        oauthSignInBlock(provider: .googleDrive, clientId: vm.settings.googleOAuthClientId, tokenBinding: $googleToken)
                                        SecureField("或手動貼上 Access Token（選填）", text: $googleToken)
                                    } else if vm.settings.storageProvider == .dropbox {
                                        TextField("Dropbox App Key (Client ID)", text: $vm.settings.dropboxClientId)
                                            .textInputAutocapitalization(.never)
                                        oauthSignInBlock(provider: .dropbox, clientId: vm.settings.dropboxClientId, tokenBinding: $dropboxToken)
                                        SecureField("或手動貼上 Dropbox Access Token（選填）", text: $dropboxToken)
                                    } else if vm.settings.storageProvider == .onedrive {
                                        TextField("OneDrive Azure App Client ID", text: $vm.settings.onedriveClientId)
                                            .textInputAutocapitalization(.never)
                                        oauthSignInBlock(provider: .onedrive, clientId: vm.settings.onedriveClientId, tokenBinding: $onedriveToken)
                                        SecureField("或手動貼上 OneDrive Access Token（選填）", text: $onedriveToken)
                                    }
                                }
                                .font(.caption)
                            }
                        case .webdav:
                            Text("自建雲端伺服器（NAS / Nextcloud / WebDAV）：首次連線同步會自動建立 \(vm.settings.syncFolderName.isEmpty ? "Collist" : vm.settings.syncFolderName)/library.json。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            TextField("WebDAV 伺服器網址（如 https://nas/dav）", text: $vm.settings.webdavUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                            TextField("WebDAV 帳號", text: $vm.settings.webdavUsername)
                                .textInputAutocapitalization(.never)
                            SecureField("WebDAV 密碼", text: $webdavPassword)
                        case .customRest:
                            Text("自建 REST 端點（GET / PUT JSON）：")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            TextField("自訂儲存 URL (GET/PUT JSON)", text: $vm.settings.customRestUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                            SecureField("Bearer Token（可選）", text: $customRestToken)
                        case .local:
                            EmptyView()
                        }

                        Button("☁️ 儲存並立即同步") {
                            saveAllSecrets()
                            Task { await vm.syncWithCloud() }
                        }
                    }
                } header: {
                    Text("跨裝置儲存同步空間（預設本機，可自由切換）")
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
                        let status = AIOrganizerService.appleIntelligenceStatus()
                        if status.available {
                            Label("Apple 本機智慧整理已就緒（免 API Key）", systemImage: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else {
                            Text("⚠️ \(status.message)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }

                        DisclosureGroup("💡 本機免費 AI vs 免費 Gemini Key 差異（1 分鐘升級教學）") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("• **預設本機免費 AI**：免申請、完全離線整理文字（搭配 Apple MapKit ＋ OpenStreetMap ＋ Photon 查店），但無法像多模態 AI 直接「看懂」藝術字／斜拍招牌。")
                                Text("• **免費 Gemini Key（推薦升級）**：Google AI Studio **免綁信用卡**即可免費領取；填入後可直接**看圖辨識招牌＋即時 Google 搜尋查出電話與地址**。")
                                Text("申請 3 步驟：① 點下方連結登入 Google → ② 點「Create API key」複製 → ③ 點「切換為 Gemini」貼上並測試連線。")
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    Link("1. 前往免費申請 Key", destination: URL(string: "https://aistudio.google.com/apikey")!)
                                        .font(.caption.weight(.bold))
                                    Button("2. 切換為 Gemini") {
                                        vm.settings.aiProvider = .gemini
                                    }
                                    .font(.caption.weight(.bold))
                                }
                                .padding(.top, 2)
                            }
                            .font(.caption)
                            .padding(.vertical, 4)
                        }
                        .font(.caption.weight(.semibold))
                    } else {
                        SecureField("API Key（僅存於 iOS Keychain）", text: $aiApiKey)
                        TextField("模型名稱（留空使用預設型號）", text: $vm.settings.aiModel)
                            .textInputAutocapitalization(.never)
                        if vm.settings.aiProvider == .custom {
                            TextField("OpenAI 相容端點 Base URL", text: $vm.settings.customAIBaseUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                        }
                        Button {
                            saveAllSecrets()
                            aiTestResult = nil
                            isTestingAI = true
                            Task {
                                let res = await AIOrganizerService.testAIConnection(
                                    provider: vm.settings.aiProvider,
                                    apiKey: aiApiKey,
                                    model: vm.settings.aiModel,
                                    customBaseUrl: vm.settings.customAIBaseUrl
                                )
                                aiTestResult = res
                                isTestingAI = false
                                vm.showToast(res.message)
                            }
                        } label: {
                            HStack {
                                Text(isTestingAI ? "測試連線中..." : "⚡ 儲存並測試 AI 連線")
                                Spacer()
                                if isTestingAI { ProgressView() }
                            }
                        }
                        .disabled(isTestingAI)

                        if let aiTestResult {
                            Text(aiTestResult.ok ? "✅ \(aiTestResult.message)" : "❌ \(aiTestResult.message)")
                                .font(.caption)
                                .foregroundStyle(aiTestResult.ok ? .green : .red)
                        }
                    }
                } header: {
                    Text("AI 分類引擎（免 Key 本機免費優先・可選填各家 API Key）")
                }

                // 區塊 3：檔案 App 萬用同步（支援任意已掛載雲端硬碟）
                Section {
                    Button("📂 從檔案 App 雙向同步（選取 library.json）") {
                        showFileImporter = true
                    }
                    Button("📤 匯出 library.json 備份至檔案 App") {
                        if let data = vm.exportBundleData() {
                            exportDoc = LuZangJSONDocument(data: data)
                            showFileExporter = true
                        }
                    }
                } header: {
                    Text("萬用檔案同步（免 Client ID・支援任意雲端硬碟）")
                } footer: {
                    Text("只要 iPhone 已安裝 Google Drive、OneDrive、Dropbox、MEGA、pCloud 或 Box App，即可透過系統「檔案」直接對齊合併 library.json。")
                }

                // 區塊 5：旅藏（Collist）新手使用教學
                Section {
                    DisclosureGroup("📖 如何從 IG / FB / Threads / 截圖一鍵收藏") {
                        Text("1. 在 IG、FB、Threads、TikTok、Safari 或相簿點「分享」→ 滑到最右邊「更多」置頂「收到旅藏」。\n2. 點擊「收到旅藏」顯示轉存成功後即可繼續滑；切回旅藏會在背景佇列自動分類並顯示進度條。\n3. 若原貼文地址寫在發帖人留言區，可複製該留言或截圖補件，系統會優先擷取發帖人提供的地址與說明。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    DisclosureGroup("🗺️ 如何使用離我最近、國家城市篩選與排行程") {
                        Text("1. 新收藏會自動歸入「美食／景點／伴手禮」與對應國家城市，不會混入自訂行程。\n2. 允許定位後，首頁上方會顯示距離最近的 3 筆收藏與一鍵導航。\n3. 切換到底部「行程規劃」分頁，即可建立行程天數（Day 1 / Day 2...）並從收藏庫挑選卡片排入每日路線。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    DisclosureGroup("☁️ 如何與電腦 Web 版同步（Google Drive / 檔案 App）") {
                        Text("1. 預設資料自動儲存在手機本機；若需跨裝置同步，可在上方選擇「Google Drive」或使用「萬用檔案同步」匯出／匯入 library.json。\n2. 電腦開啟旅藏 Web 版並連線同一個雲端空間，即可雙端自動合併去重。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("使用教學（Collist 旅藏指南）")
                }

                // 區塊 4：選填無狀態解析後端與一鍵去重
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
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await vm.syncWithFilesApp(url: url) }
                }
            }
            .fileImporter(
                isPresented: $showFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await vm.linkDriveFolder(url: url) }
                }
            }
            .fileExporter(
                isPresented: $showFileExporter,
                document: exportDoc,
                contentType: .json,
                defaultFilename: "library.json"
            ) { result in
                switch result {
                case .success:
                    vm.showToast("已匯出 library.json")
                case .failure(let err):
                    vm.showToast("匯出失敗：\(err.localizedDescription)")
                }
            }
            .confirmationDialog(
                "尚未設定 \(guideProvider?.displayName ?? "雲端") Client ID",
                isPresented: Binding(
                    get: { guideProvider != nil },
                    set: { if !$0 { guideProvider = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("📂 直接透過檔案 App 選取 Drive 檔案（免 Client ID）") {
                    guideProvider = nil
                    showFileImporter = true
                }
                if let gp = guideProvider {
                    Button("🌐 開啟 \(gp.displayName)") {
                        openDriveAppOrWeb(for: gp)
                        guideProvider = nil
                    }
                    if gp == .googleDrive {
                        Button("🔑 前往 Google Cloud Console 取得 Client ID") {
                            if let url = URL(string: "https://console.cloud.google.com/apis/credentials") {
                                UIApplication.shared.open(url)
                            }
                            guideProvider = nil
                        }
                    }
                }
                Button("取消", role: .cancel) { guideProvider = nil }
            } message: {
                Text("若不想申請 OAuth Client ID，可直接點「透過檔案 App 選取」，只要手機有裝 Drive App 即可雙向同步。")
            }
        }
    }

    private func oauthProvider(for kind: StorageProviderKind) -> OAuthDriveProvider? {
        switch kind {
        case .googleDrive: return .googleDrive
        case .dropbox: return .dropbox
        case .onedrive: return .onedrive
        default: return nil
        }
    }

    private func openDriveAppOrWeb(for provider: OAuthDriveProvider) {
        let appScheme: String
        let webUrl: String
        switch provider {
        case .googleDrive:
            appScheme = "googledrive://"
            webUrl = "https://drive.google.com"
        case .dropbox:
            appScheme = "dbapi-2://"
            webUrl = "https://www.dropbox.com"
        case .onedrive:
            appScheme = "ms-onedrive://"
            webUrl = "https://onedrive.live.com"
        }
        if let appURL = URL(string: appScheme), UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
        } else if let web = URL(string: webUrl) {
            UIApplication.shared.open(web)
        }
    }

    @ViewBuilder
    private func oauthSignInBlock(
        provider: OAuthDriveProvider,
        clientId: String,
        tokenBinding: Binding<String>
    ) -> some View {
        let redirectHint = provider.redirectURI(scheme: vm.settings.googleRedirectScheme)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                let cleanId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleanId.isEmpty {
                    guideProvider = provider
                    return
                }
                Task {
                    isSigningInOAuth = true
                    defer { isSigningInOAuth = false }
                    do {
                        let token = try await OAuthPKCEService.shared.signIn(
                            provider: provider,
                            clientId: cleanId,
                            redirectScheme: vm.settings.googleRedirectScheme
                        )
                        tokenBinding.wrappedValue = token
                        vm.saveToDisk()
                        vm.showToast("已完成 \(provider.displayName) 授權，正在同步...")
                        await vm.syncWithCloud()
                    } catch {
                        vm.showToast(error.localizedDescription)
                    }
                }
            } label: {
                HStack {
                    Text(isSigningInOAuth ? "登入授權中..." : "🔐 一鍵登入 \(provider.displayName) 授權")
                    Spacer()
                    if !tokenBinding.wrappedValue.isEmpty {
                        Text("已授權").font(.caption).foregroundStyle(.green)
                    }
                }
            }
            .disabled(isSigningInOAuth)

            Text("Redirect URI：\(redirectHint)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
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

struct LuZangJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
