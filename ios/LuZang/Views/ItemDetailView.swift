import PhotosUI
import SwiftUI

struct ItemDetailView: View {
    @EnvironmentObject var vm: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    let itemId: String
    @State private var isEditing = false
    @State private var draftTitle = ""
    @State private var draftCategory = "美食餐廳"
    @State private var draftOriginalName = ""
    @State private var draftGuide = ""
    @State private var draftAddress = ""
    @State private var draftContact = ""
    @State private var draftHours = ""
    @State private var draftPayment = ""
    @State private var draftSeasonal = ""

    @State private var supplementText = ""
    @State private var supplementPickerItems: [PhotosPickerItem] = []
    @State private var supplementImagesData: [Data] = []
    @State private var showRawArchive = false

    private var item: SavedItem? {
        vm.items.first { $0.id == itemId }
    }

    var body: some View {
        Group {
            if let item {
                if isEditing {
                    editorView(item)
                } else {
                    readerView(item)
                }
            } else {
                Text("找不到此收藏項目")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("關閉") { dismiss() }
            }
            if let item {
                ToolbarItem(placement: .primaryAction) {
                    Button(isEditing ? "儲存" : "編輯") {
                        if isEditing {
                            saveEdits(item)
                            isEditing = false
                        } else {
                            loadDraft(item)
                            isEditing = true
                        }
                    }
                }
            }
        }
    }

