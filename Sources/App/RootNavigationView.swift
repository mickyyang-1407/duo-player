import SwiftUI

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case home
    case library
    case network
    case playlists
    case settings

    public var id: String { rawValue }

    public var titleKey: String {
        switch self {
        case .home: return "tab.home"
        case .library: return "tab.library"
        case .network: return "tab.network"
        case .playlists: return "tab.playlists"
        case .settings: return "tab.settings"
        }
    }

    public var iconName: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "film.stack"
        case .network: return "globe"
        case .playlists: return "star.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

public struct RootNavigationView: View {
    @State private var selectedTab: AppTab = .home
    @State private var previewOverride: DuoPreviewOverride = .automatic

    let player = PlayerEngineController.shared
    @Bindable var networkModals = NetworkModalCoordinator.shared

    public init() {}

    public var body: some View {
        DuoPostureReader(previewOverride: previewOverride) { mode, size in
            ZStack(alignment: .bottom) {
                Group {
                    if case .book(let hingeRect) = mode {
                        bookSplitShell(totalSize: size, hingeRect: hingeRect)
                    } else if mode.isWide {
                        expandedSplitShell
                    } else {
                        compactTabShell
                    }
                }

                if player.currentItem != nil && !player.isPresentingPlayer {
                    MiniPlayerBar()
                        .padding(.horizontal, 12)
                        .padding(.bottom, mode.isWide ? 16 : 60)
                        .besideHinge()
                }
            }
            .preferredColorScheme(.dark)
            .tint(CinemaTheme.accent)
        }
        // Network sheets live ABOVE DuoPostureReader so keyboard pop-ups or physical folding never dismiss them.
        .sheet(item: $networkModals.serverEditorDraft) { draft in
            ServerEditorSheet(existing: draft.existing) { profile, password in
                AppDataStore.shared.addOrUpdateServer(profile, password: password)
            }
            .sheetBesideHinge(paper: CinemaTheme.stageBlack)
        }
        .sheet(item: $networkModals.browsingServer) { server in
            NavigationStack {
                RemoteDirectoryBrowserView(server: server)
            }
            .sheetBesideHinge(paper: CinemaTheme.stageBlack)
        }
        .sheet(isPresented: $networkModals.showAddIPTV) {
            AddIPTVSheet(name: $networkModals.iptvName, urlString: $networkModals.iptvURL) {
                let n = networkModals.iptvName
                let u = networkModals.iptvURL
                Task { await networkModals.loadIPTV(name: n, urlString: u) }
            }
            .sheetBesideHinge(paper: CinemaTheme.stageBlack)
        }
        .sheet(item: $networkModals.iptvChannelSheet) { payload in
            NavigationStack {
                IPTVChannelsView(title: payload.title, channels: payload.channels)
            }
            .sheetBesideHinge(paper: CinemaTheme.stageBlack)
        }
        .fullScreenCover(isPresented: Binding(
            get: { player.isPresentingPlayer },
            set: { if !$0 { player.minimizeToMiniPlayer() } }
        )) {
            PlayerScreenView(previewOverride: $previewOverride)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .duoPlayerDebugSelectTab)) { note in
            if let tab = note.object as? AppTab { selectedTab = tab }
        }
        .onReceive(NotificationCenter.default.publisher(for: .duoPlayerDebugPreviewMode)) { note in
            if let mode = note.object as? DuoPreviewOverride { previewOverride = mode }
        }
        #endif
    }

    private var compactTabShell: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppTab.allCases) { tab in
                NavigationStack {
                    destinationView(for: tab)
                }
                .tabItem {
                    Label(LocalizedStringKey(tab.titleKey), systemImage: tab.iconName)
                }
                .tag(tab)
            }
        }
    }

    private var expandedSplitShell: some View {
        NavigationSplitView {
            List(AppTab.allCases, selection: Binding(
                get: { Optional(selectedTab) },
                set: { if let v = $0 { selectedTab = v } }
            )) { tab in
                Label(LocalizedStringKey(tab.titleKey), systemImage: tab.iconName)
                    .tag(tab)
            }
            .navigationTitle("DuoPlayer")
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.surfaceBase)
        } detail: {
            NavigationStack {
                destinationView(for: selectedTab)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    /// Book half-fold shell: strictly honors DuoGeometry.bookSplits so neither pane ever crosses the physical hinge.
    private func bookSplitShell(totalSize: CGSize, hingeRect: CGRect) -> some View {
        let splits = DuoGeometry.bookSplits(totalWidth: totalSize.width, hingeRect: hingeRect)
        return HStack(spacing: 0) {
            List(AppTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    HStack {
                        Label(LocalizedStringKey(tab.titleKey), systemImage: tab.iconName)
                            .foregroundStyle(selectedTab == tab ? CinemaTheme.accent : CinemaTheme.textPrimary)
                        Spacer()
                        if selectedTab == tab {
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(CinemaTheme.accent)
                        }
                    }
                }
                .listRowBackground(selectedTab == tab ? CinemaTheme.accent.opacity(0.14) : CinemaTheme.surfaceBase)
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.stageBlack)
            .frame(width: splits.leading)

            // Reserved Hinge Safe Zone
            Color.black
                .frame(width: splits.gap)
                .overlay(
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 3, height: 48)
                )

            NavigationStack {
                destinationView(for: selectedTab)
            }
            .frame(width: splits.trailing)
        }
        .background(CinemaTheme.stageBlack)
    }

    @ViewBuilder
    private func destinationView(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            HomeView()
        case .library:
            LocalLibraryView()
        case .network:
            NetworkHubView()
        case .playlists:
            PlaylistsView()
        case .settings:
            SettingsView(previewOverride: $previewOverride)
        }
    }
}

struct MiniPlayerBar: View {
    let player = PlayerEngineController.shared

    var body: some View {
        if let item = player.currentItem {
            HStack(spacing: 12) {
                Image(systemName: item.sourceKind.iconName)
                    .font(.body)
                    .foregroundStyle(CinemaTheme.accent)
                    .frame(width: 36, height: 36)
                    .background(CinemaTheme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .lineLimit(1)
                    Text(TimeFormatter.string(from: player.currentTimeSeconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(CinemaTheme.textSecondary)
                }
                Spacer()
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.bold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "player.pause" : "player.play")
                Button { player.stopCompletely() } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CinemaTheme.textSecondary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("common.close")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(CinemaTheme.surfaceElevated.opacity(0.95), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture {
                player.isPresentingPlayer = true
            }
        }
    }
}
