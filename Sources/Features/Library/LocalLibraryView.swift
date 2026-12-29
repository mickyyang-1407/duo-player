import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

public struct LocalLibraryView: View {
    enum SortMode: String, CaseIterable, Identifiable {
        case date, name, size
        var id: String { rawValue }
        var key: String {
            switch self {
            case .date: return "library.sort.date"
            case .name: return "library.sort.name"
            case .size: return "library.sort.size"
            }
        }
    }

    @Environment(\.duoLayoutMode) private var layoutMode
    @State private var searchText = ""
    @State private var sortMode: SortMode = .date
    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var renameTarget: MediaItem?
    @State private var renameText = ""

    let library = LocalLibraryService.shared
    let store = AppDataStore.shared
    let player = PlayerEngineController.shared

    public init() {}

    private var filteredItems: [MediaItem] {
        var list = library.localItems
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
        }
        switch sortMode {
        case .date:
            list.sort { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
        case .name:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .size:
            list.sort { ($0.fileSizeBytes ?? 0) > ($1.fileSizeBytes ?? 0) }
        }
        return list
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("library.import_files", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CinemaTheme.stageBlack)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(CinemaTheme.accent, in: Capsule())
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                        Label("library.import_photos", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CinemaTheme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(CinemaTheme.surfaceElevated, in: Capsule())
                    }

                    Spacer()

                    Menu {
                        ForEach(SortMode.allCases) { m in
                            Button {
                                sortMode = m
                            } label: {
                                if sortMode == m {
                                    Label(LocalizedStringKey(m.key), systemImage: "checkmark")
                                } else {
                                    Text(LocalizedStringKey(m.key))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .foregroundStyle(CinemaTheme.accent)
                            .frame(width: 40, height: 40)
                            .background(CinemaTheme.surfaceElevated, in: Circle())
                    }
                }

                if filteredItems.isEmpty {
                    emptyState
                } else {
                    let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: layoutMode.isWide ? 2 : 1)
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(filteredItems) { item in
                            MediaPosterCard(item: item) {
                                player.play(item: item, queue: filteredItems)
                            }
                            .contextMenu {
                                Button {
                                    player.appendToQueue(item)
                                } label: {
                                    Label("library.action.add_queue", systemImage: "text.line.last.and.arrowtriangle.forward")
                                }
                                Button {
                                    store.toggleFavorite(item)
                                } label: {
                                    Label(
                                        store.isFavorite(item) ? "library.action.remove_favorite" : "library.action.add_favorite",
                                        systemImage: store.isFavorite(item) ? "star.slash" : "star"
                                    )
                                }
                                if item.sourceKind == .localFile {
                                    Button {
                                        renameTarget = item
                                        renameText = item.title
                                    } label: {
                                        Label("library.action.rename", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        library.deleteItem(item)
                                    } label: {
                                        Label("library.action.delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, layoutMode.isWide ? 24 : 16)
            .padding(.vertical, 16)
            .padding(.bottom, player.currentItem != nil ? 96 : 24)
        }
        .keepsPlace()
        .background(CinemaTheme.stageBlack)
        .navigationTitle("library.title")
        .searchable(text: $searchText, prompt: Text("library.search"))
        .refreshable {
            library.refresh()
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie, .audio, .data],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                for url in urls {
                    library.importFile(from: url)
                }
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let movie = try? await newItem.loadTransferable(type: ImportedVideoFile.self) {
                    library.importFile(from: movie.url)
                }
                selectedPhotoItem = nil
            }
        }
        .alert("library.action.rename", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("library.action.rename", text: $renameText)
            Button("common.cancel", role: .cancel) { renameTarget = nil }
            Button("common.done") {
                if let target = renameTarget {
                    library.renameItem(target, to: renameText)
                }
                renameTarget = nil
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(CinemaTheme.accent.opacity(0.65))
            Text("library.empty.title")
                .font(.headline)
                .foregroundStyle(CinemaTheme.textPrimary)
            Text("library.empty.subtitle")
                .font(.subheadline)
                .foregroundStyle(CinemaTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }
}

struct ImportedVideoFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent(received.file.lastPathComponent)
            try? FileManager.default.removeItem(at: temp)
            try FileManager.default.copyItem(at: received.file, to: temp)
            return Self(url: temp)
        }
    }
}
