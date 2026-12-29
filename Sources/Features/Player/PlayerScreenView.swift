import SwiftUI
import UIKit

public struct PlayerScreenView: View {
    @Environment(\.duoTrailingOcclusion) private var trailingOcclusion
    @Binding var previewOverride: DuoPreviewOverride
    @State private var controlsVisible = true
    @State private var isLocked = false
    @State private var showSideDrawer = false
    @State private var showToolSheet = false
    @State private var toolTab: PlayerToolTab = .tracks
    @State private var hideTask: Task<Void, Never>?
    @State private var isScrubbing = false
    @State private var scrubSeconds: Double = 0
    @State private var gestureStartVolume: Float = 0.8
    @State private var gestureStartBrightness: CGFloat = 1.0
    @State private var gestureStartTime: Double = 0
    @State private var activeGestureLabel: String?
    @State private var gestureKind: DragKind = .none
    @State private var isSpeedBoostActive = false
    @State private var pinchStartScale: CGFloat = 1.0
    @State private var panStartOffset: CGSize = .zero
    @State private var isPinching = false
    @State private var swapTabletopSides = false
    @State private var compactTabletopTab: Int = 0
    @State private var gestureHUDProgress: Double?
    @FocusState private var isPlayerFocused: Bool

    enum DragKind { case none, brightness, volume, seek }

    let player = PlayerEngineController.shared

    public init(previewOverride: Binding<DuoPreviewOverride>) {
        self._previewOverride = previewOverride
    }

