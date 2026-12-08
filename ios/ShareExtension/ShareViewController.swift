import AVFoundation
import UIKit
import UniformTypeIdentifiers

/// 原生 iOS Share Extension：從 IG、Threads、TikTok、YouTube、Safari 或相簿點「分享」即可一鍵收入「旅藏」
final class ShareViewController: UIViewController {
    private let appGroupId = "group.com.luzang.shared"
    private let pasteboardPrefix = "COLLIST_SHARE_V1:"
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let openAppButton = UIButton(type: .system)
    private var pendingDeepLinkURL: URL?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.95)
        setupUI()
        processIncomingShare()
    }

    private func setupUI() {
        let card = UIView()
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 20
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(spinner)

        statusLabel.text = "正在轉存至旅藏..."
        statusLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(statusLabel)

        openAppButton.setTitle("🚀 立即開啟旅藏", for: .normal)
        openAppButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .bold)
        openAppButton.backgroundColor = .systemBlue
        openAppButton.setTitleColor(.white, for: .normal)
        openAppButton.layer.cornerRadius = 10
        openAppButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        openAppButton.isHidden = true
        openAppButton.addTarget(self, action: #selector(openAppButtonTapped), for: .touchUpInside)
        openAppButton.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(openAppButton)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -28),
            spinner.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            spinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            openAppButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            openAppButton.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            openAppButton.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18)
        ])
    }

    private func processIncomingShare() {
        let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
        let inboxDir = containerURL?.appendingPathComponent("PendingShares", isDirectory: true)
        if let inboxDir {
            try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        }

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let group = DispatchGroup()

        var capturedURL: String?
        var capturedTexts: [String] = []
        var savedImageFiles: [String] = []
        var savedVideoFile: String?
        let lock = NSLock()

        for extItem in items {
            if let attrTitle = extItem.attributedTitle?.string, !attrTitle.isEmpty {
                lock.lock()
                capturedTexts.append(attrTitle)
                lock.unlock()
            }
            if let attrText = extItem.attributedContentText?.string, !attrText.isEmpty {
                lock.lock()
                capturedTexts.append(attrText)
                lock.unlock()
            }
            for provider in extItem.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { obj, _ in
                        defer { group.leave() }
                        var resolved: String?
                        if let url = obj as? URL {
                            resolved = url.absoluteString
                        } else if let nsurl = obj as? NSURL, let s = nsurl.absoluteString {
                            resolved = s
                        } else if let str = obj as? String {
                            resolved = str.trimmingCharacters(in: .whitespacesAndNewlines)
                        } else if let data = obj as? Data, let str = String(data: data, encoding: .utf8) {
                            resolved = str.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        if let resolved, !resolved.isEmpty {
                            lock.lock()
                            capturedURL = capturedURL ?? resolved
                            lock.unlock()
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { obj, _ in
                        defer { group.leave() }
                        guard let inboxDir else { return }
                        var jpegData: Data?
                        if let url = obj as? URL, let raw = try? Data(contentsOf: url), let uiImg = UIImage(data: raw) {
                            jpegData = uiImg.jpegData(compressionQuality: 0.82)
                        } else if let uiImg = obj as? UIImage {
                            jpegData = uiImg.jpegData(compressionQuality: 0.82)
                        } else if let raw = obj as? Data, let uiImg = UIImage(data: raw) {
                            jpegData = uiImg.jpegData(compressionQuality: 0.82)
                        }
                        if let data = jpegData {
                            let fileName = "\(UUID().uuidString).jpg"
                            let fileURL = inboxDir.appendingPathComponent(fileName)
                            if (try? data.write(to: fileURL)) != nil {
                                lock.lock()
                                savedImageFiles.append(fileName)
                                lock.unlock()
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    group.enter()
                    provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { tempURL, _ in
                        defer { group.leave() }
                        guard let tempURL, let inboxDir else { return }
                        let frames = self.extractKeyframes(from: tempURL, maxFrames: 3)
                        for frameData in frames {
                            let fileName = "\(UUID().uuidString).jpg"
                            let fileURL = inboxDir.appendingPathComponent(fileName)
                            if (try? frameData.write(to: fileURL)) != nil {
                                lock.lock()
                                savedImageFiles.append(fileName)
                                lock.unlock()
                            }
                        }
                        if let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path),
                           let fileSize = attrs[.size] as? Int64,
                           fileSize > 0, fileSize <= 25 * 1024 * 1024 {
                            let ext = tempURL.pathExtension.isEmpty ? "mp4" : tempURL.pathExtension
                            let videoName = "\(UUID().uuidString).\(ext)"
                            let videoDest = inboxDir.appendingPathComponent(videoName)
                            if (try? FileManager.default.copyItem(at: tempURL, to: videoDest)) != nil {
                                lock.lock()
                                if savedVideoFile == nil {
                                    savedVideoFile = videoName
                                }
                                lock.unlock()
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { obj, _ in
                        defer { group.leave() }
                        if let txt = obj as? String, !txt.isEmpty {
                            lock.lock()
                            if txt.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("http"), capturedURL == nil {
                                capturedURL = txt.trimmingCharacters(in: .whitespacesAndNewlines)
                            } else {
                                capturedTexts.append(txt)
                            }
                            lock.unlock()
                        }
                    }
                }
            }
        }

        group.notify(queue: .main) {
            let textJoined = capturedTexts.joined(separator: "\n")
            if let inboxDir {
                let payload: [String: Any] = [
                    "id": UUID().uuidString,
                    "url": capturedURL as Any,
                    "text": textJoined,
                    "imageFileNames": savedImageFiles,
                    "videoFileName": savedVideoFile as Any,
                    "createdAt": ISO8601DateFormatter().string(from: Date())
                ]
                if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                    let target = inboxDir.appendingPathComponent("share_\(UUID().uuidString).json")
                    try? jsonData.write(to: target)
                }
                let pendingFiles = (try? FileManager.default.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil))?
                    .filter { $0.pathExtension == "json" }.count ?? 1
                if let appURL = URL(string: "luzang://ingest") {
                    self.pendingDeepLinkURL = appURL
                    self.openMainApp(url: appURL) { opened in
                        if opened {
                            self.finish(with: "✅ 已轉存（待整理 \(pendingFiles) 筆），正在開啟旅藏...", delay: 0.75)
                        } else {
                            self.showManualOpenButton(message: "✅ 已轉存（待整理 \(pendingFiles) 筆）\n請點下方按鈕開啟旅藏整理：")
                        }
                    }
                } else {
                    self.finish(with: "✅ 已成功轉存至旅藏！（待整理 \(pendingFiles) 筆）\n可繼續瀏覽，打開旅藏後將在背景自動 AI 分類。")
                }
            } else {
                self.openMainAppFallback(url: capturedURL, text: textJoined)
            }
        }
    }

    private func openMainAppFallback(url: String?, text: String) {
        var comps = URLComponents()
        comps.scheme = "luzang"
        comps.host = "share"
        var queryItems: [URLQueryItem] = []
        if let url, !url.isEmpty {
            queryItems.append(URLQueryItem(name: "url", value: url))
        }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanText.isEmpty {
            queryItems.append(URLQueryItem(name: "text", value: String(cleanText.prefix(2800))))
        }
        comps.queryItems = queryItems

        if let shareURL = comps.url, shareURL.absoluteString.count <= 6000 {
            pendingDeepLinkURL = shareURL
            openMainApp(url: shareURL) { opened in
                if opened {
                    self.finish(with: "✅ 正在開啟旅藏進行 AI 整理...", delay: 0.75)
                } else {
                    self.showManualOpenButton(message: "✅ 已擷取分享內容！請點下方按鈕直接開啟旅藏：")
                }
            }
            return
        }

        let payload: [String: Any] = [
            "id": UUID().uuidString,
            "url": url as Any,
            "text": text,
            "imageFileNames": [] as [String],
            "createdAt": ISO8601DateFormatter().string(from: Date())
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            UIPasteboard.general.string = pasteboardPrefix + data.base64EncodedString()
        }
        if let appURL = URL(string: "luzang://ingest") {
            pendingDeepLinkURL = appURL
            openMainApp(url: appURL) { opened in
                if opened {
                    self.finish(with: "✅ 已寫入剪貼簿，正在開啟旅藏...", delay: 0.75)
                } else {
                    self.showManualOpenButton(message: "✅ 已寫入剪貼簿！請點下方按鈕開啟旅藏：")
                }
            }
        } else {
            finish(with: "✅ 已成功轉存至旅藏！\n切回旅藏 App 後（若詢問貼上請點允許）將自動 AI 分類。")
        }
    }

    private func openMainApp(url: URL, completion: @escaping (Bool) -> Void) {
        // 先嘗試官方 extensionContext?.open（部分 iOS 版本對自家 URL scheme 有效）
        if let ctx = extensionContext {
            ctx.open(url) { success in
                if success {
                    DispatchQueue.main.async { completion(true) }
                    return
                }
                DispatchQueue.main.async {
                    let responderOpened = self.openViaResponderChain(url: url)
                    completion(responderOpened)
                }
            }
            return
        }
        completion(openViaResponderChain(url: url))
    }

    private func openViaResponderChain(url: URL) -> Bool {
        let modernSelector = sel_registerName("openURL:options:completionHandler:")
        let legacySelector = sel_registerName("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                if app.responds(to: modernSelector) {
                    typealias OpenFunc = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, ((Bool) -> Void)?) -> Void
                    let imp = app.method(for: modernSelector)
                    let fn = unsafeBitCast(imp, to: OpenFunc.self)
                    fn(app, modernSelector, url as NSURL, [:] as NSDictionary, nil)
                    return true
                }
            } else if current.responds(to: modernSelector) {
                typealias OpenFunc = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, ((Bool) -> Void)?) -> Void
                let imp = current.method(for: modernSelector)
                let fn = unsafeBitCast(imp, to: OpenFunc.self)
                fn(current, modernSelector, url as NSURL, [:] as NSDictionary, nil)
                return true
            } else if current.responds(to: legacySelector) {
                current.perform(legacySelector, with: url)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func showManualOpenButton(message: String) {
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.text = message
        openAppButton.isHidden = false
    }

    @objc private func openAppButtonTapped() {
        guard let url = pendingDeepLinkURL else {
            finish(with: "請手動切換回「旅藏」App。", delay: 0.4)
            return
        }
        extensionContext?.open(url) { _ in
            DispatchQueue.main.async {
                self.finish(with: "正在開啟旅藏...", delay: 0.35)
            }
        }
        _ = openViaResponderChain(url: url)
    }

    private func extractKeyframes(from videoURL: URL, maxFrames: Int) -> [Data] {
        let asset = AVURLAsset(url: videoURL)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)

        var results: [Data] = []
        let count = max(1, maxFrames)
        for idx in 0..<count {
            let ratio = count == 1 ? 0.2 : (Double(idx) + 0.5) / Double(count)
            let time = CMTime(seconds: duration * ratio, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil),
               let data = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.78) {
                results.append(data)
            }
        }
        return results
    }

    private func finish(with message: String, delay: TimeInterval = 1.2) {
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.text = message
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
