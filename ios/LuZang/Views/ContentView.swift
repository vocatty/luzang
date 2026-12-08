import SwiftUI

struct ContentView: View {
    @EnvironmentObject var vm: LibraryViewModel
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var locationService = LocationService()
    @State private var showAddSheet = false
    @State private var showSidebar = false
    @State private var selectedItem: SavedItem?
    @State private var showNewCollectionAlert = false
    @State private var newCollectionName = ""
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""
    @State private var renamingCollection: TripCollection?
    @State private var renameCollectionName = ""

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ZStack(alignment: .leading) {
            TabView {
                libraryTab
                    .tabItem {
                        Label("收藏庫", systemImage: "square.grid.2x2.fill")
                    }

                MapExplorerView(onSelectItem: { selectedItem = $0 })
                    .tabItem {
                        Label("地圖導航", systemImage: "map.fill")
                    }

                TripPlannerView(onSelectItem: { selectedItem = $0 })
                    .tabItem {
                        Label("行程規劃", systemImage: "calendar.badge.clock")
                    }

                SettingsView()
                    .tabItem {
                        Label("設定", systemImage: "gearshape.fill")
                    }
            }
            .tint(Color(red: 0.85, green: 0.42, blue: 0.26))

            if showSidebar {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.22)) { showSidebar = false }
                    }
                sidebarDrawer
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeOut(duration: 0.22), value: showSidebar)
        .sheet(isPresented: $showAddSheet) {
            AddItemView()
                .environmentObject(vm)
        }
        .sheet(item: $selectedItem) { item in
            NavigationStack {
                ItemDetailView(itemId: item.id)
                    .environmentObject(vm)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = vm.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.toastMessage)
        .task {
            locationService.requestLocationIfNeeded()
        }
        .alert("新增自訂行程", isPresented: $showNewCollectionAlert) {
            TextField("例如：東京 2027 春季", text: $newCollectionName)
            Button("取消", role: .cancel) {}
            Button("建立") {
                let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                vm.addCollection(name: name.isEmpty ? "新行程 \(vm.collections.count + 1)" : name)
            }
        }
        .alert("新增自訂分類", isPresented: $showNewCategoryAlert) {
            TextField("例如：住宿飯店、咖啡廳", text: $newCategoryName)
            Button("取消", role: .cancel) {}
            Button("建立") {
                vm.addCustomCategory(newCategoryName)
            }
        }
    }

    private var displayedItems: [SavedItem] {
        let base = vm.filteredItems
        guard vm.sortByDistance, locationService.currentLocation != nil else { return base }
        return base.sorted { a, b in
            let da = locationService.distanceMeters(to: a) ?? .greatestFiniteMagnitude
            let db = locationService.distanceMeters(to: b) ?? .greatestFiniteMagnitude
            return da < db
        }
    }

    private var nearestItems: [(item: SavedItem, distance: Double)] {
        guard locationService.currentLocation != nil else { return [] }
        return vm.items
            .filter { !$0.deleted }
            .compactMap { item in
                guard let d = locationService.distanceMeters(to: item) else { return nil }
                return (item, d)
            }
            .sorted { $0.distance < $1.distance }
            .prefix(3)
            .map { $0 }
    }

    private var libraryTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 上方精簡篩選列：全部、離我最近、以及動態出現的國家
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "✨ 全部 (\(vm.countForCategory(nil)))", active: vm.selectedCategory == nil && vm.selectedCountry == nil && !vm.sortByDistance) {
                                vm.clearAllFilters()
                            }
                            filterChip(
                                title: "📍 離我最近",
                                active: vm.sortByDistance
                            ) {
                                locationService.requestLocationIfNeeded()
                                vm.sortByDistance.toggle()
                            }
                            ForEach(vm.availableCountries, id: \.self) { country in
                                let cnt = vm.countForCountry(country)
                                filterChip(title: "\(countryFlag(country)) \(country) (\(cnt))", active: vm.selectedCountry == country) {
                                    vm.selectedCountry = (vm.selectedCountry == country) ? nil : country
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    // 城市快捷篩選（點選國家後才展開該國家的城市）
                    if let selectedCountry = vm.selectedCountry, !vm.availableCities.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                filterChip(title: "\(selectedCountry)全部城市", active: vm.selectedCity == nil, compact: true) {
                                    vm.selectedCity = nil
                                }
                                ForEach(vm.availableCities, id: \.self) { city in
                                    let cnt = vm.countForCity(city, in: selectedCountry)
                                    filterChip(title: "📍 \(city) (\(cnt))", active: vm.selectedCity == city, compact: true) {
                                        vm.selectedCity = (vm.selectedCity == city) ? nil : city
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    // 📍 離你最近的收藏（定位已啟用且有座標資料時顯示前 3 筆）
                    if !nearestItems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("📍 離你最近的收藏")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Text("前 \(nearestItems.count) 筆")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(nearestItems, id: \.item.id) { entry in
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("📍 \(LocationService.formatDistance(entry.distance))")
                                                .font(.caption2.weight(.bold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.accentColor.opacity(0.15))
                                                .foregroundStyle(Color.accentColor)
                                                .clipShape(Capsule())
                                            Text(entry.item.title)
                                                .font(.subheadline.weight(.bold))
                                                .lineLimit(1)
                                            Text([entry.item.city, entry.item.placeInfo?.paymentMethods].compactMap { $0 }.joined(separator: " · "))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            Button {
                                                openAppleMaps(for: entry.item)
                                            } label: {
                                                Label("導航", systemImage: "location.fill")
                                                    .font(.caption2.weight(.bold))
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .controlSize(.mini)
                                        }
                                        .frame(width: 175, alignment: .leading)
                                        .padding(10)
                                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                                        .onTapGesture { selectedItem = entry.item }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }

                    // 目前生效的篩選條件提示條（含一鍵清除）
                    if vm.hasActiveFilter {
                        HStack(spacing: 8) {
                            Text("篩選：\(activeFilterSummary)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                vm.clearAllFilters()
                            } label: {
                                Label("清除", systemImage: "xmark.circle.fill")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                    }

                    if let clipURL = vm.pendingClipboardURL {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("📋 偵測到新複製的連結")
                                .font(.caption.weight(.bold))
                            Text(clipURL)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            HStack(spacing: 10) {
                                Button("一鍵匯入整理") {
                                    Task { await vm.importPendingClipboardURL() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("略過") {
                                    vm.dismissPendingClipboardURL()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                    }

                    if vm.pendingScreenshotsCount > 0 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("📸 偵測到相簿有 \(vm.pendingScreenshotsCount) 張新截圖，要匯入旅藏嗎？")
                                .font(.caption.weight(.bold))
                            HStack(spacing: 10) {
                                Button("全選匯入整理") {
                                    Task { await vm.importDetectedScreenshots() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("略過") {
                                    vm.dismissDetectedScreenshots()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                    }

                    if !vm.isProcessing && !vm.pendingDeleteAssetIds.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("🗑️ \(vm.pendingDeleteAssetIds.count) 張截圖已封存進旅藏，要從相簿刪除釋放空間嗎？")
                                .font(.caption.weight(.bold))
                            HStack(spacing: 10) {
                                Button("從相簿刪除", role: .destructive) {
                                    Task { await vm.deleteImportedScreenshotsFromPhotos() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("保留原圖") {
                                    vm.pendingDeleteAssetIds = []
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                    }

                    if vm.queuePendingCount > 0 || vm.isProcessing {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("⏳ AI 處理整理中")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Text("\(Int(min(100, max(5, vm.aiProgressValue * 100))))%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                                if vm.queuePendingCount > 0 {
                                    Text("待處理 \(vm.queuePendingCount) 筆")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.accentColor.opacity(0.16))
                                        .foregroundStyle(Color.accentColor)
                                        .clipShape(Capsule())
                                }
                            }
                            ProgressView(
                                value: min(1.0, max(0.05, vm.aiProgressValue)),
                                total: 1.0
                            )
                            .tint(Color.accentColor)
                            .animation(.easeInOut(duration: 0.3), value: vm.aiProgressValue)

                            Text(vm.aiProgressStage.isEmpty
                                 ? (vm.queueTotalCount > 0 ? "已完成 \(vm.queueCompletedCount) / \(vm.queueTotalCount) 筆，可繼續瀏覽其他卡片" : "正在分析內容與補齊店家資訊...")
                                 : vm.aiProgressStage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                    }

                    if displayedItems.isEmpty {
                        ContentUnavailableView(
                            "尚無收藏卡片",
                            systemImage: "sparkles.rectangle.stack",
                            description: Text("點右上角「＋」貼上網址或挑選截圖，或在 IG／YouTube／相簿點「分享 → 收到旅藏」。")
                        )
                        .padding(.top, 40)
                    } else if vm.viewAsList {
                        LazyVStack(spacing: 10) {
                            ForEach(displayedItems) { item in
                                ItemCardView(
                                    item: item,
                                    listMode: true,
                                    distanceText: locationService.distanceMeters(to: item).map { LocationService.formatDistance($0) }
                                )
                                .onTapGesture { selectedItem = item }
                            }
                        }
                        .padding(.horizontal)
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(displayedItems) { item in
                                ItemCardView(
                                    item: item,
                                    listMode: false,
                                    distanceText: locationService.distanceMeters(to: item).map { LocationService.formatDistance($0) }
                                )
                                .onTapGesture { selectedItem = item }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 10)
            }
            .background(colorScheme == .light ? Color(red: 0.980, green: 0.973, blue: 0.961) : Color(.systemBackground))
            .navigationTitle("旅藏")
            .searchable(text: $vm.searchQuery, prompt: "搜尋店名（含原文）、伴手禮、城市、付款方式...")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) { showSidebar.toggle() }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("開啟側邊欄選單")
                    Button {
                        vm.viewAsList.toggle()
                    } label: {
                        Image(systemName: vm.viewAsList ? "rectangle.grid.1x2" : "square.grid.2x2")
                    }
                    .accessibilityLabel("切換單欄大卡片或雙欄格狀")
                    Button {
                        vm.deduplicateNow()
                    } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .accessibilityLabel("掃描並自動去重")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        vm.handlePasteToSearchOrImport()
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .accessibilityLabel("貼上並搜尋或匯入網址")
                    if vm.settings.storageProvider != .local {
                        Button {
                            Task { await vm.syncWithCloud() }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        }
                        .accessibilityLabel("同步至 \(vm.settings.storageProvider.displayName)")
                    }
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
            }
        }
    }

    private func openAppleMaps(for item: SavedItem) {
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

    private var sidebarDrawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("旅藏 · Collist")
                        .font(.title3.weight(.bold))
                    Text("共 \(vm.items.filter { !$0.deleted }.count) 筆收藏")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showSidebar = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        sidebarSectionTitle("快速檢視")
                        sidebarRow(
                            icon: "sparkles",
                            title: "全部收藏",
                            count: vm.items.filter { !$0.deleted }.count,
                            active: vm.selectedCategory == nil && vm.selectedCity == nil && vm.selectedCollectionId == nil && !vm.onlyNeedsSupplement
                        ) {
                            vm.selectedCategory = nil
                            vm.selectedCountry = nil
                            vm.selectedCity = nil
                            vm.selectedCollectionId = nil
                            vm.onlyNeedsSupplement = false
                            showSidebar = false
                        }
                        sidebarRow(
                            icon: "exclamationmark.circle",
                            title: "待補充資料",
                            count: vm.items.filter { !$0.deleted && $0.completeness == "needs_supplement" }.count,
                            active: vm.onlyNeedsSupplement
                        ) {
                            vm.onlyNeedsSupplement = true
                            vm.selectedCategory = nil
                            vm.selectedCountry = nil
                            vm.selectedCity = nil
                            vm.selectedCollectionId = nil
                            showSidebar = false
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            sidebarSectionTitle("智慧分類")
                            Spacer()
                            Button {
                                newCategoryName = ""
                                showNewCategoryAlert = true
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.subheadline)
                            }
                        }
                        ForEach(vm.visibleCategories, id: \.self) { cat in
                            let count = vm.countForCategory(cat)
                            sidebarRow(
                                icon: nil,
                                emoji: AppConstants.categoryIcon(cat),
                                title: cat,
                                count: count,
                                active: vm.selectedCategory == cat && !vm.onlyNeedsSupplement
                            ) {
                                vm.onlyNeedsSupplement = false
                                vm.selectedCategory = (vm.selectedCategory == cat) ? nil : cat
                                showSidebar = false
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            sidebarSectionTitle("自訂行程")
                            Spacer()
                            Button {
                                newCollectionName = ""
                                showNewCollectionAlert = true
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.subheadline)
                            }
                        }
                        ForEach(vm.collections) { col in
                            let count = vm.items.filter { !$0.deleted && $0.collectionIds.contains(col.id) }.count
                            HStack(spacing: 4) {
                                sidebarRow(
                                    icon: nil,
                                    emoji: col.icon,
                                    title: col.name,
                                    count: count,
                                    active: vm.selectedCollectionId == col.id
                                ) {
                                    vm.selectedCollectionId = (vm.selectedCollectionId == col.id) ? nil : col.id
                                    showSidebar = false
                                }
                                Button {
                                    vm.deleteCollection(id: col.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red.opacity(0.8))
                                        .padding(6)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }

            Divider()
            HStack(spacing: 8) {
                if vm.settings.storageProvider == .local {
                    Image(systemName: "iphone")
                        .foregroundStyle(.secondary)
                    Text("本機自動儲存中（可於設定啟用雲端同步）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "icloud")
                        .foregroundStyle(Color.accentColor)
                    Text(vm.settings.storageProvider.displayName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Button("同步") {
                        showSidebar = false
                        Task { await vm.syncWithCloud() }
                    }
                    .font(.caption.weight(.bold))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 280)
        .frame(maxHeight: .infinity)
        .background(.regularMaterial)
        .shadow(color: .black.opacity(0.2), radius: 12, x: 4, y: 0)
    }

    private func sidebarSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
    }

    private func sidebarRow(
        icon: String?,
        emoji: String? = nil,
        title: String,
        count: Int,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let emoji {
                    Text(emoji).font(.subheadline)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.subheadline)
                        .frame(width: 18)
                }
                Text(title)
                    .font(.subheadline.weight(active ? .bold : .regular))
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(active ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(active ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(active ? Color.accentColor : .primary)
        }
    }

    private var activeFilterSummary: String {
        var parts: [String] = []
        if vm.onlyNeedsSupplement { parts.append("待補充") }
        if let country = vm.selectedCountry { parts.append("\(countryFlag(country)) \(country)") }
        if let city = vm.selectedCity { parts.append(city) }
        if let cat = vm.selectedCategory { parts.append(cat) }
        if let colId = vm.selectedCollectionId, let col = vm.collections.first(where: { $0.id == colId }) {
            parts.append("\(col.icon) \(col.name)")
        }
        if vm.sortByDistance { parts.append("離我最近排序") }
        return parts.joined(separator: " · ")
    }

    private func countryFlag(_ country: String) -> String {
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

    private func filterChip(title: String, active: Bool, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 5 : 7)
                .background(active ? Color.accentColor : Color(.secondarySystemBackground))
                .foregroundStyle(active ? .white : .primary)
                .clipShape(Capsule())
        }
    }
}

struct ItemCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    let item: SavedItem
    let listMode: Bool
    var distanceText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                if let uiImg = firstUIImage(item) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: listMode ? 150 : 130)
                        .clipped()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.22), Color.indigo.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(AppConstants.categoryIcon(item.category))
                            .font(.system(size: 36))
                    }
                    .frame(height: listMode ? 92 : 96)
                }

                if let distanceText {
                    Text("📍 \(distanceText)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text("\(AppConstants.categoryIcon(item.category)) \(item.category)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(Capsule())
                    if item.completeness == "needs_supplement" {
                        Text("待補充")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.orange)
                            .clipShape(Capsule())
                    }
                    if !item.subItems.isEmpty {
                        Text("合輯 \(item.subItems.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.indigo)
                            .clipShape(Capsule())
                    }
                }

                Text(item.title)
                    .font(listMode ? .headline : .subheadline.weight(.bold))
                    .lineLimit(2)

                if let orig = item.originalName, !orig.isEmpty {
                    Text(orig)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }

                if let addr = item.placeInfo?.address ?? item.souvenirInfo?.whereToBuy, !addr.isEmpty {
                    Text("📍 \(addr)")
                        .font(.caption)
                        .foregroundStyle(.indigo)
                        .lineLimit(1)
                }

                if listMode {
                    if let contact = item.placeInfo?.contactInfo, !contact.isEmpty {
                        Text("📞 \(contact)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let hours = item.placeInfo?.openingHours, !hours.isEmpty {
                        Text("⏰ \(hours)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Text(plainPreview(item.detailedGuide))
                    .font(listMode ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(listMode ? 2 : 2)

                HStack(spacing: 6) {
                    if let city = item.city {
                        Text("🏙️ \(city)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.indigo)
                    }
                    if let pay = item.placeInfo?.paymentMethods ?? item.souvenirInfo?.paymentMethods {
                        Text("💳 \(pay)")
                            .font(.caption2)
                            .foregroundStyle(.green)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .background(colorScheme == .light ? Color.white : Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator).opacity(colorScheme == .light ? 0.25 : 0.4), lineWidth: 0.6)
        )
        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.04 : 0), radius: 8, x: 0, y: 2)
    }

    private func plainPreview(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"#{1,4}\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^[-•・]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n- ", with: " · ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func firstUIImage(_ item: SavedItem) -> UIImage? {
        guard let du = item.archivedImages.first?.dataUrl,
              let comma = du.firstIndex(of: ","),
              let data = Data(base64Encoded: String(du[du.index(after: comma)...])) else {
            return nil
        }
        return UIImage(data: data)
    }
}
