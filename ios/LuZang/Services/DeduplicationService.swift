import Foundation

/// 原生 iOS 智慧去重與自動合併引擎（與後端及電腦 Web 端規則 100% 一致，僅保留一份並自動刪除重複項目）
enum DeduplicationService {
    private static let trackingPrefixes = ["utm_", "fbclid", "igshid", "igsh", "si", "ref", "spm", "share_id", "s"]
    private static let noiseTokens = [
        "必吃", "必買", "推薦", "攻略", "開箱", "心得", "排隊名店", "超人氣",
        "日本", "東京", "大阪", "京都", "北海道", "沖繩", "首爾", "台北", "本店", "總店", "分店"
    ]

    static func normalizeURL(_ url: String?) -> String? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              var comps = URLComponents(string: raw),
              var host = comps.host?.lowercased() else {
            return nil
        }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m.") { host.removeFirst(2) }
        comps.scheme = "https"
        comps.host = host
        comps.path = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !comps.path.isEmpty { comps.path = "/" + comps.path }
        if let qItems = comps.queryItems {
            let kept = qItems.filter { item in
                let lk = item.name.lowercased()
                return !trackingPrefixes.contains { lk.hasPrefix($0) }
            }.sorted { $0.name < $1.name }
            comps.queryItems = kept.isEmpty ? nil : kept
        }
        comps.fragment = nil
        return comps.string
    }

    static func normalizeEntityName(_ name: String?) -> String {
        guard let name else { return "" }
        let normalized = name.precomposedStringWithCompatibilityMapping.lowercased()
        let allowed = CharacterSet.alphanumerics
        return String(normalized.unicodeScalars.filter { allowed.contains($0) })
    }

    private static func coreEntityName(_ name: String?) -> String {
        var norm = normalizeEntityName(name)
        for token in noiseTokens {
            norm = norm.replacingOccurrences(of: token, with: "")
        }
        return norm
    }

    private static func entityKeys(_ item: SavedItem) -> Set<String> {
        var keys = Set<String>()
        var candidates: [String] = []
        for raw in [item.title, item.originalName].compactMap({ $0 }) {
            candidates.append(raw)
            if let lead = raw.components(separatedBy: CharacterSet(charactersIn: "｜|—-:：")).first?.trimmingCharacters(in: .whitespaces), !lead.isEmpty {
                candidates.append(lead)
            }
            let noParen = raw.replacingOccurrences(of: #"[（(][^）)]*[）)]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !noParen.isEmpty { candidates.append(noParen) }
        }
        for cand in candidates {
            let n = normalizeEntityName(cand)
            if n.count >= 2 { keys.insert(n) }
            let c = coreEntityName(cand)
            if c.count >= 3 { keys.insert(c) }
        }
        if let brand = item.souvenirInfo?.brand, !brand.isEmpty {
            let combo = normalizeEntityName(brand + item.title)
            if combo.count >= 3 { keys.insert(combo) }
        }
        return keys
    }

    static func isDuplicate(_ a: SavedItem, _ b: SavedItem) -> (Bool, String?) {
        if a.id == b.id || a.deleted || b.deleted { return (false, nil) }

        // 合輯主卡片與獨立子卡片絕不互相合併
        if a.parentItemId == b.id || b.parentItemId == a.id { return (false, nil) }
        if a.subItems.isEmpty != b.subItems.isEmpty { return (false, nil) }

        let sameParentSiblings = a.parentItemId != nil && a.parentItemId == b.parentItemId
        if !sameParentSiblings {
            let urlsA = Set(([a.sourceUrl] + a.mergedSourceUrls).compactMap(normalizeURL))
            let urlsB = Set(([b.sourceUrl] + b.mergedSourceUrls).compactMap(normalizeURL))
            if !urlsA.isDisjoint(with: urlsB) {
                return (true, "相同來源網址")
            }
        }

        let sameCity = a.city != nil && b.city != nil && normalizeEntityName(a.city) == normalizeEntityName(b.city)
        let sameCat = a.category == b.category

        let origA = normalizeEntityName(a.originalName)
        let origB = normalizeEntityName(b.originalName)
        if origA.count >= 3 && origB.count >= 3 && (origA == origB || origA.contains(origB) || origB.contains(origA)) {
            if a.city == nil || b.city == nil || sameCity {
                return (true, "相同原文店名／品名")
            }
        }

        let keysA = entityKeys(a)
        let keysB = entityKeys(b)
        if !keysA.isDisjoint(with: keysB) && (sameCity || sameCat || (a.city == nil && b.city == nil)) {
            return (true, "相同店家／美食／商品名稱")
        }
        if sameCity && sameCat {
            for ka in keysA where ka.count >= 3 {
                for kb in keysB where kb.count >= 3 {
                    if ka.contains(kb) || kb.contains(ka) {
                        return (true, "相同店家／美食／商品名稱")
                    }
                }
            }
        }

        let addrA = normalizeEntityName(a.placeInfo?.address ?? a.souvenirInfo?.whereToBuy)
        let addrB = normalizeEntityName(b.placeInfo?.address ?? b.souvenirInfo?.whereToBuy)
        if sameCat && addrA.count >= 8 && addrB.count >= 8 && (addrA.contains(addrB) || addrB.contains(addrA)) {
            return (true, "相同地址與分類")
        }

        if let latA = a.placeInfo?.latitude, let lonA = a.placeInfo?.longitude,
           let latB = b.placeInfo?.latitude, let lonB = b.placeInfo?.longitude,
           abs(latA - latB) < 0.0005 && abs(lonA - lonB) < 0.0005 {
            let na = normalizeEntityName(a.title)
            let nb = normalizeEntityName(b.title)
            if !na.isEmpty && !nb.isEmpty && (na.contains(nb) || nb.contains(na)) {
                return (true, "相同座標與店名")
            }
        }
        return (false, nil)
    }

    private static func dedupStrings(_ a: [String], _ b: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for str in a + b {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalizeEntityName(trimmed)
            if !trimmed.isEmpty && !seen.contains(key) {
                seen.insert(key)
                result.append(trimmed)
            }
        }
        return result
    }

    static func deduplicateSubItems(_ list: [SubItem]) -> [SubItem] {
        var unique: [SubItem] = []
        var seen = Set<String>()
        for s in list {
            let key = normalizeEntityName(s.originalName ?? s.title)
            if !key.isEmpty && seen.contains(key) { continue }
            if !key.isEmpty { seen.insert(key) }
            unique.append(s)
        }
        return unique
    }

    static func mergeDuplicate(kept: SavedItem, duplicate: SavedItem) -> SavedItem {
        var m = kept
        m.originalName = m.originalName ?? duplicate.originalName
        m.subCategory = m.subCategory ?? duplicate.subCategory
        m.country = m.country ?? duplicate.country
        m.city = m.city ?? duplicate.city
        m.area = m.area ?? duplicate.area
        m.sourceAuthor = m.sourceAuthor ?? duplicate.sourceAuthor

        if m.completeness == "needs_supplement" && duplicate.completeness == "complete" {
            m.completeness = "complete"
            m.supplementReason = nil
        }

        let g1 = m.detailedGuide.trimmingCharacters(in: .whitespacesAndNewlines)
        let g2 = duplicate.detailedGuide.trimmingCharacters(in: .whitespacesAndNewlines)
        if g2.count > g1.count + 40 {
            m.detailedGuide = g2
        } else if !g2.isEmpty && !normalizeEntityName(g1).contains(normalizeEntityName(String(g2.prefix(60)))) {
            m.detailedGuide = g1.isEmpty ? g2 : "\(g1)\n\n---\n### 合併補充紀錄\n\(g2)"
        }

        m.highlights = dedupStrings(m.highlights, duplicate.highlights)
        m.warnings = dedupStrings(m.warnings, duplicate.warnings)
        m.tags = dedupStrings(m.tags, duplicate.tags)
        m.collectionIds = Array(NSOrderedSet(array: m.collectionIds + duplicate.collectionIds)) as? [String] ?? m.collectionIds
        m.subItems = deduplicateSubItems(m.subItems + duplicate.subItems)

        if let p2 = duplicate.placeInfo {
            var p1 = m.placeInfo ?? PlaceInfo()
            p1.address = p1.address ?? p2.address
            p1.nearestStation = p1.nearestStation ?? p2.nearestStation
            p1.latitude = p1.latitude ?? p2.latitude
            p1.longitude = p1.longitude ?? p2.longitude
            p1.openingHours = p1.openingHours ?? p2.openingHours
            p1.closedDays = p1.closedDays ?? p2.closedDays
            p1.priceRange = p1.priceRange ?? p2.priceRange
            p1.paymentMethods = p1.paymentMethods ?? p2.paymentMethods
            p1.seasonalNote = p1.seasonalNote ?? p2.seasonalNote
            p1.reservationTip = p1.reservationTip ?? p2.reservationTip
            p1.ticketPrice = p1.ticketPrice ?? p2.ticketPrice
            p1.recommendedDuration = p1.recommendedDuration ?? p2.recommendedDuration
            p1.mustOrder = dedupStrings(p1.mustOrder, p2.mustOrder)
            m.placeInfo = p1
        }

        if let s2 = duplicate.souvenirInfo {
            var s1 = m.souvenirInfo ?? SouvenirInfo()
            s1.brand = s1.brand ?? s2.brand
            s1.whereToBuy = s1.whereToBuy ?? s2.whereToBuy
            s1.priceAndTaxFree = s1.priceAndTaxFree ?? s2.priceAndTaxFree
            s1.paymentMethods = s1.paymentMethods ?? s2.paymentMethods
            s1.seasonalNote = s1.seasonalNote ?? s2.seasonalNote
            s1.flavorOrSpecs = s1.flavorOrSpecs ?? s2.flavorOrSpecs
            s1.shelfLifeAndCarryTip = s1.shelfLifeAndCarryTip ?? s2.shelfLifeAndCarryTip
            m.souvenirInfo = s1
        }

        // 合併來源網址
        var seenUrls = Set<String>()
        if let primary = normalizeURL(m.sourceUrl) { seenUrls.insert(primary) }
        var extraUrls: [String] = []
        for candidate in (m.mergedSourceUrls + [duplicate.sourceUrl].compactMap { $0 } + duplicate.mergedSourceUrls) {
            if let norm = normalizeURL(candidate), !seenUrls.contains(norm) {
                seenUrls.insert(norm)
                extraUrls.append(candidate)
            }
        }
        m.mergedSourceUrls = extraUrls

        // 合併原始文字備份
        let r1 = (m.rawArchiveText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let r2 = (duplicate.rawArchiveText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !r2.isEmpty && !r1.contains(r2) {
            m.rawArchiveText = r1.isEmpty ? r2 : "\(r1)\n\n---\n\(r2)"
        }

        // 合併封存原圖（上限 8 張）
        var seenImg = Set<String>()
        var imgs: [ArchivedImage] = []
        for img in m.archivedImages + duplicate.archivedImages {
            let sig = String((img.dataUrl ?? img.fileName).prefix(120))
            if !seenImg.contains(sig) {
                seenImg.insert(sig)
                imgs.append(img)
            }
        }
        m.archivedImages = Array(imgs.prefix(8))
        m.updatedAt = ISO8601DateFormatter().string(from: Date())
        return m
    }

    static func insertOrDeduplicate(existing: [SavedItem], incoming: SavedItem) -> (items: [SavedItem], keptItem: SavedItem, wasDuplicate: Bool, reason: String?) {
        for idx in existing.indices {
            let (dup, reason) = isDuplicate(existing[idx], incoming)
            if dup {
                var next = existing
                let merged = mergeDuplicate(kept: existing[idx], duplicate: incoming)
                next[idx] = merged
                return (next, merged, true, reason)
            }
        }
        var clean = incoming
        clean.subItems = deduplicateSubItems(clean.subItems)
        return ([clean] + existing, clean, false, nil)
    }

    static func deduplicateLibrary(_ items: [SavedItem]) -> (items: [SavedItem], removedCount: Int) {
        var kept: [SavedItem] = []
        var removedCount = 0
        for item in items where !item.deleted {
            if let idx = kept.firstIndex(where: { isDuplicate($0, item).0 }) {
                kept[idx] = mergeDuplicate(kept: kept[idx], duplicate: item)
                removedCount += 1
            } else {
                var clean = item
                clean.subItems = deduplicateSubItems(clean.subItems)
                kept.append(clean)
            }
        }
        return (kept, removedCount)
    }
}
