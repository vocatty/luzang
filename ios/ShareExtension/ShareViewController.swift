import UIKit
import UniformTypeIdentifiers

/// 原生 iOS Share Extension：從 IG、Threads、TikTok、YouTube、Safari 或相簿點「分享」即可一鍵收入「旅藏」
final class ShareViewController: UIViewController {
    private let appGroupId = "group.com.luzang.shared"
    private let statusLabel = UILabel()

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

        statusLabel.text = "正在收入旅藏並封存原始素材..."
        statusLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -28),
            statusLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            statusLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            statusLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24)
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
        let lock = NSLock()

        for extItem in items {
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
                        if let url = obj as? URL {
                            lock.lock()
                            capturedURL = capturedURL ?? url.absoluteString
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
                    "createdAt": ISO8601DateFormatter().string(from: Date())
                ]
                if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                    let target = inboxDir.appendingPathComponent("share_\(UUID().uuidString).json")
                    try? jsonData.write(to: target)
                }
                let pendingFiles = (try? FileManager.default.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil))?
                    .filter { $0.pathExtension == "json" }.count ?? 1
                self.finish(with: "✅ 已成功轉存至旅藏！（待整理 \(pendingFiles) 筆）\n可繼續瀏覽，打開旅藏後將在背景自動 AI 分類。")
            } else {
                self.openMainAppFallback(url: capturedURL, text: textJoined)
            }
        }
    }

    private func openMainAppFallback(url: String?, text: String) {
        var comps = URLComponents()
        comps.scheme = "luzang"
        comps.host = "share"
        var items: [URLQueryItem] = []
        if let url, !url.isEmpty { items.append(URLQueryItem(name: "url", value: url)) }
        if !text.isEmpty { items.append(URLQueryItem(name: "text", value: String(text.prefix(1500)))) }
        comps.queryItems = items

        guard let deepLink = comps.url else {
            finish(with: "無法建立分享連結，請改由旅藏內頁貼上。")
            return
        }
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(deepLink, options: [:], completionHandler: nil)
                finish(with: "✅ 已透過快速通道傳送至旅藏！")
                return
            }
            responder = r.next
        }
        finish(with: "⚠️ 免費自簽憑證未啟用 App Group，請改用旅藏內頁「＋」貼上連結。")
    }

    private func finish(with message: String) {
        statusLabel.text = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
