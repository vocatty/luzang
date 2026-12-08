import SwiftUI

struct ContentView: View {
    @EnvironmentObject var vm: LibraryViewModel
    @State private var showAddSheet = false
    @State private var selectedItem: SavedItem? = nil

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        TabView {
            libraryTab
                .tabItem {
                    Label("收藏庫", systemImage: "square.grid.2x2.fill")
                }

            MapExplorerView(onSelectItem: { selectedItem = $0 })
                .tabItem {
                    Label("地圖導航", systemImage: "map.fill")
                }

            collectionsTab
                .tabItem {
                    Label("行程資料夾", systemImage: "folder.fill")
                }

            SettingsView()
                .tabItem {
                    Label("設定", systemImage: "gearshape.fill")
                }
        }
        .tint(Color(red: 0.85, green: 0.42, blue: 0.26))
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
    }

    private var libraryTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 智慧中文主分類橫向選單
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "✨ 全部 (\(vm.items.count))", active: vm.selectedCategory == nil) {
                                vm.selectedCategory = nil
                            }
                            ForEach(vm.categories, id: \.self) { cat in
                                filterChip(
                                    title: "\(AppConstants.categoryIcon(cat)) \(cat)",
                                    active: vm.selectedCategory == cat
                                ) {
                                    vm.selectedCategory = (vm.selectedCategory == cat) ? nil : cat
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    // 城市快捷篩選
                    if !vm.availableCities.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                filterChip(title: "全部城市", active: vm.selectedCity == nil, compact: true) {
                                    vm.selectedCity = nil
                                }
                                ForEach(vm.availableCities, id: \.self) { city in
                                    filterChip(title: "📍 \(city)", active: vm.selectedCity == city, compact: true) {
                                        vm.selectedCity = (vm.selectedCity == city) ? nil : city
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    if vm.isProcessing {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在整理收藏、封存原圖並檢查重複項目...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)
                    }

                    if vm.filteredItems.isEmpty {
                        ContentUnavailableView(
                            "尚無收藏卡片",
                            systemImage: "sparkles.rectangle.stack",
                            description: Text("點右上角「＋」貼上網址或挑選截圖，或在 IG／YouTube／相簿點「分享 → 收到旅藏」。")
                        )
                        .padding(.top, 40)
                    } else if vm.viewAsList {
                        LazyVStack(spacing: 10) {
                            ForEach(vm.filteredItems) { item in
                                ItemCardView(item: item, listMode: true)
                                    .onTapGesture { selectedItem = item }
                            }
                        }
                        .padding(.horizontal)
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(vm.filteredItems) { item in
                                ItemCardView(item: item, listMode: false)
                                    .onTapGesture { selectedItem = item }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 10)
            }
            .navigationTitle("旅藏")
            .searchable(text: $vm.searchQuery, prompt: "搜尋店名（含原文）、伴手禮、城市、付款方式...")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        vm.viewAsList.toggle()
                    } label: {
                        Image(systemName: vm.viewAsList ? "square.grid.2x2" : "list.bullet")
                    }
                    Button {
                        vm.deduplicateNow()
                    } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .accessibilityLabel("掃描並自動去重")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.syncWithCloud() }
                    } label: {
                        Image(systemName: "icloud.and.arrow.up")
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

    private var collectionsTab: some View {
        NavigationStack {
            List {
                ForEach(vm.collections) { col in
                    let count = vm.items.filter { $0.collectionIds.contains(col.id) }.count
                    NavigationLink {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(vm.items.filter { $0.collectionIds.contains(col.id) }) { item in
                                    ItemCardView(item: item, listMode: true)
                                        .onTapGesture { selectedItem = item }
                                }
                            }
                            .padding()
                        }
                        .navigationTitle("\(col.icon) \(col.name)")
                    } label: {
                        HStack {
                            Text("\(col.icon) \(col.name)")
                                .font(.headline)
                            Spacer()
                            Text("\(count) 筆")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("自訂行程資料夾")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("＋ 新增行程") {
                        let newCol = TripCollection(name: "新行程 \(vm.collections.count + 1)", icon: "🧳")
                        vm.collections.append(newCol)
                        vm.saveToDisk()
                    }
                }
            }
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
    let item: SavedItem
    let listMode: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let uiImg = firstUIImage(item) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: listMode ? 140 : 130)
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
                .frame(height: listMode ? 88 : 96)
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
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)

                if let orig = item.originalName, !orig.isEmpty {
                    Text(orig)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }

                Text(item.detailedGuide)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(listMode ? 3 : 2)

                HStack(spacing: 6) {
                    if let city = item.city {
                        Text("📍 \(city)")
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
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator).opacity(0.4), lineWidth: 0.6)
        )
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
