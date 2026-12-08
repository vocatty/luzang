import SwiftUI

struct TripPlannerView: View {
    @EnvironmentObject var vm: LibraryViewModel
    let onSelectItem: (SavedItem) -> Void

    @State private var selectedTripId: String?
    @State private var selectedDayIndex: Int = 0
    @State private var showPickerSheet = false
    @State private var showNewTripAlert = false
    @State private var newTripName = ""
    @State private var renamingTrip: TripCollection?
    @State private var renameTripName = ""

    private var activeTrip: TripCollection? {
        if let id = selectedTripId, let found = vm.collections.first(where: { $0.id == id }) {
            return found
        }
        return vm.collections.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let trip = activeTrip {
                    let safeDayIdx = min(selectedDayIndex, max(0, trip.days.count - 1))
                    let stopIds = trip.days.indices.contains(safeDayIdx) ? trip.days[safeDayIdx] : []
                    let stops: [SavedItem] = stopIds.compactMap { id in
                        vm.items.first(where: { $0.id == id && !$0.deleted })
                    }

                    VStack(spacing: 0) {
                        // 行程選擇與編輯列
                        HStack(spacing: 10) {
                            Menu {
                                ForEach(vm.collections) { col in
                                    Button {
                                        selectedTripId = col.id
                                        selectedDayIndex = 0
                                    } label: {
                                        Label("\(col.icon) \(col.name)（\(col.days.count) 天）", systemImage: col.id == trip.id ? "checkmark" : "folder")
                                    }
                                }
                                Divider()
                                Button {
                                    renamingTrip = trip
                                    renameTripName = trip.name
                                } label: {
                                    Label("重新命名此行程", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    vm.deleteCollection(id: trip.id)
                                    selectedTripId = vm.collections.first?.id
                                    selectedDayIndex = 0
                                } label: {
                                    Label("刪除此行程", systemImage: "trash")
                                }
                            } label: {
                                HStack {
                                    Text("\(trip.icon) \(trip.name)")
                                        .font(.subheadline.weight(.bold))
                                        .lineLimit(1)
                                    Text("（\(trip.days.count) 天）")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .foregroundStyle(.primary)
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)

                        // 天數切換（Day 1, Day 2, ＋ 加一天）
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(0..<trip.days.count, id: \.self) { idx in
                                    let active = idx == safeDayIdx
                                    Button {
                                        selectedDayIndex = idx
                                    } label: {
                                        Text("Day \(idx + 1)")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(active ? Color.accentColor : Color(.secondarySystemBackground))
                                            .foregroundStyle(active ? .white : .primary)
                                            .clipShape(Capsule())
                                    }
                                }
                                Button {
                                    vm.addDay(to: trip.id)
                                    selectedDayIndex = trip.days.count
                                } label: {
                                    Text("＋ 加一天")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Color.accentColor.opacity(0.14))
                                        .foregroundStyle(Color.accentColor)
                                        .clipShape(Capsule())
                                }
                                if trip.days.count > 1 {
                                    Button {
                                        vm.removeDay(from: trip.id, dayIndex: safeDayIdx)
                                        selectedDayIndex = max(0, safeDayIdx - 1)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.red.opacity(0.8))
                                            .padding(.horizontal, 4)
                                    }
                                    .accessibilityLabel("刪除當天")
                                }
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 10)
                        }

                        // 從收藏庫挑卡片加入當天按鈕
                        Button {
                            showPickerSheet = true
                        } label: {
                            Label("從收藏庫挑選卡片加入 Day \(safeDayIdx + 1)", systemImage: "plus.rectangle.on.folder")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor.opacity(0.16))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal)
                        .padding(.bottom, 8)

                        // 當天排程清單（可拖曳排序、左滑移除、一鍵導航）
                        if stops.isEmpty {
                            ContentUnavailableView(
                                "Day \(safeDayIdx + 1) 尚未安排行程",
                                systemImage: "calendar.badge.plus",
                                description: Text("點擊上方按鈕，從您的收藏庫挑選美食、景點或必買加入這一天。")
                            )
                        } else {
                            List {
                                ForEach(Array(stops.enumerated()), id: \.element.id) { idx, stop in
                                    HStack(alignment: .top, spacing: 12) {
                                        Text("\(idx + 1)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background(Color.accentColor, in: Circle())
                                            .padding(.top, 2)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(stop.title)
                                                .font(.subheadline.weight(.bold))
                                                .lineLimit(2)
                                            HStack(spacing: 6) {
                                                Text("\(AppConstants.categoryIcon(stop.category)) \(stop.category)")
                                                if let hrs = stop.placeInfo?.openingHours, !hrs.isEmpty {
                                                    Text("· \(hrs)")
                                                }
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)

                                            if let addr = stop.placeInfo?.address ?? stop.souvenirInfo?.whereToBuy, !addr.isEmpty {
                                                Text("📍 \(addr)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.indigo)
                                                    .lineLimit(1)
                                            }

                                            HStack(spacing: 8) {
                                                Button {
                                                    openAppleMaps(for: stop)
                                                } label: {
                                                    Label("導航", systemImage: "location.fill")
                                                        .font(.caption.weight(.bold))
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .controlSize(.mini)

                                                Button {
                                                    onSelectItem(stop)
                                                } label: {
                                                    Text("查看攻略")
                                                        .font(.caption.weight(.semibold))
                                                }
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                            }
                                            .padding(.top, 4)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .onDelete { offsets in
                                    vm.removeDayItems(at: offsets, from: trip.id, dayIndex: safeDayIdx)
                                }
                                .onMove { source, destination in
                                    vm.moveDayItems(from: source, to: destination, in: trip.id, dayIndex: safeDayIdx)
                                }
                            }
                            .listStyle(.plain)
                        }
                    }
                    .sheet(isPresented: $showPickerSheet) {
                        DayItemPickerSheet(
                            collectionId: trip.id,
                            dayIndex: safeDayIdx,
                            existingIds: Set(stopIds)
                        )
                        .environmentObject(vm)
                    }
                } else {
                    ContentUnavailableView(
                        "尚無自訂行程",
                        systemImage: "suitcase",
                        description: Text("點右上角「＋ 新行程」建立旅程，即可開始安排每日路線。")
                    )
                }
            }
            .navigationTitle("行程規劃")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if activeTrip != nil {
                        EditButton()
                    }
                    Button("＋ 新行程") {
                        newTripName = ""
                        showNewTripAlert = true
                    }
                }
            }
            .alert("新增行程", isPresented: $showNewTripAlert) {
                TextField("例如：2027 東京 5 日遊", text: $newTripName)
                Button("取消", role: .cancel) {}
                Button("建立") {
                    let name = newTripName.trimmingCharacters(in: .whitespacesAndNewlines)
                    vm.addCollection(name: name.isEmpty ? "新行程 \(vm.collections.count + 1)" : name)
                    selectedTripId = vm.collections.last?.id
                    selectedDayIndex = 0
                }
            }
            .alert("重新命名行程", isPresented: Binding(
                get: { renamingTrip != nil },
                set: { if !$0 { renamingTrip = nil } }
            )) {
                TextField("行程名稱", text: $renameTripName)
                Button("取消", role: .cancel) { renamingTrip = nil }
                Button("儲存") {
                    if let trip = renamingTrip {
                        vm.renameCollection(id: trip.id, name: renameTripName)
                    }
                    renamingTrip = nil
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
        if let url = URL(string: urlStr) {
            UIApplication.shared.open(url)
        }
    }
}

private struct DayItemPickerSheet: View {
    @EnvironmentObject var vm: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    let collectionId: String
    let dayIndex: Int
    let existingIds: Set<String>

    @State private var query = ""
    @State private var filterCountry: String? = nil

    private var candidates: [SavedItem] {
        vm.items.filter { item in
            if item.deleted { return false }
            if let c = filterCountry, item.country != c { return false }
            if !query.isEmpty {
                let hit = item.title.localizedCaseInsensitiveContains(query)
                    || (item.originalName?.localizedCaseInsensitiveContains(query) ?? false)
                    || (item.city?.localizedCaseInsensitiveContains(query) ?? false)
                if !hit { return false }
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !vm.availableCountries.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button("全部國家") { filterCountry = nil }
                                .buttonStyle(.bordered)
                                .tint(filterCountry == nil ? .accentColor : .secondary)
                            ForEach(vm.availableCountries, id: \.self) { country in
                                Button(country) { filterCountry = (filterCountry == country) ? nil : country }
                                    .buttonStyle(.bordered)
                                    .tint(filterCountry == country ? .accentColor : .secondary)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }

                ForEach(candidates) { item in
                    let alreadyAdded = existingIds.contains(item.id)
                    Button {
                        vm.assignItem(item.id, to: collectionId, dayIndex: dayIndex)
                        vm.showToast("已加入 Day \(dayIndex + 1)：\(item.title)")
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text([item.category, item.country, item.city].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if alreadyAdded {
                                Text("已加入")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            } else {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜尋收藏卡片...")
            .navigationTitle("加入 Day \(dayIndex + 1)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
