import Foundation

/// iOS 可插拔多雲端空間同步服務：
/// 預設 Google Drive（與電腦 Web 端讀寫相同的 Collist/library.json），
/// 可自由切換 Apple iCloud Drive、WebDAV（NAS / Nextcloud / pCloud）、Dropbox、OneDrive、自訂 REST 或純本機。
actor CloudSyncService {
    struct SyncResult {
        let bundle: LibraryBundle
        let dedupRemovedCount: Int
        let message: String
    }

    enum SyncError: LocalizedError {
        case missingCredential(String)
        case remoteFailure(String)

        var errorDescription: String? {
            switch self {
            case .missingCredential(let msg): return msg
            case .remoteFailure(let msg): return msg
            }
        }
    }

    func sync(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        switch settings.storageProvider {
        case .local:
            let dedup = DeduplicationService.deduplicateLibrary(localBundle.items)
            var out = localBundle
            out.items = dedup.items
            return SyncResult(bundle: out, dedupRemovedCount: dedup.removedCount, message: "本機資料已保存")

        case .googleDrive:
            if let bm = settings.linkedFolderBookmark {
                return try syncWithLinkedFolder(bookmarkData: bm, folderName: settings.syncFolderName, localBundle: localBundle)
            }
            return try await syncGoogleDrive(localBundle: localBundle, settings: settings)

        case .icloud:
            if let bm = settings.linkedFolderBookmark {
                return try syncWithLinkedFolder(bookmarkData: bm, folderName: settings.syncFolderName, localBundle: localBundle)
            }
            return try await syncICloudDrive(localBundle: localBundle, settings: settings)

        case .webdav:
            return try await syncWebDAV(localBundle: localBundle, settings: settings)

        case .dropbox:
            if let bm = settings.linkedFolderBookmark {
                return try syncWithLinkedFolder(bookmarkData: bm, folderName: settings.syncFolderName, localBundle: localBundle)
            }
            return try await syncDropbox(localBundle: localBundle, settings: settings)

        case .onedrive:
            if let bm = settings.linkedFolderBookmark {
                return try syncWithLinkedFolder(bookmarkData: bm, folderName: settings.syncFolderName, localBundle: localBundle)
            }
            return try await syncOneDrive(localBundle: localBundle, settings: settings)

        case .customRest:
            return try await syncCustomRest(localBundle: localBundle, settings: settings)
        }
    }

    // MARK: - 1. Google Drive（預設，與電腦 Web 端 100% 互通）

    private func syncGoogleDrive(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        let token = await OAuthPKCEService.refreshTokenIfNeeded(provider: .googleDrive, clientId: settings.googleOAuthClientId)
            ?? KeychainHelper.load(key: "storage_google_access_token")
        guard !token.isEmpty else {
            throw SyncError.missingCredential("請先在設定頁完成 Google Drive 登入授權或填入 Access Token。")
        }
        let folderName = settings.syncFolderName.isEmpty ? "Collist" : settings.syncFolderName
        let folderId = try await ensureGoogleDriveFolder(name: folderName, token: token)
        let existingId = try await findGoogleDriveFile(folderId: folderId, fileName: "library.json", token: token)

        var remote = LibraryBundle()
        if let fileId = existingId {
            var dlReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?alt=media")!)
            dlReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await URLSession.shared.data(for: dlReq)
            if (resp as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
                remote = decoded
            }
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        let payload = try encodePrettyJSON(merged)

        if let fileId = existingId {
            var upReq = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files/\(fileId)?uploadType=media")!)
            upReq.httpMethod = "PATCH"
            upReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            upReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            upReq.httpBody = payload
            let (_, resp) = try await URLSession.shared.data(for: upReq)
            guard let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                throw SyncError.remoteFailure("Google Drive 更新檔案失敗")
            }
        } else {
            let boundary = "Boundary-\(UUID().uuidString)"
            var upReq = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart")!)
            upReq.httpMethod = "POST"
            upReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            upReq.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

            let metaJson = #"{"name":"library.json","parents":["\#(folderId)"]}"#
            var body = Data()
            body.append("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n\(metaJson)\r\n".data(using: .utf8)!)
            body.append("--\(boundary)\r\nContent-Type: application/json\r\n\r\n".data(using: .utf8)!)
            body.append(payload)
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            upReq.httpBody = body
            let (_, resp) = try await URLSession.shared.data(for: upReq)
            guard let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                throw SyncError.remoteFailure("Google Drive 建立 library.json 失敗")
            }
        }

        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至 Google Drive「\(folderName)/library.json」")
    }

    private func ensureGoogleDriveFolder(name: String, token: String) async throws -> String {
        let q = "name='\(name)' and mimeType='application/vnd.google-apps.folder' and trashed=false"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        var listReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?q=\(q)&fields=files(id,name)")!)
        listReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: listReq)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let files = json["files"] as? [[String: Any]],
           let firstId = files.first?["id"] as? String {
            return firstId
        }
        var createReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files")!)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "mimeType": "application/vnd.google-apps.folder"
        ])
        let (cData, _) = try await URLSession.shared.data(for: createReq)
        guard let cJson = try? JSONSerialization.jsonObject(with: cData) as? [String: Any],
              let id = cJson["id"] as? String else {
            throw SyncError.remoteFailure("無法在 Google Drive 建立同步資料夾")
        }
        return id
    }

    private func findGoogleDriveFile(folderId: String, fileName: String, token: String) async throws -> String? {
        let q = "'\(folderId)' in parents and name='\(fileName)' and trashed=false"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?q=\(q)&fields=files(id,name)")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let files = json?["files"] as? [[String: Any]]
        return files?.first?["id"] as? String
    }

    // MARK: - 2. Apple iCloud Drive 原生無縫同步

    private func syncICloudDrive(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            throw SyncError.missingCredential("未偵測到 iCloud Drive 權限，請確認 iPhone 已登入 iCloud 且 Xcode 已啟用 iCloud Capability。")
        }
        let folder = settings.syncFolderName.isEmpty ? "Collist" : settings.syncFolderName
        let dir = container.appendingPathComponent("Documents").appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("library.json")

        var remote = LibraryBundle()
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        let payload = try encodePrettyJSON(merged)
        try payload.write(to: fileURL, options: [.atomic])
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至 Apple iCloud Drive「\(folder)/library.json」")
    }

    // MARK: - 3. WebDAV（NAS / Nextcloud / pCloud / Koofr）

    private func syncWebDAV(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        let base = settings.webdavUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !base.isEmpty else {
            throw SyncError.missingCredential("請在設定頁填入 WebDAV 伺服器網址。")
        }
        let folder = settings.syncFolderName.isEmpty ? "Collist" : settings.syncFolderName
        let pass = KeychainHelper.load(key: "storage_webdav_password")
        let authHeader = "Basic " + Data("\(settings.webdavUsername):\(pass)".utf8).base64EncodedString()

        if let folderURL = URL(string: "\(base)/\(folder)") {
            var mk = URLRequest(url: folderURL)
            mk.httpMethod = "MKCOL"
            mk.setValue(authHeader, forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: mk)
        }

        guard let fileURL = URL(string: "\(base)/\(folder)/library.json") else {
            throw SyncError.remoteFailure("WebDAV URL 格式無效")
        }

        var remote = LibraryBundle()
        var getReq = URLRequest(url: fileURL)
        getReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let (data, resp) = try? await URLSession.shared.data(for: getReq),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        var putReq = URLRequest(url: fileURL)
        putReq.httpMethod = "PUT"
        putReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
        putReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        putReq.httpBody = try encodePrettyJSON(merged)
        let (_, resp) = try await URLSession.shared.data(for: putReq)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw SyncError.remoteFailure("WebDAV 上傳失敗")
        }
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至 WebDAV「\(folder)/library.json」")
    }

    // MARK: - 4. Dropbox / OneDrive / 自訂 REST

    private func syncDropbox(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        let token = await OAuthPKCEService.refreshTokenIfNeeded(provider: .dropbox, clientId: settings.dropboxClientId)
            ?? KeychainHelper.load(key: "storage_dropbox_token")
        guard !token.isEmpty else { throw SyncError.missingCredential("請在設定頁完成 Dropbox 登入或填入 Access Token。") }
        let path = "/\(settings.syncFolderName.isEmpty ? "Collist" : settings.syncFolderName)/library.json"

        var remote = LibraryBundle()
        var dlReq = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        dlReq.httpMethod = "POST"
        dlReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        dlReq.setValue(#"{"path":"\#(path)"}"#, forHTTPHeaderField: "Dropbox-API-Arg")
        if let (data, resp) = try? await URLSession.shared.data(for: dlReq),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        var upReq = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/upload")!)
        upReq.httpMethod = "POST"
        upReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        upReq.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        upReq.setValue(#"{"path":"\#(path)","mode":"overwrite","mute":true}"#, forHTTPHeaderField: "Dropbox-API-Arg")
        upReq.httpBody = try encodePrettyJSON(merged)
        let (_, resp) = try await URLSession.shared.data(for: upReq)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw SyncError.remoteFailure("Dropbox 上傳失敗")
        }
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至 Dropbox「\(path)」")
    }

    private func syncOneDrive(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        let token = await OAuthPKCEService.refreshTokenIfNeeded(provider: .onedrive, clientId: settings.onedriveClientId)
            ?? KeychainHelper.load(key: "storage_onedrive_token")
        guard !token.isEmpty else { throw SyncError.missingCredential("請在設定頁完成 OneDrive 登入或填入 Graph Access Token。") }
        let folder = settings.syncFolderName.isEmpty ? "Collist" : settings.syncFolderName
        guard let endpoint = URL(string: "https://graph.microsoft.com/v1.0/me/drive/root:/\(folder)/library.json:/content") else {
            throw SyncError.remoteFailure("OneDrive 路徑格式錯誤")
        }

        var remote = LibraryBundle()
        var dlReq = URLRequest(url: endpoint)
        dlReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let (data, resp) = try? await URLSession.shared.data(for: dlReq),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        var upReq = URLRequest(url: endpoint)
        upReq.httpMethod = "PUT"
        upReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        upReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        upReq.httpBody = try encodePrettyJSON(merged)
        let (_, resp) = try await URLSession.shared.data(for: upReq)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw SyncError.remoteFailure("OneDrive 上傳失敗")
        }
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至 OneDrive「/\(folder)/library.json」")
    }

    private func syncCustomRest(localBundle: LibraryBundle, settings: AppSettings) async throws -> SyncResult {
        guard let endpoint = URL(string: settings.customRestUrl.trimmingCharacters(in: .whitespaces)) else {
            throw SyncError.missingCredential("請在設定頁填入自訂儲存空間 URL。")
        }
        let token = KeychainHelper.load(key: "storage_custom_rest_token")

        var remote = LibraryBundle()
        var getReq = URLRequest(url: endpoint)
        if !token.isEmpty { getReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let (data, resp) = try? await URLSession.shared.data(for: getReq),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        var putReq = URLRequest(url: endpoint)
        putReq.httpMethod = "PUT"
        putReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { putReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        putReq.httpBody = try encodePrettyJSON(merged)
        let (_, resp) = try await URLSession.shared.data(for: putReq)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw SyncError.remoteFailure("自訂儲存空間寫入失敗")
        }
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已同步至自訂雲端空間")
    }

    // MARK: - 5. iOS 檔案 App 萬用雙向同步（支援任何掛載於 Files App 的雲端空間）

    func syncWithLinkedFolder(bookmarkData: Data, folderName: String, localBundle: LibraryBundle) throws -> SyncResult {
        var isStale = false
        let baseURL = try URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
        let accessed = baseURL.startAccessingSecurityScopedResource()
        defer { if accessed { baseURL.stopAccessingSecurityScopedResource() } }

        let cleanFolder = folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Collist" : folderName
        let targetDir: URL
        if baseURL.lastPathComponent.caseInsensitiveCompare(cleanFolder) == .orderedSame {
            targetDir = baseURL
        } else {
            targetDir = baseURL.appendingPathComponent(cleanFolder, isDirectory: true)
            try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }
        let fileURL = targetDir.appendingPathComponent("library.json")

        var remote = LibraryBundle()
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        let payload = try encodePrettyJSON(merged)
        try payload.write(to: fileURL, options: [.atomic])
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已自動同步至「\(targetDir.lastPathComponent)/library.json」")
    }

    func syncWithLocalFile(url: URL, localBundle: LibraryBundle) throws -> SyncResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        var remote = LibraryBundle()
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LibraryBundle.self, from: data) {
            remote = decoded
        }

        let (merged, removed) = mergeBundles(local: localBundle, remote: remote)
        let payload = try encodePrettyJSON(merged)
        try payload.write(to: url, options: [.atomic])
        return SyncResult(bundle: merged, dedupRemovedCount: removed, message: "已與「\(url.lastPathComponent)」完成雙向合併同步")
    }

    func encodePrettyBundle(_ bundle: LibraryBundle) throws -> Data {
        try encodePrettyJSON(bundle)
    }

    // MARK: - 合併與自動去重

    private func mergeBundles(local: LibraryBundle, remote: LibraryBundle) -> (LibraryBundle, Int) {
        var byId: [String: SavedItem] = [:]
        for item in remote.items + local.items {
            if let prev = byId[item.id] {
                if item.updatedAt > prev.updatedAt { byId[item.id] = item }
            } else {
                byId[item.id] = item
            }
        }
        let dedup = DeduplicationService.deduplicateLibrary(Array(byId.values))
        var cols: [String: TripCollection] = [:]
        for c in remote.collections + local.collections { cols[c.id] = c }
        let cats = Array(NSOrderedSet(array: remote.categories + local.categories)) as? [String] ?? AppConstants.defaultCategories

        let bundle = LibraryBundle(
            schemaVersion: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            items: dedup.items.sorted { $0.updatedAt > $1.updatedAt },
            collections: Array(cols.values),
            categories: cats
        )
        return (bundle, dedup.removedCount)
    }

    private func encodePrettyJSON(_ bundle: LibraryBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(bundle)
    }
}
