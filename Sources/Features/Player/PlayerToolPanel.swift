import SwiftUI
import UniformTypeIdentifiers

public enum PlayerToolTab: String, CaseIterable, Identifiable, Sendable {
    case queue
    case tracks
    case eqAndColor
    case abAndSpeed
    case info

    public var id: String { rawValue }

    public var titleKey: String {
        switch self {
        case .queue: return "player.tool.queue"
        case .tracks: return "player.tool.tracks"
        case .eqAndColor: return "player.tool.eq"
        case .abAndSpeed: return "player.tool.ab"
        case .info: return "player.tool.info"
        }
    }

    public var iconName: String {
        switch self {
        case .queue: return "list.bullet"
        case .tracks: return "captions.bubble"
        case .eqAndColor: return "slider.vertical.3"
        case .abAndSpeed: return "repeat"
        case .info: return "info.circle"
        }
    }
}

/// Reusable studio tool deck displayed inside:
/// 1. iPhone Duo unfolded Theater Right Drawer
/// 2. iPhone Duo half-folded Tabletop Lower Control Deck
/// 3. Compact iPhone modal sheet
public struct PlayerToolPanel: View {
    @Binding var selectedTab: PlayerToolTab
    @State private var showSubtitleImporter = false
    let player = PlayerEngineController.shared

