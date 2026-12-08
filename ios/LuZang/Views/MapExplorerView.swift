import MapKit
import SwiftUI

struct MapExplorerView: View {
    @EnvironmentObject var vm: LibraryViewModel
    let onSelectItem: (SavedItem) -> Void

    @State private var position: MapCameraPosition = .automatic
    @State private var focusedItem: SavedItem? = nil

    private var mappableItems: [SavedItem] {
        vm.filteredItems.filter { $0.placeInfo?.latitude != nil && $0.placeInfo?.longitude != nil }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Map(position: $position) {
                    ForEach(mappableItems) { item in
                        if let lat = item.placeInfo?.latitude, let lon = item.placeInfo?.longitude {
                            Annotation(item.title, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                                Button {
                                    focusedItem = item
                                } label: {
                                    Text(AppConstants.categoryIcon(item.category))
                                        .font(.title3)
                                        .padding(7)
                                        .background(pinColor(item.category), in: Circle())
                                        .overlay(Circle().stroke(.white, lineWidth: 2))
                                        .shadow(radius: 4)
                                }
                            }
                        }
                    }
                }
                .mapStyle(.standard)

                if let item = focusedItem {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(AppConstants.categoryIcon(item.category)) \(item.category)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("✕") { focusedItem = nil }
                                .font(.caption)
                        }
                        Text(item.title).font(.headline)
                        if let orig = item.originalName {
                            Text(orig).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                        }
                        if let addr = item.placeInfo?.address {
                            Text("📍 \(addr)").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Button("查看完整攻略") {
                                onSelectItem(item)
                            }
                            .buttonStyle(.borderedProminent)
                            if let lat = item.placeInfo?.latitude, let lon = item.placeInfo?.longitude,
                               let gUrl = URL(string: "https://www.google.com/maps/search/?api=1&query=\(lat),\(lon)") {
                                Link("Google 導航", destination: gUrl)
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding()
                }
            }
            .navigationTitle("互動地圖導航（\(mappableItems.count)）")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func pinColor(_ cat: String) -> Color {
        switch cat {
        case "美食餐廳": return Color(red: 0.85, green: 0.42, blue: 0.26)
        case "旅遊景點": return Color(red: 0.18, green: 0.49, blue: 0.39)
        case "伴手禮購物": return Color(red: 0.27, green: 0.40, blue: 0.61)
        default: return .gray
        }
    }
}
