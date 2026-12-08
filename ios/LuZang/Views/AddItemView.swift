import PhotosUI
import SwiftUI

/// 卡片式三合一收藏畫面：貼上網址（含剪貼簿一鍵貼上）、貼上文字、多選照片與截圖
struct AddItemView: View {
    @EnvironmentObject var vm: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var urlText: String = ""
    @State private var noteText: String = ""
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var loadedImagesData: [Data] = []
    @State private var selectedCollectionId: String = ""
    @State private var splitImagesSeparately: Bool = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("https://www.instagram.com/reel/...", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("貼上") {
                            if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                if clip.hasPrefix("http") {
                                    urlText = clip
                                } else {
                                    noteText = noteText.isEmpty ? clip : "\(noteText)\n\(clip)"
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("來源網址（IG / Threads / TikTok / YouTube / 網頁）")
                } footer: {
                    Text("提示：也可直接在各 App 點「分享 → 收到旅藏」一鍵收錄。")
                }

                Section("貼文內文、攻略重點或手動筆記") {
                    TextEditor(text: $noteText)
                        .frame(minHeight: 110)
                }

                Section {
                    PhotosPicker(
                        selection: $selectedPhotoItems,
                        maxSelectionCount: 6,
                        matching: .images
                    ) {
                        Label("從相簿挑選照片／手機截圖（最多 6 張）", systemImage: "photo.on.rectangle.angled")
                    }
                    .onChange(of: selectedPhotoItems) { _, newItems in
                        Task {
                            var loaded: [Data] = []
                            for pItem in newItems {
                                if let data = try? await pItem.loadTransferable(type: Data.self) {
                                    loaded.append(data)
                                }
                            }
                            loadedImagesData = loaded
                        }
                    }

                    if !loadedImagesData.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(loadedImagesData.enumerated()), id: \.offset) { _, data in
                                    if let img = UIImage(data: data) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 76, height: 76)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if loadedImagesData.count >= 2 {
                        Toggle("每張照片各自獨立整理成不同店家", isOn: $splitImagesSeparately)
                            .font(.subheadline)
                    }
                } header: {
                    Text("封存照片與截圖")
                } footer: {
                    Text(loadedImagesData.count >= 2
                         ? "開啟時，每張截圖會各自辨識並建立獨立店家卡片；若為同一家店的多張照片請關閉此開關。"
                         : "商品與店家照片將 100% 保留原圖與原字不強制改圖翻譯，本機 Vision OCR 會自動讀取文字協助分類。")
                }

                if !vm.collections.isEmpty {
                    Section("加入行程資料夾（可選）") {
                        Picker("行程資料夾", selection: $selectedCollectionId) {
                            Text("不指定").tag("")
                            ForEach(vm.collections) { col in
                                Text("\(col.icon) \(col.name)").tag(col.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("新增防失效收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("分類封存") {
                        let cleanURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cols = selectedCollectionId.isEmpty ? [] : [selectedCollectionId]
                        dismiss()
                        Task {
                            if loadedImagesData.count >= 2 && splitImagesSeparately {
                                await vm.addMultipleImageItems(
                                    imagesData: loadedImagesData,
                                    sharedUrl: cleanURL.isEmpty ? nil : cleanURL,
                                    sharedNote: cleanNote.isEmpty ? nil : cleanNote,
                                    collectionIds: cols
                                )
                            } else {
                                await vm.addNewItem(
                                    url: cleanURL.isEmpty ? nil : cleanURL,
                                    text: cleanNote.isEmpty ? nil : cleanNote,
                                    imagesData: loadedImagesData,
                                    collectionIds: cols
                                )
                            }
                        }
                    }
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty && noteText.trimmingCharacters(in: .whitespaces).isEmpty && loadedImagesData.isEmpty)
                }
            }
        }
    }
}