    private func readerView(_ item: SavedItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 封存原圖輪播（不強制翻譯照片）
                if !item.archivedImages.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("📷 封存原圖（完整保留原照片與原字，原網址失效亦不破圖）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(item.archivedImages) { img in
                                    if let uiImg = decodeDataUrl(img.dataUrl) {
                                        Image(uiImage: uiImg)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(maxHeight: 230)
                                            .clipShape(RoundedRectangle(cornerRadius: 14))
                                    }
                                }
                            }
                        }
                    }
                }

                // 標題與原文名
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("\(AppConstants.categoryIcon(item.category)) \(item.category)")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(Capsule())
                        if let loc = [item.country, item.city, item.area].compactMap({ $0 }).nilIfEmpty?.joined(separator: " · ") {
                            Text("📍 \(loc)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.indigo)
                        }
                    }
                    Text(item.title)
                        .font(.title2.weight(.bold))
                    if let orig = item.originalName, !orig.isEmpty {
                        HStack {
                            Text("原文名稱：\(orig)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            Button("複製") {
                                UIPasteboard.general.string = orig
                                vm.showToast("已複製原文名稱")
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                        }
                    }
                }

                // 待補充補件區塊
                if item.completeness == "needs_supplement" {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("📝 此卡片待補充資料")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(item.supplementReason ?? "請補傳貼文截圖或貼上貼文文字以補齊詳盡介紹。")
                            .font(.caption)
                        TextField("補貼店名、地址、內文或心得...", text: $supplementText, axis: .vertical)
                            .lineLimit(3...6)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            PhotosPicker(selection: $supplementPickerItems, maxSelectionCount: 4, matching: .images) {
                                Label("補傳截圖 (\(supplementImagesData.count))", systemImage: "photo.badge.plus")
                            }
                            .buttonStyle(.bordered)
                            .onChange(of: supplementPickerItems) { _, picks in
                                Task {
                                    var out: [Data] = []
                                    for p in picks {
                                        if let d = try? await p.loadTransferable(type: Data.self) { out.append(d) }
                                    }
                                    supplementImagesData = out
                                }
                            }
                            Spacer()
                            Button("✨ 補件重算") {
                                Task {
                                    await vm.supplement(item: item, additionalText: supplementText, additionalImages: supplementImagesData)
                                    supplementText = ""
                                    supplementImagesData = []
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(14)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }

                // 一鍵導航（Apple Maps / Google Maps）
                if item.placeInfo?.address != nil || item.placeInfo?.latitude != nil || item.souvenirInfo?.whereToBuy != nil {
                    HStack(spacing: 10) {
                        Button {
                            openAppleMaps(item)
                        } label: {
                            Label("Apple Maps 導航", systemImage: "map.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            openGoogleMaps(item)
                        } label: {
                            Label("Google Maps", systemImage: "location.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // 結構化關鍵資訊卡片（含聯絡方式、營業時間、付款方式、限定期間、來源標註）
                VStack(alignment: .leading, spacing: 8) {
                    infoRow("📍 地址／購買處", item.placeInfo?.address ?? item.souvenirInfo?.whereToBuy, prov: item.fieldProvenance["address"])
                    infoRow("📞 聯絡方式", item.placeInfo?.contactInfo, prov: item.fieldProvenance["contactInfo"], allowCopy: true)
                    infoRow("🚉 交通車站", item.placeInfo?.nearestStation)
                    infoRow("⏰ 營業時間", item.placeInfo?.openingHours, prov: item.fieldProvenance["openingHours"])
                    infoRow("💴 價位／退稅", item.placeInfo?.priceRange ?? item.souvenirInfo?.priceAndTaxFree)
                    infoRow("💳 付款方式", item.placeInfo?.paymentMethods ?? item.souvenirInfo?.paymentMethods, prov: item.fieldProvenance["paymentMethods"])
                    infoRow("🗓️ 適合季節／限定期間", item.placeInfo?.seasonalNote ?? item.souvenirInfo?.seasonalNote, prov: item.fieldProvenance["seasonalNote"])
                    infoRow("🧳 保存期限與攜帶注意", item.souvenirInfo?.shelfLifeAndCarryTip)
                    infoRow("📌 訂位／排隊提醒", item.placeInfo?.reservationTip)
                }

                // 核心重點（方案 1：精簡條列防失效版）
                VStack(alignment: .leading, spacing: 6) {
                    Text("📌 核心重點（精簡防失效版）")
                        .font(.headline)
                    markdownGuideView(item.detailedGuide)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }

                // 合輯拆解子項目清單（可勾選＋一鍵獨立卡片）
                if !item.subItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("📚 合輯拆解子項目（\(item.subItems.count) 項）")
                            .font(.headline)
                        ForEach(item.subItems) { sub in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(sub.title).font(.subheadline.weight(.bold))
                                        if let orig = sub.originalName {
                                            Text(orig).font(.caption).foregroundStyle(Color.accentColor)
                                        }
                                        Text(sub.summary).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(sub.promotedItemId == nil ? "獨立成卡片" : "已獨立") {
                                        Task { await vm.promoteSubItem(parentId: item.id, subItemId: sub.id) }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .disabled(sub.promotedItemId != nil)
                                }
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                // 原始內文／字幕備份摺疊區
                if let raw = item.rawArchiveText, !raw.isEmpty {
                    DisclosureGroup("🗄️ 原始貼文／影片字幕備份", isExpanded: $showRawArchive) {
                        Text(raw)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                }

                Button(role: .destructive) {
                    vm.deleteItem(id: item.id)
                    dismiss()
                } label: {
                    Label("刪除此收藏卡片", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .padding(.top, 8)
            }
            .padding()
        }
    }

    private func editorView(_ item: SavedItem) -> some View {
        Form {
            Section("基本資訊") {
                TextField("中文標題", text: $draftTitle)
                Picker("分類", selection: $draftCategory) {
                    ForEach(Array(Set(vm.visibleCategories + [draftCategory])).sorted(), id: \.self) { cat in
                        Text("\(AppConstants.categoryIcon(cat)) \(cat)").tag(cat)
                    }
                }
                TextField("原文店名／商品原名（不強制硬翻）", text: $draftOriginalName)
            }
            Section("地點、聯絡、營業與付款") {
                TextField("地址／購買地點", text: $draftAddress)
                TextField("聯絡方式（電話 / Email / IG / LINE）", text: $draftContact)
                TextField("營業時間", text: $draftHours)
                TextField("付款方式（現金／刷卡／電子支付）", text: $draftPayment)
                TextField("適合季節／限定期間", text: $draftSeasonal)
            }
            Section("核心重點（精簡條列）") {
                TextEditor(text: $draftGuide).frame(minHeight: 150)
            }
        }
    }

    private func loadDraft(_ item: SavedItem) {
        draftTitle = item.title
        draftCategory = item.category
        draftOriginalName = item.originalName ?? ""
        draftGuide = item.detailedGuide
        draftAddress = item.placeInfo?.address ?? item.souvenirInfo?.whereToBuy ?? ""
        draftContact = item.placeInfo?.contactInfo ?? ""
        draftHours = item.placeInfo?.openingHours ?? ""
        draftPayment = item.placeInfo?.paymentMethods ?? item.souvenirInfo?.paymentMethods ?? ""
        draftSeasonal = item.placeInfo?.seasonalNote ?? item.souvenirInfo?.seasonalNote ?? ""
    }

    private func saveEdits(_ item: SavedItem) {
        let prevAddr = (item.placeInfo?.address ?? item.souvenirInfo?.whereToBuy ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prevContact = (item.placeInfo?.contactInfo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prevHours = (item.placeInfo?.openingHours ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prevPay = (item.placeInfo?.paymentMethods ?? item.souvenirInfo?.paymentMethods ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prevSeason = (item.placeInfo?.seasonalNote ?? item.souvenirInfo?.seasonalNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let nextAddr = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextContact = draftContact.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextHours = draftHours.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextPay = draftPayment.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextSeason = draftSeasonal.trimmingCharacters(in: .whitespacesAndNewlines)

        var copy = item
        copy.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.category = draftCategory
        copy.originalName = draftOriginalName.isEmpty ? nil : draftOriginalName
        copy.detailedGuide = draftGuide
        var place = copy.placeInfo ?? PlaceInfo()
        place.address = nextAddr.isEmpty ? nil : nextAddr
        place.contactInfo = nextContact.isEmpty ? nil : nextContact
        place.openingHours = nextHours.isEmpty ? nil : nextHours
        place.paymentMethods = nextPay.isEmpty ? nil : nextPay
        place.seasonalNote = nextSeason.isEmpty ? nil : nextSeason
        copy.placeInfo = place
        if copy.category == "伴手禮購物" {
            var suv = copy.souvenirInfo ?? SouvenirInfo()
            suv.whereToBuy = nextAddr.isEmpty ? nil : nextAddr
            suv.paymentMethods = nextPay.isEmpty ? nil : nextPay
            suv.seasonalNote = nextSeason.isEmpty ? nil : nextSeason
            copy.souvenirInfo = suv
        }
        if nextAddr != prevAddr {
            if nextAddr.isEmpty { copy.fieldProvenance.removeValue(forKey: "address") }
            else { copy.fieldProvenance["address"] = "user_edited" }
        }
        if nextContact != prevContact {
            if nextContact.isEmpty { copy.fieldProvenance.removeValue(forKey: "contactInfo") }
            else { copy.fieldProvenance["contactInfo"] = "user_edited" }
        }
        if nextHours != prevHours {
            if nextHours.isEmpty { copy.fieldProvenance.removeValue(forKey: "openingHours") }
            else { copy.fieldProvenance["openingHours"] = "user_edited" }
        }
        if nextPay != prevPay {
            if nextPay.isEmpty { copy.fieldProvenance.removeValue(forKey: "paymentMethods") }
            else { copy.fieldProvenance["paymentMethods"] = "user_edited" }
        }
        if nextSeason != prevSeason {
            if nextSeason.isEmpty { copy.fieldProvenance.removeValue(forKey: "seasonalNote") }
            else { copy.fieldProvenance["seasonalNote"] = "user_edited" }
        }
        vm.updateItem(copy)
        vm.showToast("已儲存修改")
    }

    @ViewBuilder
    private func markdownGuideView(_ markdown: String) -> some View {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, rawLine in
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty {
                    Spacer().frame(height: 2)
                } else if line == "---" || line == "***" {
                    Divider()
                } else if line.hasPrefix("### ") {
                    Text(String(line.dropFirst(4)))
                        .font(.subheadline.weight(.bold))
                        .padding(.top, 4)
                } else if line.hasPrefix("## ") {
                    Text(String(line.dropFirst(3)))
                        .font(.headline.weight(.bold))
                        .padding(.top, 4)
                } else if line.hasPrefix("# ") {
                    Text(String(line.dropFirst(2)))
                        .font(.title3.weight(.bold))
                        .padding(.top, 4)
                } else if let attr = try? AttributedString(
                    markdown: line,
                    options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                ) {
                    Text(attr).font(.body)
                } else {
                    Text(line).font(.body)
                }
            }
        }
    }

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String?, prov: String? = nil, allowCopy: Bool = false) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(label).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    if allowCopy {
                        Button("複製") {
                            UIPasteboard.general.string = value
                            vm.showToast("已複製 \(label)")
                        }
                        .font(.caption2)
                    }
                    if prov == "verified_supplement" {
                        Text("地圖查證補充").font(.caption2).foregroundStyle(.indigo)
                    } else if prov == "user_edited" {
                        Text("手動編輯").font(.caption2).foregroundStyle(.green)
                    }
                }
                Text(value).font(.subheadline).textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func decodeDataUrl(_ dataUrl: String?) -> UIImage? {
        guard let du = dataUrl, let comma = du.firstIndex(of: ","),
              let data = Data(base64Encoded: String(du[du.index(after: comma)...])) else { return nil }
        return UIImage(data: data)
    }

    private func openAppleMaps(_ item: SavedItem) {
        let q = (item.originalName ?? item.title).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let urlStr: String
        if let lat = item.placeInfo?.latitude, let lon = item.placeInfo?.longitude {
            urlStr = "http://maps.apple.com/?ll=\(lat),\(lon)&q=\(q)"
        } else {
            let addr = (item.placeInfo?.address ?? item.souvenirInfo?.whereToBuy ?? item.title)
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            urlStr = "http://maps.apple.com/?q=\(addr)"
        }
        if let url = URL(string: urlStr) { UIApplication.shared.open(url) }
    }

    private func openGoogleMaps(_ item: SavedItem) {
        let q: String
        if let lat = item.placeInfo?.latitude, let lon = item.placeInfo?.longitude {
            q = "\(lat),\(lon)"
        } else {
            q = (item.placeInfo?.address ?? item.originalName ?? item.title)
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        }
        if let url = URL(string: "https://www.google.com/maps/search/?api=1&query=\(q)") {
            UIApplication.shared.open(url)
        }
    }
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