    public var body: some View {
        DuoPostureReader(previewOverride: previewOverride) { mode, size in
            Group {
                if case .tabletop(let hingeRect) = mode {
                    tabletopLayout(totalSize: size, hingeRect: hingeRect)
                } else {
                    theaterLayout(mode: mode, totalSize: size)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CinemaTheme.stageBlack.ignoresSafeArea())
            .preferredColorScheme(.dark)
            .statusBarHidden(!controlsVisible)
            .focusable()
            .focused($isPlayerFocused)
            .onAppear { isPlayerFocused = true }
            .onKeyPress(.space) { player.togglePlayPause(); return .handled }
            .onKeyPress(.leftArrow) { player.jump(by: -Double(AppDataStore.shared.settings.seekStepSeconds)); return .handled }
            .onKeyPress(.rightArrow) { player.jump(by: Double(AppDataStore.shared.settings.seekStepSeconds)); return .handled }
            .onKeyPress(.upArrow) { player.setVolume(player.volumeLevel + 0.08); return .handled }
            .onKeyPress(.downArrow) { player.setVolume(player.volumeLevel - 0.08); return .handled }
            .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in
                if mode.isWide { showSideDrawer.toggle() }
                return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "mM")) { _ in
                player.toggleMute(); return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "[")) { _ in
                player.setRate(player.playbackRate - 0.25); return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "]")) { _ in
                player.setRate(player.playbackRate + 0.25); return .handled
            }
            .onKeyPress(.escape) {
                if showToolSheet { showToolSheet = false }
                else if showSideDrawer { showSideDrawer = false }
                else { player.stopAndDismiss() }
                return .handled
            }
        }
        .sheet(isPresented: $showToolSheet) {
            NavigationStack {
                PlayerToolPanel(selectedTab: $toolTab)
                    .navigationTitle(LocalizedStringKey(toolTab.titleKey))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("common.done") { showToolSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .sheetBesideHinge(paper: CinemaTheme.surfaceBase)
        }
        .onAppear {
            SystemMediaControlBridge.shared.attachIfNeeded()
            scheduleAutoHide()
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .duoPlayerDebugOpenDrawer)) { note in
            if let tab = note.object as? PlayerToolTab {
                toolTab = tab
                showSideDrawer = true
            }
        }
        #endif
    }

    // MARK: - 1. Full Theater & Unfolded Dual-Pane Drawer

    private func theaterLayout(mode: DuoLayoutMode, totalSize: CGSize) -> some View {
        let canSplit = mode.isWide && totalSize.width >= 760
        let hingeGap: CGFloat = mode.isBook ? (mode.hingeRect?.width ?? 40) : 0
        let drawerWidth: CGFloat = mode.isBook
            ? max(280, ((totalSize.width - hingeGap) / 2).rounded())
            : min(340, (totalSize.width * 0.36).rounded())

        return HStack(spacing: hingeGap) {
            ZStack {
                videoSurfaceWithGestures(totalSize: totalSize, edgeToEdge: true)
                nativeSubtitleOverlay(bottomPadding: (!isLocked && (controlsVisible || !player.isPlaying)) ? 148 : 28)
                if isLocked {
                    lockOnlyButton
                } else if controlsVisible || !player.isPlaying {
                    overlayControls(mode: mode, canSplit: canSplit, totalWidth: totalSize.width)
                }
                toastAndBufferingOverlay
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if canSplit && (showSideDrawer || mode.isBook) {
                PlayerToolPanel(selectedTab: $toolTab)
                    .frame(width: drawerWidth)
                    .frame(maxHeight: .infinity)
                    .overlay(Rectangle().fill(CinemaTheme.borderSubtle).frame(width: 1), alignment: .leading)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showSideDrawer)
    }

    // MARK: - 2. iPhone Duo Half-Folded Tabletop Control Deck

    private func tabletopLayout(totalSize: CGSize, hingeRect: CGRect) -> some View {
        let splits = DuoGeometry.tabletopSplits(totalHeight: totalSize.height, hingeRect: hingeRect)

        return VStack(spacing: 0) {
            // Upper screen: 100% pure unobstructed video stage
            ZStack {
                videoSurfaceWithGestures(totalSize: CGSize(width: totalSize.width, height: splits.upper), edgeToEdge: false)
                nativeSubtitleOverlay(bottomPadding: 14)
                HStack(spacing: 8) {
                    Button { player.minimizeToMiniPlayer() } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .accessibilityLabel("player.minimize")
                    Spacer()
                    ModeBadgePill(mode: .tabletop(hingeRect: hingeRect))
                    if previewOverride == .tabletop {
                        Button {
                            previewOverride = .automatic
                        } label: {
                            Text("player.tabletop.exit")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.55), in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .frame(maxHeight: .infinity, alignment: .top)
                toastAndBufferingOverlay
            }
            .frame(height: splits.upper)
            .clipped()

            // Reserved Hinge Safe Zone — zero text or buttons ever cross the fold
            Color.black
                .frame(height: splits.gap)
                .overlay(
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 48, height: 3)
                )

            // Lower screen: Studio hardware-style Control Deck + Trackpad + Tool Panel
            VStack(spacing: 0) {
                if totalSize.width >= 600 {
                    HStack(spacing: 12) {
                        if swapTabletopSides {
                            PlayerToolPanel(selectedTab: $toolTab)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .padding(.vertical, 10)
                                .padding(.leading, 10)
                            tabletopTransportColumn(totalWidth: totalSize.width)
                                .frame(width: (totalSize.width * 0.46).rounded())
                        } else {
                            tabletopTransportColumn(totalWidth: totalSize.width)
                                .frame(width: (totalSize.width * 0.46).rounded())
                            PlayerToolPanel(selectedTab: $toolTab)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .padding(.vertical, 10)
                                .padding(.trailing, 10)
                        }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    Picker("", selection: $compactTabletopTab) {
                        Text("player.tabletop.controls").tag(0)
                        Text("player.tabletop.tools").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    if compactTabletopTab == 0 {
                        tabletopTransportColumn(totalWidth: totalSize.width)
                    } else {
                        PlayerToolPanel(selectedTab: $toolTab)
                    }
                }
            }
            .frame(height: splits.lower)
            .background(CinemaTheme.surfaceBase)
        }
    }

    private func tabletopTransportColumn(totalWidth: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(player.currentItem?.title ?? "")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CinemaTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                if totalWidth >= 600 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { swapTabletopSides.toggle() }
                    } label: {
                        Image(systemName: "rectangle.2.swap")
                            .foregroundStyle(CinemaTheme.accent)
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel("player.tabletop.swap")
                }
                Button { player.cycleFullscreenFillMode() } label: {
                    Image(systemName: fullscreenFillIconName)
                        .foregroundStyle(isFullscreenFillActive ? CinemaTheme.accent : CinemaTheme.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("player.fullscreen.toggle")
                Button { player.takeSnapshot() } label: {
                    Image(systemName: "camera").foregroundStyle(CinemaTheme.textSecondary).frame(width: 30, height: 30)
                }
                Button { player.toggleRecording() } label: {
                    Image(systemName: player.isRecording ? "stop.circle.fill" : "record.circle")
                        .foregroundStyle(player.isRecording ? CinemaTheme.danger : CinemaTheme.textSecondary)
                        .frame(width: 30, height: 30)
                }
            }

            if player.isABLoopActive, let a = player.abLoopASeconds, let b = player.abLoopBSeconds {
                Text("A-B \(TimeFormatter.string(from: a))–\(TimeFormatter.string(from: b)) (\(Int(max(0, b - a)))s)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(CinemaTheme.stageBlack)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(CinemaTheme.warning, in: Capsule())
            }

            progressBarView

            HStack(spacing: 14) {
                Button { player.playPrevious() } label: {
                    Image(systemName: "backward.end.fill").font(.title3).frame(minWidth: 36, minHeight: 40)
                }
                .accessibilityLabel("player.prev")
                Button { player.stepFrame(forward: false) } label: {
                    Image(systemName: "backward.frame.fill").font(.body).frame(minWidth: 32, minHeight: 40)
                }
                .accessibilityLabel("player.frame_prev")
                Button { player.jump(by: -Double(AppDataStore.shared.settings.seekStepSeconds)) } label: {
                    Image(systemName: seekBackwardIconName).font(.title3).frame(minWidth: 36, minHeight: 40)
                }
                .accessibilityLabel("player.seek_back")
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.bold())
                        .foregroundStyle(CinemaTheme.stageBlack)
                        .frame(width: 54, height: 54)
                        .background(CinemaTheme.accent, in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "player.pause" : "player.play")
                Button { player.jump(by: Double(AppDataStore.shared.settings.seekStepSeconds)) } label: {
                    Image(systemName: seekForwardIconName).font(.title3).frame(minWidth: 36, minHeight: 40)
                }
                .accessibilityLabel("player.seek_forward")
                Button { player.stepFrame(forward: true) } label: {
                    Image(systemName: "forward.frame.fill").font(.body).frame(minWidth: 32, minHeight: 40)
                }
                .accessibilityLabel("player.frame_next")
                Button { player.playNext() } label: {
                    Image(systemName: "forward.end.fill").font(.title3).frame(minWidth: 36, minHeight: 40)
                }
                .accessibilityLabel("player.next")
            }
            .foregroundStyle(CinemaTheme.textPrimary)

            // Dedicated lower-deck gesture trackpad (never smudges the top screen!)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(CinemaTheme.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1)
                    )
                VStack(spacing: 4) {
                    Image(systemName: "hand.draw")
                        .foregroundStyle(CinemaTheme.accent.opacity(0.75))
                    Text("player.touchpad.hint")
                        .font(.caption2)
                        .foregroundStyle(CinemaTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
            }
            .frame(maxHeight: .infinity)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if abs(dx) > abs(dy) {
                            guard player.isSeekable else { return }
                            if gestureKind == .none {
                                gestureKind = .seek
                                gestureStartTime = player.currentTimeSeconds
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            let delta = Double(dx) * 0.25
                            let target = max(0, player.durationSeconds > 0 ? min(player.durationSeconds, gestureStartTime + delta) : gestureStartTime + delta)
                            activeGestureLabel = TimeFormatter.string(from: target)
                            gestureHUDProgress = player.durationSeconds > 0 ? target / player.durationSeconds : nil
                        } else {
                            if gestureKind == .none {
                                gestureKind = .volume
                                gestureStartVolume = SystemMediaControlBridge.shared.currentSystemVolume()
                            }
                            let next = max(0, min(1, gestureStartVolume - Float(dy / 160)))
                            player.setVolume(next)
                            activeGestureLabel = "Vol \(Int(next * 100))%"
                            gestureHUDProgress = Double(next)
                        }
                    }
                    .onEnded { value in
                        if gestureKind == .seek && player.isSeekable {
                            player.seek(toSeconds: gestureStartTime + Double(value.translation.width) * 0.25)
                        }
                        gestureKind = .none
                        activeGestureLabel = nil
                        gestureHUDProgress = nil
                    }
            )
        }
        .padding(14)
    }

    // MARK: - Persistent Video Surface + Gestures

    private func videoSurfaceWithGestures(totalSize: CGSize, edgeToEdge: Bool = true) -> some View {
        ZStack {
            ReparentingVideoView(hostedView: player.activeEngine == .vlc ? player.vlcCanvasView : player.avContainerView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .allowsHitTesting(false)
                .ignoresSafeArea(edges: edgeToEdge ? .all : [.top, .horizontal])

            // Extra dimming only below 0% hardware brightness
            if player.extraDimOpacity > 0.01 {
                Color.black.opacity(Double(player.extraDimOpacity))
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            }

            if abs(player.pinchZoomScale - 1.0) > 0.08 {
                Button {
                    player.resetVideoTransform()
                } label: {
                    Text(String(format: "%.1fx · Reset", player.pinchZoomScale))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 64)
                .padding(.trailing, 16)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { location in
            guard !isLocked else { return }
            let xFrac = location.x / max(1, totalSize.width)
            let step = Double(AppDataStore.shared.settings.seekStepSeconds)
            if xFrac < 0.28 {
                player.jump(by: -step)
            } else if xFrac > 0.72 {
                player.jump(by: step)
            } else {
                // Never pause/play on screen taps; only toggle HUD visibility.
                withAnimation(.easeInOut(duration: 0.18)) {
                    controlsVisible.toggle()
                }
                if controlsVisible { scheduleAutoHide() }
            }
        }
        .onTapGesture(count: 1) {
            guard !isLocked else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                controlsVisible.toggle()
            }
            if controlsVisible { scheduleAutoHide() }
        }
        .onLongPressGesture(minimumDuration: 0.45, pressing: { pressing in
            if !pressing && isSpeedBoostActive {
                isSpeedBoostActive = false
                player.endTemporarySpeedBoost()
            }
        }, perform: {
            guard !isLocked else { return }
            isSpeedBoostActive = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            player.beginTemporarySpeedBoost()
        })
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    guard !isLocked, !isPinching, !isSpeedBoostActive, AppDataStore.shared.settings.gestureSwipeEnabled else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if gestureKind == .none {
                        if player.pinchZoomScale > 1.05 {
                            panStartOffset = player.panOffset
                        }
                        if abs(dx) > abs(dy) * 1.2 {
                            gestureKind = .seek
                            gestureStartTime = player.currentTimeSeconds
                        } else if value.startLocation.x < totalSize.width * 0.5 {
                            gestureKind = .brightness
                            gestureStartBrightness = SystemMediaControlBridge.shared.currentScreenBrightness()
                        } else {
                            gestureKind = .volume
                            gestureStartVolume = SystemMediaControlBridge.shared.currentSystemVolume()
                        }
                    }
                    if player.pinchZoomScale > 1.05 && gestureKind != .none {
                        player.panOffset = CGSize(width: panStartOffset.width + dx, height: panStartOffset.height + dy)
                        player.applyCanvasTransform()
                        return
                    }
                    switch gestureKind {
                    case .seek:
                        guard player.isSeekable else { return }
                        let delta = Double(dx) * 0.28
                        let target = max(0, player.durationSeconds > 0 ? min(player.durationSeconds, gestureStartTime + delta) : gestureStartTime + delta)
                        activeGestureLabel = "\(TimeFormatter.string(from: target))"
                        gestureHUDProgress = player.durationSeconds > 0 ? target / player.durationSeconds : nil
                    case .brightness:
                        let next = max(-0.5, min(1.0, gestureStartBrightness - dy / 220))
                        player.setBrightnessGesture(next)
                        let pct = Int(((max(0, next)) * 100).rounded())
                        activeGestureLabel = next < 0 ? "☾ \(Int((abs(next) * 100).rounded()))%" : "☀ \(pct)%"
                        gestureHUDProgress = Double(max(0, min(1, next)))
                    case .volume:
                        let next = max(0, min(1, gestureStartVolume - Float(dy / 220)))
                        player.setVolume(next)
                        activeGestureLabel = "Vol \(Int(next * 100))%"
                        gestureHUDProgress = Double(next)
                    case .none:
                        break
                    }
                }
                .onEnded { value in
                    if player.pinchZoomScale <= 1.05 && gestureKind == .seek && player.isSeekable {
                        player.seek(toSeconds: gestureStartTime + Double(value.translation.width) * 0.28)
                    }
                    gestureKind = .none
                    activeGestureLabel = nil
                    gestureHUDProgress = nil
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    guard !isLocked else { return }
                    if !isPinching {
                        isPinching = true
                        pinchStartScale = player.pinchZoomScale
                    }
                    player.pinchZoomScale = max(0.5, min(3.5, pinchStartScale * scale))
                    player.applyCanvasTransform()
                }
                .onEnded { _ in
                    isPinching = false
                }
        )
    }

    private func nativeSubtitleOverlay(bottomPadding: CGFloat) -> some View {
        Group {
            if let text = player.activeSubtitleCueText, !text.isEmpty {
                let scaleFactor = CGFloat(max(0.75, min(1.8, player.subtitleScale / 0.72)))
                Text(text)
                    .font(.system(size: (15 * scaleFactor).rounded(), weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 18)
                    .padding(.bottom, bottomPadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.15), value: bottomPadding)
            }
        }
    }

    // MARK: - Overlay Controls

    private func overlayControls(mode: DuoLayoutMode, canSplit: Bool, totalWidth: CGFloat) -> some View {
        let isCompactTop = totalWidth < 500
        return VStack {
            // Top bar
            HStack(spacing: 8) {
                Button {
                    player.minimizeToMiniPlayer()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel("player.minimize")

                VStack(alignment: .leading, spacing: 2) {
                    Text(player.currentItem?.title ?? "")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(player.currentItem?.fileExtensionBadge ?? "")
                        if player.videoWidth > 0 {
                            Text("\(player.videoWidth)×\(player.videoHeight)")
                        }
                        Text(player.activeEngine.displayName)
                    }
                    .font(.caption2)
                    .foregroundStyle(CinemaTheme.accent)
                }

                Spacer(minLength: 4)

                if isCompactTop {
                    // Shift left of iPhone Duo cover camera bezel when top-right safe area overlaps
                    Menu {
                        ForEach(PlaybackEngineKind.allCases) { eng in
                            Button {
                                player.switchEngine(to: eng)
                            } label: {
                                if player.activeEngine == eng {
                                    Label(eng.displayName, systemImage: "checkmark")
                                } else {
                                    Text(eng.displayName)
                                }
                            }
                        }
                        Divider()
                        Button { player.togglePiP() } label: {
                            Label("PiP", systemImage: "pip.enter")
                        }
                        Button { previewOverride = .tabletop } label: {
                            Label("player.tabletop.enter", systemImage: "laptopcomputer")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .padding(.trailing, 4)
                } else {
                    Menu {
                        ForEach(PlaybackEngineKind.allCases) { eng in
                            Button {
                                player.switchEngine(to: eng)
                            } label: {
                                if player.activeEngine == eng {
                                    Label(eng.displayName, systemImage: "checkmark")
                                } else {
                                    Text(eng.displayName)
                                }
                            }
                        }
                        Divider()
                        Button { player.togglePiP() } label: {
                            Label("PiP", systemImage: "pip.enter")
                        }
                    } label: {
                        Image(systemName: "cpu")
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.55), in: Circle())
                    }

                    AirPlayRoutePicker(tintColor: .white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.55), in: Circle())

                    Button {
                        previewOverride = .tabletop
                    } label: {
                        Image(systemName: "laptopcomputer")
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .accessibilityLabel("player.tabletop.enter")

                    if canSplit {
                        Button {
                            showSideDrawer.toggle()
                        } label: {
                            Image(systemName: showSideDrawer ? "sidebar.right" : "rectangle.split.2x1")
                                .foregroundStyle(showSideDrawer ? CinemaTheme.stageBlack : .white)
                                .frame(width: 36, height: 36)
                                .background(showSideDrawer ? CinemaTheme.accent : .black.opacity(0.55), in: Circle())
                        }
                        .accessibilityLabel(showSideDrawer ? "player.drawer.close" : "player.drawer.open")
                    }
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, max(12, trailingOcclusion))
            .padding(.top, 10)
            .padding(.bottom, 18)
            .background(
                LinearGradient(colors: [.black.opacity(0.78), .clear], startPoint: .top, endPoint: .bottom)
            )

            Spacer()

            // Bottom bar
            VStack(spacing: 10) {
                progressBarView

                HStack(spacing: 14) {
                    Button {
                        isLocked.toggle()
                        if isLocked { controlsVisible = false }
                    } label: {
                        Image(systemName: isLocked ? "lock.fill" : "lock.open")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(isLocked ? "player.unlock" : "player.lock")

                    Spacer()

                    Button { player.playPrevious(); scheduleAutoHide() } label: {
                        Image(systemName: "backward.end.fill").font(.title3).frame(minWidth: 40, minHeight: 40)
                    }
                    .accessibilityLabel("player.prev")
                    Button { player.jump(by: -Double(AppDataStore.shared.settings.seekStepSeconds)); scheduleAutoHide() } label: {
                        Image(systemName: seekBackwardIconName).font(.title3).frame(minWidth: 40, minHeight: 40)
                    }
                    .accessibilityLabel("player.seek_back")
                    Button { player.togglePlayPause(); scheduleAutoHide() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.bold())
                            .foregroundStyle(CinemaTheme.stageBlack)
                            .frame(width: 52, height: 52)
                            .background(CinemaTheme.accent, in: Circle())
                    }
                    .accessibilityLabel(player.isPlaying ? "player.pause" : "player.play")
                    Button { player.jump(by: Double(AppDataStore.shared.settings.seekStepSeconds)); scheduleAutoHide() } label: {
                        Image(systemName: seekForwardIconName).font(.title3).frame(minWidth: 40, minHeight: 40)
                    }
                    .accessibilityLabel("player.seek_forward")
                    Button { player.playNext(); scheduleAutoHide() } label: {
                        Image(systemName: "forward.end.fill").font(.title3).frame(minWidth: 40, minHeight: 40)
                    }
                    .accessibilityLabel("player.next")

                    Spacer()

                    Button {
                        player.cycleFullscreenFillMode()
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: fullscreenFillIconName)
                            .foregroundStyle(isFullscreenFillActive ? CinemaTheme.accent : .white)
                            .frame(width: 40, height: 44)
                    }
                    .accessibilityLabel("player.fullscreen.toggle")

                    Button {
                        openTool(.tracks, canSplit: canSplit)
                    } label: {
                        Image(systemName: "captions.bubble")
                            .frame(width: 40, height: 44)
                    }
                    .accessibilityLabel("player.tool.tracks")
                }
                .foregroundStyle(.white)

                // Quick feature pills (LocalizedStringKey ensures instant in-app locale switch)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        quickPillText(player.aspectPreset.displayTitle, icon: fullscreenFillIconName, highlighted: isFullscreenFillActive) {
                            player.cycleFullscreenFillMode()
                            scheduleAutoHide()
                        }
                        quickPillText(String(format: "%.2gx", player.playbackRate), icon: "speedometer") {
                            openTool(.abAndSpeed, canSplit: canSplit)
                        }
                        quickPillText(player.isABLoopActive ? "A-B ON" : "A-B", icon: "repeat", highlighted: player.isABLoopActive) {
                            openTool(.abAndSpeed, canSplit: canSplit)
                        }
                        quickPillText("EQ", icon: "slider.vertical.3", highlighted: player.eqEnabled) {
                            openTool(.eqAndColor, canSplit: canSplit)
                        }
                        quickPill("player.snapshot", icon: "camera") {
                            player.takeSnapshot()
                        }
                        quickPill(player.isRecording ? "player.record.stop" : "player.record", icon: "record.circle", highlighted: player.isRecording) {
                            player.toggleRecording()
                        }
                        quickPill("player.tool.queue", icon: "list.bullet") {
                            openTool(.queue, canSplit: canSplit)
                        }
                        quickPill("player.tool.info", icon: "info.circle") {
                            openTool(.info, canSplit: canSplit)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 20)
            .padding(.bottom, 10)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom)
            )
        }
    }

    private var progressBarView: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let maxDur = max(1, player.durationSeconds)
                let activeSec = isScrubbing ? scrubSeconds : player.currentTimeSeconds
                let frac = min(1, max(0, activeSec / maxDur))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.24)).frame(height: 5)
                    if let a = player.abLoopASeconds, let b = player.abLoopBSeconds, maxDur > 1 {
                        let ax = geo.size.width * min(1, max(0, a / maxDur))
                        let bx = geo.size.width * min(1, max(0, b / maxDur))
                        Capsule()
                            .fill(CinemaTheme.warning.opacity(0.85))
                            .frame(width: max(4, bx - ax), height: 5)
                            .offset(x: ax)
                    }
                    Capsule().fill(CinemaTheme.accent).frame(width: max(6, geo.size.width * frac), height: 5)
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .offset(x: max(0, min(geo.size.width - 14, geo.size.width * frac - 7)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard player.isSeekable else { return }
                            hideTask?.cancel()
                            isScrubbing = true
                            let p = max(0, min(1, v.location.x / max(1, geo.size.width)))
                            scrubSeconds = p * maxDur
                        }
                        .onEnded { v in
                            guard player.isSeekable else { return }
                            let p = max(0, min(1, v.location.x / max(1, geo.size.width)))
                            player.seek(toSeconds: p * maxDur)
                            isScrubbing = false
                            scheduleAutoHide()
                        }
                )
            }
            .frame(height: 24)

            HStack {
                Text(TimeFormatter.string(from: isScrubbing ? scrubSeconds : player.currentTimeSeconds))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                if player.durationSeconds > 0 {
                    Text(TimeFormatter.string(from: player.durationSeconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Text("LIVE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(CinemaTheme.danger)
                }
            }
        }
    }

    private func quickPill(_ key: LocalizedStringKey, icon: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.caption2)
                Text(key).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(highlighted ? CinemaTheme.stageBlack : .white)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(highlighted ? CinemaTheme.accent : Color.white.opacity(0.14), in: Capsule())
        }
    }

    private func quickPillText(_ label: String, icon: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.caption2)
                Text(label).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(highlighted ? CinemaTheme.stageBlack : .white)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(highlighted ? CinemaTheme.accent : Color.white.opacity(0.14), in: Capsule())
        }
    }

    private var lockOnlyButton: some View {
        VStack {
            HStack {
                Button {
                    isLocked = false
                    controlsVisible = true
                } label: {
                    Label("player.unlock", systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                Spacer()
            }
            .padding(20)
            Spacer()
        }
    }

    private var toastAndBufferingOverlay: some View {
        ZStack {
            if let err = player.playbackError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(CinemaTheme.warning)
                    Text(err)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let item = player.currentItem {
                        Button("common.retry") {
                            let resumeAt = player.lastErrorResumeSeconds > 1 ? player.lastErrorResumeSeconds : nil
                            player.play(item: item, queue: player.queue, startAt: resumeAt)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.stageBlack)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.accent, in: Capsule())
                    }
                }
                .padding(24)
                .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 18))
                .padding(24)
            } else if player.isBuffering {
                VStack(spacing: 8) {
                    ProgressView().tint(CinemaTheme.accent).scaleEffect(1.2)
                    Text("player.buffering").font(.caption).foregroundStyle(.white)
                }
                .padding(18)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
            }

            if let label = activeGestureLabel ?? player.statusToast {
                VStack(spacing: 6) {
                    Text(label)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                    if let prog = gestureHUDProgress {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.22))
                                Capsule().fill(CinemaTheme.accent).frame(width: max(4, g.size.width * prog))
                            }
                        }
                        .frame(width: 120, height: 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .allowsHitTesting(false)
            }
        }
    }

    private func openTool(_ tab: PlayerToolTab, canSplit: Bool) {
        toolTab = tab
        if canSplit {
            showSideDrawer = true
        } else {
            showToolSheet = true
        }
    }

    private var isFullscreenFillActive: Bool {
        player.aspectPreset == .fill || player.aspectPreset == .stretch
    }

    private var fullscreenFillIconName: String {
        switch player.aspectPreset {
        case .fill: return "arrow.down.right.and.arrow.up.left"
        case .stretch: return "arrow.left.and.right.square.fill"
        default: return "arrow.up.left.and.arrow.down.right"
        }
    }

    private var seekBackwardIconName: String {
        switch AppDataStore.shared.settings.seekStepSeconds {
        case 5: return "gobackward.5"
        case 15: return "gobackward.15"
        case 30: return "gobackward.30"
        default: return "gobackward.10"
        }
    }

    private var seekForwardIconName: String {
        switch AppDataStore.shared.settings.seekStepSeconds {
        case 5: return "goforward.5"
        case 15: return "goforward.15"
        case 30: return "goforward.30"
        default: return "goforward.10"
        }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.5))
            if !Task.isCancelled && player.isPlaying && !showSideDrawer && !isScrubbing {
                withAnimation(.easeInOut(duration: 0.25)) {
                    controlsVisible = false
                }
            }
        }
    }
}
