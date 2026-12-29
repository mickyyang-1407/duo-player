import SwiftUI

public struct PlaylistsView: View {
    @Environment(\.duoLayoutMode) private var layoutMode
    @State private var showCreateAlert = false
    @State private var newPlaylistName = ""

    let store = AppDataStore.shared
    let player = PlayerEngineController.shared

    public init() {}

    public var body: some View {
        List {
            Section {
                if store.favorites.isEmpty {
                    Text("playlists.empty")
                        .font(.subheadline)
                        .foregroundStyle(CinemaTheme.textSecondary)
                        .listRowBackground(CinemaTheme.surfaceBase)
                } else {
                    ForEach(store.favorites) { item in
                        Button {
                            player.play(item: item, queue: store.favorites)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(CinemaTheme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CinemaTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(item.fileExtensionBadge)
                                        .font(.caption2)
                                        .foregroundStyle(CinemaTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "play.fill")
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                        }
                        .listRowBackground(CinemaTheme.surfaceBase)
                    }
                    .onDelete { idx in
                        for i in idx {
                            let item = store.favorites[i]
                            store.toggleFavorite(item)
                        }
                    }
                }
            } header: {
                Text("playlists.favorites")
            }

            Section {
                Button {
                    newPlaylistName = ""
                    showCreateAlert = true
                } label: {
                    Label("playlists.create", systemImage: "plus.circle.fill")
                        .foregroundStyle(CinemaTheme.accent)
                }
                .listRowBackground(CinemaTheme.surfaceBase)

                ForEach(store.playlists) { playlist in
                    NavigationLink {
                        PlaylistDetailView(playlist: playlist)
                    } label: {
                        HStack {
                            Image(systemName: "list.bullet.rectangle")
                                .foregroundStyle(CinemaTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                Text(String(format: String(localized: "playlists.count_fmt"), playlist.items.count))
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                        }
                    }
                    .listRowBackground(CinemaTheme.surfaceBase)
                }
                .onDelete { offsets in
                    for idx in offsets {
                        store.removePlaylist(store.playlists[idx])
                    }
                }
            } header: {
                Text("playlists.custom")
            }
        }
        .scrollContentBackground(.hidden)
        .background(CinemaTheme.stageBlack)
        .navigationTitle("playlists.title")
        .alert("playlists.create", isPresented: $showCreateAlert) {
            TextField("playlists.name_placeholder", text: $newPlaylistName)
            Button("common.cancel", role: .cancel) {}
            Button("common.done") {
                store.createPlaylist(name: newPlaylistName)
            }
        }
    }
}

struct PlaylistDetailView: View {
    let playlist: UserPlaylist
    let player = PlayerEngineController.shared

    var body: some View {
        List {
            ForEach(playlist.items) { item in
                Button {
                    player.play(item: item, queue: playlist.items)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.sourceKind.iconName)
                            .foregroundStyle(CinemaTheme.accent)
                        Text(item.title)
                            .foregroundStyle(CinemaTheme.textPrimary)
                        Spacer()
                        Image(systemName: "play.fill")
                            .foregroundStyle(CinemaTheme.textSecondary)
                    }
                }
                .listRowBackground(CinemaTheme.surfaceBase)
            }
        }
        .scrollContentBackground(.hidden)
        .background(CinemaTheme.stageBlack)
        .navigationTitle(playlist.name)
    }
}