    public init(selectedTab: Binding<PlayerToolTab>) {
        self._selectedTab = selectedTab
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Compact icon + title tab strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PlayerToolTab.allCases) { tab in
                        Button {
                            selectedTab = tab
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.iconName)
                                    .font(.caption.weight(.semibold))
                                Text(LocalizedStringKey(tab.titleKey))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(selectedTab == tab ? CinemaTheme.stageBlack : CinemaTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(selectedTab == tab ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }

            Divider().background(CinemaTheme.borderSubtle)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .queue:
                        queueContent
                    case .tracks:
                        tracksContent
                    case .eqAndColor:
                        eqAndColorContent
                    case .abAndSpeed:
                        abAndSpeedContent
                    case .info:
                        infoContent
                    }
                }
                .padding(14)
            }
        }
        .background(CinemaTheme.surfaceBase)
        .fileImporter(isPresented: $showSubtitleImporter, allowedContentTypes: [.plainText, .data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                player.loadExternalSubtitle(from: url)
            }
        }
    }

    private var queueContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(player.queue.enumerated()), id: \.offset) { idx, item in
                let isActive = idx == player.queueIndex
                HStack(spacing: 10) {
                    Button {
                        player.play(item: item, queue: player.queue)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isActive ? "waveform" : item.sourceKind.iconName)
                                .foregroundStyle(isActive ? CinemaTheme.accent : CinemaTheme.textSecondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                                    .foregroundStyle(isActive ? CinemaTheme.accent : CinemaTheme.textPrimary)
                                    .lineLimit(1)
                                Text(item.fileExtensionBadge)
                                    .font(.caption2)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if player.queue.count > 1 && !isActive {
                        Button {
                            player.removeFromQueue(at: idx)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(CinemaTheme.textSecondary)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("library.action.delete")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isActive ? CinemaTheme.accent.opacity(0.14) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var tracksContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("player.audio_tracks")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CinemaTheme.textSecondary)

            if player.audioTracks.isEmpty {
                Text("—").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
            } else {
                ForEach(player.audioTracks) { track in
                    Button {
                        player.selectAudioTrack(track)
                    } label: {
                        HStack {
                            Text(track.name)
                                .font(.subheadline)
                                .foregroundStyle(CinemaTheme.textPrimary)
                            Spacer()
                            if !track.extraInfo.isEmpty {
                                Text(track.extraInfo).font(.caption2).foregroundStyle(CinemaTheme.textSecondary)
                            }
                            if track.isSelected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(CinemaTheme.accent)
                            }
                        }
                        .padding(10)
                        .background(track.isSelected ? CinemaTheme.accent.opacity(0.14) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            // Audio sync delay
            HStack {
                Text("player.audio_delay").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
                Spacer()
                Button("-50ms") { player.setAudioDelay(ms: player.audioDelayMs - 50) }
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 34)
                Button { player.setAudioDelay(ms: 0) } label: {
                    Text("\(player.audioDelayMs)ms").font(.caption.monospacedDigit()).foregroundStyle(CinemaTheme.accent).frame(width: 62)
                }
                Button("+50ms") { player.setAudioDelay(ms: player.audioDelayMs + 50) }
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 34)
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))

            Divider().background(CinemaTheme.borderSubtle)

            HStack {
                Text("player.subtitle_tracks")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CinemaTheme.textSecondary)
                Spacer()
                Menu {
                    ForEach(SubtitleTextEncoding.allCases) { enc in
                        Button {
                            player.changeSubtitleEncoding(enc)
                        } label: {
                            if player.subtitleEncoding == enc {
                                Label(enc.displayName, systemImage: "checkmark")
                            } else {
                                Text(enc.displayName)
                            }
                        }
                    }
                } label: {
                    Text(player.subtitleEncoding == .auto ? player.detectedSubtitleEncoding.displayName : player.subtitleEncoding.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(CinemaTheme.surfaceElevated, in: Capsule())
                }
                Button {
                    showSubtitleImporter = true
                } label: {
                    Label("player.subtitle_load", systemImage: "plus.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CinemaTheme.accent)
                }
            }

            Button {
                player.disableAllSubtitles()
            } label: {
                HStack {
                    Text("player.subtitle_off").font(.subheadline).foregroundStyle(CinemaTheme.textPrimary)
                    Spacer()
                    if player.selectedSubtitleIDs.isEmpty {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(CinemaTheme.accent)
                    }
                }
                .padding(10)
                .background(player.selectedSubtitleIDs.isEmpty ? CinemaTheme.accent.opacity(0.14) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
            }

            ForEach(player.subtitleTracks) { track in
                let badge = player.subtitleOrderBadge(for: track.id)
                Button {
                    player.toggleSubtitleTrack(track)
                } label: {
                    HStack(spacing: 8) {
                        if let badge {
                            Text("\(badge)")
                                .font(.caption2.bold())
                                .foregroundStyle(CinemaTheme.stageBlack)
                                .frame(width: 20, height: 20)
                                .background(CinemaTheme.accent, in: Circle())
                        }
                        Text(track.name).font(.subheadline).foregroundStyle(CinemaTheme.textPrimary)
                        Spacer()
                        if badge != nil {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(CinemaTheme.accent)
                        }
                    }
                    .padding(10)
                    .background(badge != nil ? CinemaTheme.accent.opacity(0.14) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            if !player.subtitleCues.isEmpty {
                Divider().background(CinemaTheme.borderSubtle)
                HStack {
                    Label("player.cues.title", systemImage: "text.bubble")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textSecondary)
                    Spacer()
                    Button { player.jumpToPreviousSubtitleCue() } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 30, height: 28)
                            .background(CinemaTheme.surfaceElevated, in: Circle())
                    }
                    .accessibilityLabel("player.cues.prev")
                    Button { player.replayCurrentSubtitleCue() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2.weight(.semibold))
                            .frame(width: 30, height: 28)
                            .background(CinemaTheme.surfaceElevated, in: Circle())
                    }
                    .accessibilityLabel("player.cues.replay")
                    Button { player.jumpToNextSubtitleCue() } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 30, height: 28)
                            .background(CinemaTheme.surfaceElevated, in: Circle())
                    }
                    .accessibilityLabel("player.cues.next")
                }

                VStack(spacing: 6) {
                    ForEach(Array(player.subtitleCues.prefix(40).enumerated()), id: \.element.id) { idx, cue in
                        let isCurrent = player.currentSubtitleCueIndex == idx
                        Button {
                            player.seek(toSeconds: cue.startSeconds)
                            player.currentSubtitleCueIndex = idx
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text(TimeFormatter.string(from: cue.startSeconds))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(isCurrent ? CinemaTheme.accent : CinemaTheme.textSecondary)
                                    .frame(width: 40, alignment: .leading)
                                Text(cue.text)
                                    .font(.caption)
                                    .foregroundStyle(isCurrent ? CinemaTheme.textPrimary : CinemaTheme.textSecondary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(8)
                            .background(isCurrent ? CinemaTheme.accent.opacity(0.16) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Text("player.subtitle_delay").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
                Spacer()
                Button("-50ms") { player.setSubtitleDelay(ms: player.subtitleDelayMs - 50) }
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 34)
                Button { player.setSubtitleDelay(ms: 0) } label: {
                    Text("\(player.subtitleDelayMs)ms").font(.caption.monospacedDigit()).foregroundStyle(CinemaTheme.accent).frame(width: 62)
                }
                Button("+50ms") { player.setSubtitleDelay(ms: player.subtitleDelayMs + 50) }
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 34)
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("player.subtitle_scale").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
                    Spacer()
                    Text(String(format: "%.1fx", player.subtitleScale)).font(.caption.monospacedDigit()).foregroundStyle(CinemaTheme.accent)
                }
                Slider(
                    value: Binding(get: { player.subtitleScale }, set: { player.setSubtitleScale($0) }),
                    in: 0.6...2.2
                )
                .tint(CinemaTheme.accent)
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var eqAndColorContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("player.eq_title").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        player.selectEQPreset(index: -1)
                    } label: {
                        Text("player.eq_off")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(!player.eqEnabled ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(!player.eqEnabled ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                    }
                    ForEach(Array(player.eqPresetNames.enumerated()), id: \.offset) { idx, name in
                        Button {
                            player.selectEQPreset(index: idx)
                        } label: {
                            Text(name)
                                .font(.caption)
                                .foregroundStyle(player.eqPresetIndex == idx && player.eqEnabled ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(player.eqPresetIndex == idx && player.eqEnabled ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                        }
                    }
                }
            }

            // 100-200% Software Volume Boost (independent of system volume)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("player.audio_boost").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
                    Spacer()
                    Text("\(player.softwareAudioBoostPercent)%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(player.softwareAudioBoostPercent > 100 ? CinemaTheme.accent : CinemaTheme.textPrimary)
                }
                Slider(
                    value: Binding(
                        get: { Double(player.softwareAudioBoostPercent) },
                        set: { player.setSoftwareAudioBoost(percent: Int($0.rounded())) }
                    ),
                    in: 100...200,
                    step: 5
                )
                .tint(CinemaTheme.accent)
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))

            // 10-band equalizer sliders (horizontal scrollable faders won't hijack vertical scroll)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("player.eq_bands_hint").font(.caption2).foregroundStyle(CinemaTheme.textSecondary)
                    Spacer()
                    Button("player.reset") {
                        player.eqBands = Array(repeating: 0, count: 10)
                        player.eqPreamp = 0
                        player.applyEqualizer()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(CinemaTheme.accent)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<10, id: \.self) { i in
                            VStack(spacing: 4) {
                                Text(String(format: "%+.0f", player.eqBands[i]))
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                Stepper(
                                    "",
                                    value: Binding(
                                        get: { Double(player.eqBands[i]) },
                                        set: { player.updateEQBand(index: i, value: Float($0)) }
                                    ),
                                    in: -20...20,
                                    step: 2
                                )
                                .labelsHidden()
                                .scaleEffect(0.76)
                                .frame(height: 28)
                                let norm = CGFloat((player.eqBands[i] + 20) / 40)
                                ZStack(alignment: .bottom) {
                                    Capsule().fill(CinemaTheme.surfaceGlass)
                                    Capsule().fill(player.eqEnabled ? CinemaTheme.accent : CinemaTheme.textSecondary.opacity(0.4))
                                        .frame(height: max(6, 56 * norm))
                                    Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1).offset(y: -28)
                                }
                                .frame(width: 12, height: 56)
                                Text(player.eqFrequencies[i])
                                    .font(.system(size: 10).weight(.medium))
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                            .frame(width: 58)
                            .padding(.vertical, 8)
                            .background(CinemaTheme.surfaceBase, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))

            Divider().background(CinemaTheme.borderSubtle)

            Text("player.color_title").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ColorPreset.allCases) { preset in
                        Button {
                            player.applyColorPreset(preset)
                        } label: {
                            Text(LocalizedStringKey(preset.localizedKey))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(player.activeColorPreset == preset ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(player.activeColorPreset == preset ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                        }
                    }
                }
            }

            VStack(spacing: 8) {
                colorSlider("player.color.brightness", value: Binding(get: { player.brightness }, set: { player.brightness = $0; player.activeColorPreset = nil; player.colorEnabled = true; player.applyColorFilter() }), range: 0.4...1.8)
                colorSlider("player.color.contrast", value: Binding(get: { player.contrast }, set: { player.contrast = $0; player.activeColorPreset = nil; player.colorEnabled = true; player.applyColorFilter() }), range: 0.4...2.0)
                colorSlider("player.color.saturation", value: Binding(get: { player.saturation }, set: { player.saturation = $0; player.activeColorPreset = nil; player.colorEnabled = true; player.applyColorFilter() }), range: 0.0...2.5)
                colorSlider("player.color.hue", value: Binding(get: { player.hue }, set: { player.hue = $0; player.activeColorPreset = nil; player.colorEnabled = true; player.applyColorFilter() }), range: -180.0...180.0)
                colorSlider("player.color.gamma", value: Binding(get: { player.gamma }, set: { player.gamma = $0; player.activeColorPreset = nil; player.colorEnabled = true; player.applyColorFilter() }), range: 0.4...2.2)
            }
            .padding(10)
            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func colorSlider(_ key: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack {
            Text(LocalizedStringKey(key)).font(.caption).foregroundStyle(CinemaTheme.textSecondary).frame(width: 52, alignment: .leading)
            Slider(value: value, in: range).tint(CinemaTheme.accent)
            Text(String(format: "%.2f", value.wrappedValue)).font(.caption2.monospacedDigit()).foregroundStyle(CinemaTheme.textPrimary).frame(width: 38, alignment: .trailing)
        }
    }

    private var abAndSpeedContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("player.speed").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach([Float(0.25), 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0], id: \.self) { spd in
                    Button {
                        player.setRate(spd)
                    } label: {
                        Text(String(format: "%.2gx", spd))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(abs(player.playbackRate - spd) < 0.01 ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(abs(player.playbackRate - spd) < 0.01 ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            Divider().background(CinemaTheme.borderSubtle)

            Text("A-B Loop").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            HStack(spacing: 8) {
                Button { player.markABLoopA() } label: {
                    Text(player.abLoopASeconds.map { "A \(TimeFormatter.string(from: $0))" } ?? String(localized: "player.ab.mark_a"))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(player.abLoopASeconds != nil ? CinemaTheme.accent.opacity(0.22) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                }
                Button { player.markABLoopB() } label: {
                    Text(player.abLoopBSeconds.map { "B \(TimeFormatter.string(from: $0))" } ?? String(localized: "player.ab.mark_b"))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(player.isABLoopActive ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(player.isABLoopActive ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                }
                Button { player.clearABLoop() } label: {
                    Text("player.ab.clear")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            Divider().background(CinemaTheme.borderSubtle)

            Text("player.aspect").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(VideoAspectPreset.allCases) { preset in
                    Button {
                        player.aspectPreset = preset
                        player.applyAspectAndFit()
                    } label: {
                        Group {
                            if let key = preset.localizedKey {
                                Text(LocalizedStringKey(key))
                            } else {
                                Text(preset.label)
                            }
                        }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(player.aspectPreset == preset ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(player.aspectPreset == preset ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            Text("player.transform").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            HStack(spacing: 8) {
                Button { player.isFlippedHorizontal.toggle(); player.applyCanvasTransform() } label: {
                    Label("player.flip_h", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .font(.caption2).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(player.isFlippedHorizontal ? CinemaTheme.accent.opacity(0.24) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                }
                Button { player.isFlippedVertical.toggle(); player.applyCanvasTransform() } label: {
                    Label("player.flip_v", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                        .font(.caption2).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(player.isFlippedVertical ? CinemaTheme.accent.opacity(0.24) : CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                }
                Button { player.rotate90() } label: {
                    Image(systemName: "rotate.right").padding(.horizontal, 12).padding(.vertical, 8)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                }
                Button { player.resetVideoTransform() } label: {
                    Image(systemName: "arrow.counterclockwise").padding(.horizontal, 12).padding(.vertical, 8)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var infoContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow("player.info.engine", value: player.activeEngine.displayName)
            infoRow("player.info.source", value: player.currentItem?.sourceKind.badgeLabel ?? "-")
            infoRow("player.info.resolution", value: player.videoWidth > 0 ? "\(player.videoWidth)×\(player.videoHeight)" : "-")
            infoRow("player.info.vcodec", value: player.videoCodecName)
            infoRow("player.info.acodec", value: player.audioCodecName)
            if player.streamBitrateKbps > 0 {
                let rateText = player.streamBitrateKbps >= 1000
                    ? String(format: "%.2f Mbps", player.streamBitrateKbps / 1000.0)
                    : String(format: "%.0f kbps", player.streamBitrateKbps)
                infoRow("player.info.bitrate", value: rateText)
            }
            if player.lostFramesCount > 0 {
                infoRow("player.info.dropped", value: "\(player.lostFramesCount)")
            }
            infoRow("player.info.cache", value: "\(AppDataStore.shared.settings.networkCachingMs) ms")
            if let url = player.currentItem?.urlString {
                VStack(alignment: .leading, spacing: 4) {
                    Text("player.info.url").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
                    Text(url).font(.caption2.monospaced()).foregroundStyle(CinemaTheme.textPrimary).textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
            }

            Divider().background(CinemaTheme.borderSubtle)

            Text("player.sleep").font(.caption.weight(.semibold)).foregroundStyle(CinemaTheme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SleepTimerOption.allCases) { opt in
                        Button {
                            player.setSleepTimer(opt)
                        } label: {
                            Text(sleepLabel(opt))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(player.sleepTimerOption == opt ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(player.sleepTimerOption == opt ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func infoRow(_ key: String, value: String) -> some View {
        HStack {
            Text(LocalizedStringKey(key)).font(.caption).foregroundStyle(CinemaTheme.textSecondary)
            Spacer()
            Text(value).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(CinemaTheme.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
    }

    private func sleepLabel(_ opt: SleepTimerOption) -> String {
        switch opt {
        case .off: return String(localized: "sleep.off")
        case .endOfItem: return String(localized: "sleep.end_item")
        default: return String(format: String(localized: "sleep.minutes_fmt"), opt.rawValue)
        }
    }
}
