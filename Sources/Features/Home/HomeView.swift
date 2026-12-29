import SwiftUI
import UIKit

public struct HomeView: View {
    @Environment(\.duoLayoutMode) private var layoutMode
    @State private var urlInput = ""
    @State private var uaInput = ""
    @State private var refererInput = ""
    @State private var showHeaders = false
    @State private var inputError: String?

    let store = AppDataStore.shared
    let library = LocalLibraryService.shared
    let player = PlayerEngineController.shared

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroCard
                quickURLCard

                if !store.continueWatching.isEmpty {
                    continueWatchingSection
                }

                sampleStreamsSection
                localMediaSection
            }
            .padding(.horizontal, layoutMode.isWide ? 24 : 16)
            .padding(.vertical, 16)
            .padding(.bottom, player.currentItem != nil ? 96 : 24)
            .frame(maxWidth: layoutMode.isWide ? 1160 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .keepsPlace()
        .background(CinemaTheme.stageBlack)
        .navigationTitle("DuoPlayer")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ModeBadgePill(mode: layoutMode)
            }
        }
    }

    private var heroCard: some View {
        ZStack(alignment: .bottomLeading) {
            CinemaTheme.heroGradient
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1)
                )

            // Subtle dual-screen geometric accent
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 56, height: 84)
                RoundedRectangle(cornerRadius: 2)
                    .fill(CinemaTheme.accent.opacity(0.65))
                    .frame(width: 3, height: 84)
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 56, height: 84)
            }
            .rotationEffect(.degrees(-8))
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .opacity(layoutMode.isWide ? 0.95 : 0.45)

            VStack(alignment: .leading, spacing: 10) {
                Text("home.hero.title")
                    .font(layoutMode.isWide ? .title.bold() : .title2.bold())
                    .foregroundStyle(CinemaTheme.textPrimary)
                Text("home.hero.subtitle")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.82))
                    .lineLimit(2)

                HStack(spacing: 12) {
                    if let demo = library.localItems.first ?? library.bundledDemoItem {
                        Button {
                            player.play(item: demo, queue: library.localItems.isEmpty ? [demo] : library.localItems)
                        } label: {
                            Label("home.play_demo", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CinemaTheme.stageBlack)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .background(CinemaTheme.textPrimary, in: Capsule())
                        }
                        .accessibilityShowsLargeContentViewer()
                    }
                    if let firstStream = library.sampleNetworkStreams.first {
                        Button {
                            player.play(item: firstStream, queue: library.sampleNetworkStreams)
                        } label: {
                            Label("HLS", systemImage: "globe")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CinemaTheme.textPrimary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(Color.white.opacity(0.16), in: Capsule())
                        }
                        .accessibilityShowsLargeContentViewer()
                    }
                }
                .padding(.top, 4)
            }
            .padding(22)
        }
        .frame(minHeight: layoutMode.isWide ? 190 : 178)
    }

    private var quickURLCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("home.quick_url.title", systemImage: "link.badge.plus")
                    .font(.headline)
                    .foregroundStyle(CinemaTheme.textPrimary)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showHeaders.toggle() }
                } label: {
                    Text("home.quick_url.headers")
                        .font(.caption)
                        .foregroundStyle(CinemaTheme.accent)
                }
            }

            HStack(spacing: 10) {
                TextField("home.quick_url.placeholder", text: $urlInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .foregroundStyle(CinemaTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                    .submitLabel(.go)
                    .onSubmit { playTypedURL() }

                Button {
                    if let clip = UIPasteboard.general.string {
                        urlInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        inputError = nil
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel("home.quick_url.paste")

                Button {
                    playTypedURL()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.body.weight(.bold))
                        .foregroundStyle(CinemaTheme.stageBlack)
                        .frame(width: 48, height: 44)
                        .background(CinemaTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel("home.quick_url.play")
            }

            if showHeaders {
                VStack(spacing: 8) {
                    TextField("network.url.ua", text: $uaInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    TextField("network.url.referer", text: $refererInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            if let inputError {
                Text(inputError)
                    .font(.caption)
                    .foregroundStyle(CinemaTheme.danger)
            }
        }
        .padding(16)
        .background(CinemaTheme.surfaceBase, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1)
        )
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "home.continue", icon: "clock.arrow.circlepath")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(store.continueWatching.prefix(12), id: \.mediaID) { entry in
                        Button {
                            player.play(item: entry.toMediaItem(), startAt: entry.positionSeconds)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(CinemaTheme.surfaceElevated)
                                        .frame(width: 210, height: 118)
                                        .overlay(
                                            Image(systemName: entry.sourceKind.iconName)
                                                .font(.title)
                                                .foregroundStyle(CinemaTheme.accent.opacity(0.8))
                                        )
                                    GeometryReader { g in
                                        Rectangle()
                                            .fill(CinemaTheme.accent)
                                            .frame(width: max(6, g.size.width * entry.fraction), height: 4)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                    }
                                    .frame(width: 210, height: 118)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                                Text(entry.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                    .lineLimit(1)
                                Text(String(format: String(localized: "home.remaining_fmt"), TimeFormatter.string(from: entry.remainingSeconds)))
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                            .frame(width: 210, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private var sampleStreamsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "home.samples", icon: "dot.radiowaves.left.and.right")
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(library.sampleNetworkStreams) { stream in
                    MediaPosterCard(item: stream) {
                        player.play(item: stream, queue: library.sampleNetworkStreams)
                    }
                }
            }
        }
    }

    private var localMediaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "home.recent_local", icon: "film.stack")
            let items = library.localItems.isEmpty ? (library.bundledDemoItem.map { [$0] } ?? []) : Array(library.localItems.prefix(6))
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(items) { item in
                    MediaPosterCard(item: item) {
                        player.play(item: item, queue: items)
                    }
                }
            }
        }
    }

    private var gridColumns: [GridItem] {
        let count = layoutMode.isWide ? 3 : (layoutMode == .expandedPortrait ? 2 : 1)
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private func playTypedURL() {
        let trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            inputError = String(localized: "network.error.invalid_url")
            return
        }
        inputError = nil
        let title = url.lastPathComponent.removingPercentEncoding?.isEmpty == false
            ? (url.lastPathComponent.removingPercentEncoding ?? url.host ?? trimmed)
            : (url.host ?? trimmed)
        let item = MediaItem(
            id: "url:\(trimmed)",
            title: title,
            urlString: trimmed,
            sourceKind: scheme.lowercased() == "smb" ? .smb : .networkURL,
            customUserAgent: uaInput.isEmpty ? nil : uaInput,
            customReferer: refererInput.isEmpty ? nil : refererInput,
            isLiveStream: trimmed.lowercased().contains(".m3u8")
        )
        player.play(item: item)
    }
}

public struct ModeBadgePill: View {
    public let mode: DuoLayoutMode

    public init(mode: DuoLayoutMode) {
        self.mode = mode
    }

    public var body: some View {
        HStack(spacing: 5) {
            Image(systemName: mode.isTabletop ? "laptopcomputer" : (mode.isBook ? "book.open" : (mode.isWide ? "rectangle.split.2x1" : "iphone")))
                .font(.caption2.weight(.semibold))
            Text(LocalizedStringKey(mode.displayBadgeKey))
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(CinemaTheme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(CinemaTheme.accent.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(CinemaTheme.accent.opacity(0.32), lineWidth: 1))
    }
}

public struct SectionHeader: View {
    public let titleKey: String
    public let icon: String

    public init(titleKey: String, icon: String) {
        self.titleKey = titleKey
        self.icon = icon
    }

    public var body: some View {
        Label(LocalizedStringKey(titleKey), systemImage: icon)
            .font(.headline)
            .foregroundStyle(CinemaTheme.textPrimary)
    }
}

public struct MediaPosterCard: View {
    public let item: MediaItem
    public var onTap: () -> Void

    @State private var thumbnail: UIImage?

    public init(item: MediaItem, onTap: @escaping () -> Void) {
        self.item = item
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(
                            colors: [CinemaTheme.surfaceElevated, CinemaTheme.accentDeep.opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: item.sourceKind.iconName)
                            .font(.title3)
                            .foregroundStyle(CinemaTheme.accent)
                    }
                }
                .frame(width: 96, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text(item.fileExtensionBadge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(CinemaTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CinemaTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))

                        if let size = item.fileSizeBytes {
                            Text(TimeFormatter.byteCount(size))
                                .font(.caption2)
                                .foregroundStyle(CinemaTheme.textSecondary)
                        } else if let group = item.groupTitle {
                            Text(group)
                                .font(.caption2)
                                .foregroundStyle(CinemaTheme.textSecondary)
                        }
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(CinemaTheme.accent.opacity(0.9))
            }
            .padding(12)
            .background(CinemaTheme.surfaceBase, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .task(id: item.id) {
            if item.sourceKind == .localFile || item.sourceKind == .bundledDemo {
                thumbnail = await LocalLibraryService.shared.generateThumbnailIfNeeded(for: item)
            }
        }
    }
}
