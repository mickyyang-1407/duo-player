import SwiftUI
import UIKit
import Photos
import AVFoundation
import AVKit
import MediaPlayer
import Observation
import VLCKit

public enum PlaybackEngineKind: String, CaseIterable, Identifiable, Sendable {
    case vlc
    case nativeAV

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vlc: return "VLC 4.0"
        case .nativeAV: return "AVPlayer (PiP)"
        }
    }
}

public enum VideoAspectPreset: String, CaseIterable, Identifiable, Sendable {
    case auto
    case fill
    case stretch
    case fit16x9
    case fit4x3
    case fit21x9
    case fit1x1

    public var id: String { rawValue }

    public var localizedKey: String? {
        switch self {
        case .auto: return "player.aspect.auto"
        case .fill: return "player.aspect.fill"
        case .stretch: return "player.aspect.stretch"
        case .fit16x9, .fit4x3, .fit21x9, .fit1x1: return nil
        }
    }

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .fill: return "Fill"
        case .stretch: return "Stretch"
        case .fit16x9: return "16:9"
        case .fit4x3: return "4:3"
        case .fit21x9: return "21:9"
        case .fit1x1: return "1:1"
        }
    }

    public var displayTitle: String {
        if let key = localizedKey {
            return String(localized: String.LocalizationValue(key))
        }
        return label
    }
}

public enum ColorPreset: String, CaseIterable, Identifiable, Sendable {
    case original
    case cinema
    case vivid
    case nightEye
    case highContrast

    public var id: String { rawValue }

    public var values: (brightness: Float, contrast: Float, saturation: Float, hue: Float, gamma: Float) {
        switch self {
        case .original: return (1.0, 1.0, 1.0, 0.0, 1.0)
        case .cinema: return (0.98, 1.12, 1.06, 0.0, 1.05)
        case .vivid: return (1.04, 1.10, 1.32, 0.0, 1.02)
        case .nightEye: return (0.82, 0.96, 0.88, 10.0, 0.92)
        case .highContrast: return (1.02, 1.30, 1.08, 0.0, 1.08)
        }
    }

    public var localizedKey: String {
        switch self {
        case .original: return "color.preset.original"
        case .cinema: return "color.preset.cinema"
        case .vivid: return "color.preset.vivid"
        case .nightEye: return "color.preset.night"
        case .highContrast: return "color.preset.contrast"
        }
    }
}

public struct TrackDescriptor: Identifiable, Hashable, Sendable {
    public var id: String
    public var index: Int
    public var name: String
    public var codec: String
    public var isSelected: Bool
    public var extraInfo: String
}

public enum SleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case min15 = 15
    case min30 = 30
    case min45 = 45
    case min60 = 60
    case endOfItem = -1

    public var id: Int { rawValue }
}

/// Core dual-engine playback controller owned at the app root.
/// Keeps a SINGLE persistent `videoCanvasView` so folding/unfolding iPhone Duo or switching Tabletop/Dual-Pane
/// re-parents the live canvas without recreating the decoder or dropping playback progress.
@MainActor
@Observable
public final class PlayerEngineController: NSObject {
    public static let shared = PlayerEngineController()

    // Persistent drawable views survive SwiftUI hierarchy rearrangements during fold/unfold.
    public let vlcCanvasView: VLCDrawableHostView = {
        let v = VLCDrawableHostView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        v.isUserInteractionEnabled = false
        return v
    }()

    public let avContainerView: AVPlayerLayerHostView = {
        let v = AVPlayerLayerHostView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        v.isUserInteractionEnabled = false
        return v
    }()

    // Active playback state
    public var activeEngine: PlaybackEngineKind = .vlc
    public var currentItem: MediaItem?
    public var queue: [MediaItem] = []
    public var queueIndex: Int = 0
    public var isPresentingPlayer = false

    public var isPlaying = false
    public var isBuffering = false
    public var bufferingProgress: Float = 0
    public var currentTimeSeconds: Double = 0
    public var durationSeconds: Double = 0
    public var isSeekable = false
    public var playbackError: String?
    public var statusToast: String?

    // Speed, tracks, dual subtitles
    public var playbackRate: Float = 1.0
    public var audioTracks: [TrackDescriptor] = []
    public var videoTracks: [TrackDescriptor] = []
    public var subtitleTracks: [TrackDescriptor] = []
    /// Ordered selection for Dual Subtitles (index 0 = Primary [1], index 1 = Secondary [2]).
    public var selectedSubtitleOrder: [String] = []
    public var selectedSubtitleIDs: Set<String> = []
    public var subtitleDelayMs: Int = 0
    public var audioDelayMs: Int = 0
    public var subtitleScale: Float = 1.0
    public var subtitleEncoding: SubtitleTextEncoding = .auto
    public var detectedSubtitleEncoding: SubtitleTextEncoding = .utf8
    public var subtitleCues: [SubtitleCue] = []
    public var currentSubtitleCueIndex: Int?
    public var activeSubtitleSourceURL: URL?
    private var suppressVLCTextTracks = false

    // A-B Loop
    public var abLoopASeconds: Double?
    public var abLoopBSeconds: Double?
    public var isABLoopActive = false
    public var lastErrorResumeSeconds: Double = 0

    // Video transform & adjustments
    public var aspectPreset: VideoAspectPreset = .auto
    public var isFlippedHorizontal = false
    public var isFlippedVertical = false
    public var rotationDegrees: Int = 0
    public var pinchZoomScale: CGFloat = 1.0
    public var panOffset: CGSize = .zero

    public var colorEnabled = false
    public var activeColorPreset: ColorPreset? = .original
    public var brightness: Float = 1.0
    public var contrast: Float = 1.0
    public var saturation: Float = 1.0
    public var hue: Float = 0.0
    public var gamma: Float = 1.0

    // 10-band EQ
    public var eqEnabled = false
    public var eqPresetIndex: Int = -1
    public var eqPreamp: Float = 0.0
    public var eqBands: [Float] = Array(repeating: 0.0, count: 10)
    public let eqFrequencies: [String] = ["60", "170", "310", "600", "1k", "3k", "6k", "12k", "14k", "16k"]
    public private(set) var eqPresetNames: [String] = []

    // Recording & Sleep Timer
    public var isRecording = false
    public var sleepTimerOption: SleepTimerOption = .off
    public var sleepTimerRemainingSeconds: Int = 0
    public var volumeLevel: Float = 0.8
    public var softwareAudioBoostPercent: Int = 100 // 100...200% VLC gain boost
    public var isMuted = false
    public var screenBrightnessLevel: CGFloat = 0.75
    public var extraDimOpacity: CGFloat = 0.0

    // Live media telemetry
    public var videoWidth: Int = 0
    public var videoHeight: Int = 0
    public var videoCodecName: String = "-"
    public var audioCodecName: String = "-"
    public var streamBitrateKbps: Double = 0
    public var lostFramesCount: Int = 0
    public var isPiPPossible = false

    private var vlcPlayer: VLCMediaPlayer?
    private var vlcEqualizer: VLCAudioEqualizer?
    private var avPlayer: AVPlayer?
    private var avTimeObserver: Any?
    private var avEndObserver: NSObjectProtocol?
    private var pipController: AVPictureInPictureController?
    private var sleepTimer: Timer?
    private var toastClearTask: Task<Void, Never>?
    private var lastSavedAt: Date = .distantPast
    private var lastNowPlayingUpdate: Date = .distantPast
    private var previousRateBeforeBoost: Float?
    private var resumeSeekTask: Task<Void, Never>?
    private var activePlaybackSessionID: UUID = UUID()

    public override init() {
        super.init()
        configureAudioSession()
        configureRemoteCommands()
        vlcCanvasView.onBoundsChanged = { [weak self] _ in
            guard let self else { return }
            if self.aspectPreset == .fill || self.aspectPreset == .stretch {
                self.applyAspectAndFit()
            }
        }
    }

    private func loadEQPresetsIfNeeded() {
        if eqPresetNames.isEmpty {
            eqPresetNames = VLCAudioEqualizer.presets.map { $0.name }
        }
    }

    // MARK: - Playback Lifecycle

    public func play(item: MediaItem, queue newQueue: [MediaItem]? = nil, startAt resumeSeconds: Double? = nil) {
        resumeSeekTask?.cancel()
        resumeSeekTask = nil
        activePlaybackSessionID = UUID()
        if let newQueue, !newQueue.isEmpty {
            queue = newQueue
            queueIndex = newQueue.firstIndex(where: { $0.id == item.id }) ?? 0
        } else if !queue.contains(where: { $0.id == item.id }) {
            queue = [item]
            queueIndex = 0
        } else if let idx = queue.firstIndex(where: { $0.id == item.id }) {
            queueIndex = idx
        }

        let targetResume: Double?
        if let resumeSeconds {
            targetResume = resumeSeconds
        } else if AppDataStore.shared.settings.rememberPlaybackPosition,
                  let saved = AppDataStore.shared.progressByID[item.id],
                  saved.positionSeconds > 2,
                  saved.fraction < 0.95 {
            targetResume = saved.positionSeconds
        } else {
            targetResume = nil
        }

        currentItem = item
        playbackError = nil
        isPresentingPlayer = true
        resetPerMediaControls()
        AppDataStore.shared.recordRecentURL(item)

        let preferredRate = AppDataStore.shared.settings.defaultPlaybackRate
        playbackRate = preferredRate

        if activeEngine == .nativeAV && !item.isNativeAVCompatible {
            activeEngine = .vlc
        }

        switch activeEngine {
        case .vlc:
            startVLC(item: item, resumeSeconds: targetResume)
        case .nativeAV:
            startAV(item: item, resumeSeconds: targetResume)
        }
        updateNowPlayingInfo()
    }

    public func switchEngine(to engine: PlaybackEngineKind) {
        guard let item = currentItem, engine != activeEngine else { return }
        if engine == .nativeAV && !item.isNativeAVCompatible {
            showToast(String(localized: "player.engine.av_unsupported"))
            return
        }
        let savedPosition = currentTimeSeconds
        activeEngine = engine
        stopEnginesOnly()
        switch engine {
        case .vlc:
            startVLC(item: item, resumeSeconds: savedPosition > 1 ? savedPosition : nil)
        case .nativeAV:
            startAV(item: item, resumeSeconds: savedPosition > 1 ? savedPosition : nil)
        }
        showToast(engine.displayName)
    }

    public func togglePlayPause() {
        switch activeEngine {
        case .vlc:
            guard let p = vlcPlayer else { return }
            if p.isPlaying {
                p.pause()
                isPlaying = false
                saveCurrentProgress()
            } else {
                p.play()
                isPlaying = true
            }
        case .nativeAV:
            guard let p = avPlayer else { return }
            if p.rate > 0.01 {
                p.pause()
                isPlaying = false
                saveCurrentProgress()
            } else {
                p.play()
                p.rate = playbackRate
                isPlaying = true
            }
        }
        updateNowPlayingInfo()
    }

    public func pauseIfPlaying() {
        guard isPlaying else { return }
        switch activeEngine {
        case .vlc: vlcPlayer?.pause()
        case .nativeAV: avPlayer?.pause()
        }
        isPlaying = false
        saveCurrentProgress()
        updateNowPlayingInfo()
    }

    /// Minimizes the full-screen player into the live MiniPlayerBar WITHOUT stopping playback!
    public func minimizeToMiniPlayer() {
        saveCurrentProgress()
        isPresentingPlayer = false
    }

    public func stopAndDismiss() {
        resumeSeekTask?.cancel()
        resumeSeekTask = nil
        activePlaybackSessionID = UUID()
        saveCurrentProgress()
        stopEnginesOnly()
        cancelSleepTimer()
        isPresentingPlayer = false
        isPlaying = false
        isBuffering = false
        isRecording = false
    }

    public func stopCompletely() {
        stopAndDismiss()
        currentItem = nil
        currentTimeSeconds = 0
        durationSeconds = 0
        audioTracks = []
        videoTracks = []
        subtitleTracks = []
        selectedSubtitleIDs = []
    }

    private func stopEnginesOnly() {
        resumeSeekTask?.cancel()
        resumeSeekTask = nil
        if let p = vlcPlayer {
            if isRecording { p.stopRecording() }
            p.stop()
        }
        if let obs = avTimeObserver, let avPlayer {
            avPlayer.removeTimeObserver(obs)
        }
        avTimeObserver = nil
        if let endObs = avEndObserver {
            NotificationCenter.default.removeObserver(endObs)
            avEndObserver = nil
        }
        avPlayer?.pause()
        avPlayer = nil
        pipController = nil
        isPiPPossible = false
    }

    private func ensureVLCPlayer() -> VLCMediaPlayer {
        loadEQPresetsIfNeeded()
        if let existing = vlcPlayer {
            existing.drawable = vlcCanvasView
            existing.delegate = self
            existing.timeChangeUpdateInterval = 0.25
            return existing
        }
        let player = VLCMediaPlayer()
        player.drawable = vlcCanvasView
        player.delegate = self
        player.timeChangeUpdateInterval = 0.25
        vlcPlayer = player
        return player
    }

    private func startVLC(item: MediaItem, resumeSeconds: Double?) {
        avContainerView.playerLayer.player = nil
        guard let url = item.url else {
            playbackError = String(localized: "network.error.invalid_url")
            return
        }
        let player = ensureVLCPlayer()
        var effectiveURL = url
        if (item.sourceKind == .smb || item.sourceKind == .ftp || item.sourceKind == .sftp),
           let host = effectiveURL.host,
           !NetworkBrowserService.isIPv4Address(host) {
            let serverName = item.serverCredentialID.flatMap { credID in
                AppDataStore.shared.servers.first(where: { $0.id == credID })?.name
            }
            if let ipv4 = NetworkBrowserService.shared.cachedIPv4(for: host, serverName: serverName) {
                effectiveURL = NetworkBrowserService.replacingHost(in: effectiveURL, with: ipv4)
            }
        }
        if let credID = item.serverCredentialID,
           let server = AppDataStore.shared.servers.first(where: { $0.id == credID }) {
            let pwd = KeychainCredentialStore.shared.readSecret(forKey: "server:\(server.id)")
            let (domain, pureUser) = NetworkBrowserService.parseCredentialDomain(server.username)
            NetworkBrowserService.shared.prepareCredentials(username: pureUser, password: pwd)
            effectiveURL = NetworkBrowserService.urlWithCredentials(
                url: url,
                username: pureUser,
                password: pwd,
                sourceKind: server.protocolKind.sourceKind
            )
            _ = domain
        }
        guard let media = VLCMedia(url: effectiveURL) else {
            playbackError = String(localized: "network.error.invalid_url")
            return
        }

        let settings = AppDataStore.shared.settings
        media.addOption(":network-caching=\(settings.networkCachingMs)")
        media.addOption(":file-caching=600")
        media.addOption(":live-caching=\(settings.networkCachingMs)")
        // Disable VLCKit 4.0's internal VLCVideoUIView tap recognizer so tapping video never pauses playback.
        media.addOption(":no-mouse-events")
        if !settings.hardwareDecoding {
            media.addOption(":codec=avcodec,all")
        }
        // Always suppress VLC's duplicate auto-detected SRT when we render crisp native SwiftUI CJK cues.
        var hasNativeParsedSRT = false
        if settings.autoLoadMatchingSubtitle {
            for (idx, subPath) in item.subtitlePaths.enumerated() {
                let rawURL = URL(fileURLWithPath: subPath)
                let ext = rawURL.pathExtension.lowercased()
                if idx == 0 && (ext == "srt" || ext == "vtt") {
                    loadSubtitleCues(from: rawURL)
                    if !subtitleCues.isEmpty {
                        hasNativeParsedSRT = true
                        media.addOption(":no-sub-autodetect-file")
                    }
                }
            }
        }
        self.suppressVLCTextTracks = hasNativeParsedSRT
        if let ua = item.customUserAgent, !ua.isEmpty {
            media.addOption(":http-user-agent=\(ua)")
        }
        if let ref = item.customReferer, !ref.isEmpty {
            media.addOption(":http-referrer=\(ref)")
        }
        if let authKey = item.customAuthKeychainID,
           let cookieVal = KeychainCredentialStore.shared.readSecret(forKey: "cookie:\(authKey)"),
           !cookieVal.isEmpty {
            media.addOption(":http-cookies=\(cookieVal)")
        }
        if let credID = item.serverCredentialID,
           let server = AppDataStore.shared.servers.first(where: { $0.id == credID }) {
            let pwd = KeychainCredentialStore.shared.readSecret(forKey: "server:\(server.id)")
            let (domain, pureUser) = NetworkBrowserService.parseCredentialDomain(server.username)
            switch server.protocolKind {
            case .smb:
                if let domain { media.addOption(":smb-domain=\(domain)") }
                if !pureUser.isEmpty { media.addOption(":smb-user=\(pureUser)") }
                if let pwd, !pwd.isEmpty { media.addOption(":smb-pwd=\(pwd)") }
            case .ftp:
                if !pureUser.isEmpty { media.addOption(":ftp-user=\(pureUser)") }
                if let pwd, !pwd.isEmpty { media.addOption(":ftp-pwd=\(pwd)") }
            case .sftp:
                if !pureUser.isEmpty { media.addOption(":sftp-user=\(pureUser)") }
                if let pwd, !pwd.isEmpty { media.addOption(":sftp-pwd=\(pwd)") }
            case .webdav, .webdavs, .http:
                if !pureUser.isEmpty { media.addOption(":http-user=\(pureUser)") }
                if let pwd, !pwd.isEmpty { media.addOption(":http-pwd=\(pwd)") }
            }
        }

        if settings.autoLoadMatchingSubtitle {
            for (idx, subPath) in item.subtitlePaths.enumerated() {
                let rawURL = URL(fileURLWithPath: subPath)
                let ext = rawURL.pathExtension.lowercased()
                // Only pass ASS/SSA/SUB (or unparsed files) to libVLC so CJK SRT/VTT renders cleanly via SwiftUI.
                if !hasNativeParsedSRT || (ext != "srt" && ext != "vtt") {
                    let preparedURL = SubtitleCueParser.writeUTF8TempCopy(from: rawURL, preferred: subtitleEncoding) ?? rawURL
                    let slave = VLCMediaSlave(url: preparedURL, type: .subtitle, priority: 4)
                    media.addSlave(slave)
                }
                if idx == 0 && !hasNativeParsedSRT {
                    loadSubtitleCues(from: rawURL)
                }
            }
        }

        player.media = media
        player.rate = playbackRate
        let effectiveSubScale = min(1.8, max(0.55, settings.preferredSubtitleScale == 1.0 ? 0.72 : settings.preferredSubtitleScale))
        player.currentSubTitleFontScale = effectiveSubScale
        subtitleScale = effectiveSubScale
        player.audio?.isMuted = isMuted
        player.audio?.volume = Int32(softwareAudioBoostPercent)
        screenBrightnessLevel = SystemMediaControlBridge.shared.currentScreenBrightness()
        volumeLevel = SystemMediaControlBridge.shared.currentSystemVolume()
        applyAspectAndFit()
        applyColorFilter()
        applyEqualizer()

        isBuffering = true
        player.play()

        if let resumeSeconds, resumeSeconds > 1 {
            let sessionID = activePlaybackSessionID
            resumeSeekTask?.cancel()
            resumeSeekTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled, let self, self.activePlaybackSessionID == sessionID else { return }
                self.seek(toSeconds: resumeSeconds)
            }
        }
    }

    private func startAV(item: MediaItem, resumeSeconds: Double?) {
        vlcPlayer?.stop()
        guard let url = item.url else {
            playbackError = String(localized: "network.error.invalid_url")
            return
        }
        let asset: AVURLAsset
        if item.customUserAgent != nil || item.customReferer != nil {
            var headers: [String: String] = [:]
            if let ua = item.customUserAgent, !ua.isEmpty { headers["User-Agent"] = ua }
            if let ref = item.customReferer, !ref.isEmpty { headers["Referer"] = ref }
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        } else {
            asset = AVURLAsset(url: url)
        }
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        player.volume = isMuted ? 0 : volumeLevel
        avPlayer = player
        avContainerView.playerLayer.player = player
        avContainerView.playerLayer.videoGravity = (aspectPreset == .fill) ? .resizeAspectFill : .resizeAspect

        if AVPictureInPictureController.isPictureInPictureSupported() {
            pipController = AVPictureInPictureController(playerLayer: avContainerView.playerLayer)
            isPiPPossible = true
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        avTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.activeEngine == .nativeAV else { return }
                let secs = time.seconds
                if secs.isFinite { self.currentTimeSeconds = secs }
                if let dur = self.avPlayer?.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    self.durationSeconds = dur
                    self.isSeekable = true
                }
                self.isPlaying = (self.avPlayer?.rate ?? 0) > 0.01
                self.isBuffering = (self.avPlayer?.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                self.checkABLoopFallback()
                self.throttledProgressSave()
                self.refreshAVVideoSize()
            }
        }

        avEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleItemFinished()
            }
        }

        if let resumeSeconds, resumeSeconds > 1 {
            player.seek(to: CMTime(seconds: resumeSeconds, preferredTimescale: 600))
        }
        player.play()
        player.rate = playbackRate
        isPlaying = true
        isSeekable = !item.isLiveStream
    }

    public func togglePiP() {
        guard activeEngine == .nativeAV, let pip = pipController else {
            if let item = currentItem, item.isNativeAVCompatible {
                switchEngine(to: .nativeAV)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    self?.pipController?.startPictureInPicture()
                }
            } else {
                showToast(String(localized: "player.engine.av_unsupported"))
            }
            return
        }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }

    // MARK: - Seeking, Speed, Steps, Queue

    public func seek(toSeconds seconds: Double) {
        let target = max(0, durationSeconds > 0 ? min(durationSeconds, seconds) : seconds)
        switch activeEngine {
        case .vlc:
            guard let p = vlcPlayer else { return }
            p.time = VLCTime(int: Int32(target * 1000))
            currentTimeSeconds = target
        case .nativeAV:
            avPlayer?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            currentTimeSeconds = target
        }
        updateNowPlayingInfo()
    }

    public func jump(by deltaSeconds: Double) {
        let step = deltaSeconds
        seek(toSeconds: currentTimeSeconds + step)
        let label = step >= 0 ? "+\(Int(step))s" : "\(Int(step))s"
        showToast(label)
    }

    public func stepFrame(forward: Bool) {
        guard activeEngine == .vlc, let p = vlcPlayer else { return }
        if forward {
            p.gotoNextFrame()
            showToast(String(localized: "player.frame_next"))
        } else {
            p.gotoPreviousFrame()
            showToast(String(localized: "player.frame_prev"))
        }
    }

    public func setRate(_ rate: Float) {
        let clamped = max(0.25, min(4.0, (rate * 20).rounded() / 20))
        playbackRate = clamped
        switch activeEngine {
        case .vlc: vlcPlayer?.rate = clamped
        case .nativeAV:
            if isPlaying { avPlayer?.rate = clamped }
        }
        showToast(String(format: "%.2gx", clamped))
        updateNowPlayingInfo()
    }

    public func beginTemporarySpeedBoost() {
        guard previousRateBeforeBoost == nil else { return }
        previousRateBeforeBoost = playbackRate
        setRate(2.0)
    }

    public func endTemporarySpeedBoost() {
        guard let restore = previousRateBeforeBoost else { return }
        previousRateBeforeBoost = nil
        setRate(restore)
    }

    public func playNext() {
        guard queue.count > 1 else { return }
        queueIndex = (queueIndex + 1) % queue.count
        play(item: queue[queueIndex], queue: queue, startAt: 0)
    }

    public func playPrevious() {
        guard queue.count > 1 else { return }
        if currentTimeSeconds > 4 {
            seek(toSeconds: 0)
            return
        }
        queueIndex = (queueIndex - 1 + queue.count) % queue.count
        play(item: queue[queueIndex], queue: queue, startAt: 0)
    }

    public func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
        if queueIndex >= queue.count { queueIndex = max(0, queue.count - 1) }
    }

    public func appendToQueue(_ item: MediaItem) {
        if !queue.contains(where: { $0.id == item.id }) {
            queue.append(item)
        }
        showToast(String(localized: "queue.added"))
    }

    // MARK: - Audio & Dual Subtitles

    public func refreshTracks() {
        guard activeEngine == .vlc, let p = vlcPlayer else { return }
        audioTracks = p.audioTracks.enumerated().map { idx, t in
            var extra = ""
            if let a = t.audio, a.channelsNumber > 0 {
                extra = "\(a.channelsNumber)ch"
            }
            return TrackDescriptor(id: t.trackId, index: idx, name: t.trackName, codec: t.codecName(), isSelected: t.isSelected, extraInfo: extra)
        }
        videoTracks = p.videoTracks.enumerated().map { idx, t in
            var extra = ""
            if let v = t.video, v.width > 0 {
                extra = "\(v.width)×\(v.height)"
                videoWidth = Int(v.width)
                videoHeight = Int(v.height)
                videoCodecName = t.codecName()
            }
            return TrackDescriptor(id: t.trackId, index: idx, name: t.trackName, codec: t.codecName(), isSelected: t.isSelected, extraInfo: extra)
        }
        if let firstAudio = audioTracks.first(where: { $0.isSelected }) ?? audioTracks.first {
            audioCodecName = firstAudio.codec
        }
        subtitleTracks = p.textTracks.enumerated().map { idx, t in
            TrackDescriptor(id: t.trackId, index: idx, name: t.trackName, codec: t.codecName(), isSelected: t.isSelected, extraInfo: "")
        }
        let currentlySelected = Set(subtitleTracks.filter { $0.isSelected }.map { $0.id })
        selectedSubtitleOrder = selectedSubtitleOrder.filter { currentlySelected.contains($0) }
        for id in currentlySelected where !selectedSubtitleOrder.contains(id) {
            selectedSubtitleOrder.append(id)
        }
        selectedSubtitleIDs = currentlySelected
    }

    public func subtitleOrderBadge(for trackID: String) -> Int? {
        guard let idx = selectedSubtitleOrder.firstIndex(of: trackID) else { return nil }
        return idx + 1
    }

    public func selectAudioTrack(_ track: TrackDescriptor) {
        guard activeEngine == .vlc, let p = vlcPlayer else { return }
        p.selectTrack(at: track.index, type: .audio)
        refreshTracks()
        showToast(track.name)
    }

    /// Supports up to 2 simultaneous subtitle tracks (Dual Subtitles with [1]/[2] priority badges).
    public var activeSubtitleCueText: String? {
        guard let idx = currentSubtitleCueIndex, subtitleCues.indices.contains(idx) else { return nil }
        return subtitleCues[idx].text
    }

    public func toggleSubtitleTrack(_ track: TrackDescriptor) {
        guard activeEngine == .vlc, let p = vlcPlayer else { return }
        var order = selectedSubtitleOrder
        if let existingIdx = order.firstIndex(of: track.id) {
            order.remove(at: existingIdx)
        } else {
            if order.count >= 2 {
                order.removeFirst()
            }
            order.append(track.id)
        }
        selectedSubtitleOrder = order
        selectedSubtitleIDs = Set(order)
        if order.isEmpty {
            p.deselectAllTextTracks()
        } else {
            let matching = p.textTracks.filter { selectedSubtitleIDs.contains($0.trackId) }
            p.selectTextTracks(matching)
        }
        refreshTracks()
    }

    public func disableAllSubtitles() {
        selectedSubtitleOrder.removeAll()
        selectedSubtitleIDs.removeAll()
        vlcPlayer?.deselectAllTextTracks()
        refreshTracks()
    }

    public func loadSubtitleCues(from url: URL) {
        activeSubtitleSourceURL = url
        let (cues, detected) = SubtitleCueParser.loadCues(from: url, preferred: subtitleEncoding)
        subtitleCues = cues
        detectedSubtitleEncoding = detected
        currentSubtitleCueIndex = SubtitleCueParser.activeCueIndex(in: cues, at: currentTimeSeconds)
    }

    public func changeSubtitleEncoding(_ encoding: SubtitleTextEncoding) {
        subtitleEncoding = encoding
        guard let src = activeSubtitleSourceURL else { return }
        loadSubtitleCues(from: src)
        let ext = src.pathExtension.lowercased()
        if subtitleCues.isEmpty || (ext != "srt" && ext != "vtt") {
            if activeEngine == .vlc, let p = vlcPlayer {
                let prepared = SubtitleCueParser.writeUTF8TempCopy(from: src, preferred: encoding) ?? src
                p.addPlaybackSlave(prepared, type: .subtitle, enforce: true)
            }
        }
        showToast(encoding.displayName)
    }

    public func jumpToPreviousSubtitleCue() {
        guard !subtitleCues.isEmpty else { return }
        let idx = currentSubtitleCueIndex ?? SubtitleCueParser.activeCueIndex(in: subtitleCues, at: currentTimeSeconds) ?? 0
        let target = max(0, idx - 1)
        seek(toSeconds: subtitleCues[target].startSeconds)
        currentSubtitleCueIndex = target
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func replayCurrentSubtitleCue() {
        guard !subtitleCues.isEmpty else { return }
        let idx = currentSubtitleCueIndex ?? SubtitleCueParser.activeCueIndex(in: subtitleCues, at: currentTimeSeconds) ?? 0
        guard subtitleCues.indices.contains(idx) else { return }
        seek(toSeconds: subtitleCues[idx].startSeconds)
        currentSubtitleCueIndex = idx
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func jumpToNextSubtitleCue() {
        guard !subtitleCues.isEmpty else { return }
        let idx = currentSubtitleCueIndex ?? SubtitleCueParser.activeCueIndex(in: subtitleCues, at: currentTimeSeconds) ?? -1
        let target = min(subtitleCues.count - 1, idx + 1)
        seek(toSeconds: subtitleCues[target].startSeconds)
        currentSubtitleCueIndex = target
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func loadExternalSubtitle(from url: URL) {
        guard activeEngine == .vlc, let p = vlcPlayer else {
            showToast(String(localized: "player.engine.vlc_sub_only"))
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let savedURL: URL
        if url.isFileURL {
            let docs = LocalLibraryService.shared.documentsURL
            let dest = LocalLibraryService.shared.uniqueDestinationURL(for: url.lastPathComponent, in: docs)
            try? FileManager.default.copyItem(at: url, to: dest)
            savedURL = dest
            loadSubtitleCues(from: dest)
        } else {
            savedURL = url
        }
        let preparedURL = savedURL.isFileURL
            ? (SubtitleCueParser.writeUTF8TempCopy(from: savedURL, preferred: subtitleEncoding) ?? savedURL)
            : savedURL
        p.addPlaybackSlave(preparedURL, type: .subtitle, enforce: true)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.refreshTracks()
        }
        showToast(String(localized: "subtitle.loaded"))
    }

    public func setSubtitleDelay(ms: Int) {
        subtitleDelayMs = max(-10000, min(10000, ms))
        // VLC subtitle delay is in microseconds
        vlcPlayer?.currentVideoSubTitleDelay = subtitleDelayMs * 1000
    }

    public func setAudioDelay(ms: Int) {
        audioDelayMs = max(-10000, min(10000, ms))
        vlcPlayer?.currentAudioPlaybackDelay = audioDelayMs * 1000
    }

    public func setSubtitleScale(_ scale: Float) {
        let clamped = max(0.5, min(2.5, scale))
        subtitleScale = clamped
        vlcPlayer?.currentSubTitleFontScale = clamped
    }

    // MARK: - A-B Loop

    public func markABLoopA() {
        abLoopASeconds = currentTimeSeconds
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let b = abLoopBSeconds, b <= currentTimeSeconds {
            abLoopBSeconds = nil
            isABLoopActive = false
            vlcPlayer?.resetABLoop()
        }
        showToast("A: \(TimeFormatter.string(from: currentTimeSeconds))")
    }

    public func markABLoopB() {
        guard let a = abLoopASeconds else {
            abLoopASeconds = max(0, currentTimeSeconds - 5)
            markABLoopB()
            return
        }
        guard currentTimeSeconds > a + 0.3 else {
            showToast(String(localized: "ab.invalid_range"))
            return
        }
        abLoopBSeconds = currentTimeSeconds
        isABLoopActive = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if activeEngine == .vlc, let p = vlcPlayer {
            p.setABLoopFrom(VLCTime(int: Int32(a * 1000)), to: VLCTime(int: Int32(currentTimeSeconds * 1000)))
        }
        showToast("A-B: \(TimeFormatter.string(from: a))–\(TimeFormatter.string(from: currentTimeSeconds))")
    }

    public func clearABLoop() {
        abLoopASeconds = nil
        abLoopBSeconds = nil
        isABLoopActive = false
        vlcPlayer?.resetABLoop()
        showToast(String(localized: "ab.cleared"))
    }

    private func checkABLoopFallback() {
        guard isABLoopActive, activeEngine == .nativeAV, let a = abLoopASeconds, let b = abLoopBSeconds else { return }
        if currentTimeSeconds >= b {
            seek(toSeconds: a)
        }
    }

    // MARK: - Aspect, Transform, Color & EQ

    public func cycleFullscreenFillMode() {
        switch aspectPreset {
        case .auto:
            aspectPreset = .fill
        case .fill:
            aspectPreset = .stretch
        case .stretch:
            aspectPreset = .auto
        case .fit16x9, .fit4x3, .fit21x9, .fit1x1:
            aspectPreset = .fill
        }
        applyAspectAndFit()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(aspectPreset.displayTitle)
    }

    public func applyAspectAndFit() {
        if activeEngine == .nativeAV {
            switch aspectPreset {
            case .fill:
                avContainerView.playerLayer.videoGravity = .resizeAspectFill
            case .stretch:
                avContainerView.playerLayer.videoGravity = .resize
            default:
                avContainerView.playerLayer.videoGravity = .resizeAspect
            }
        }
        guard let p = vlcPlayer else { return }
        p.setCropRatioWithNumerator(0, denominator: 0)
        switch aspectPreset {
        case .auto:
            p.videoAspectRatio = nil
            p.scaleFactor = 0
            p.videoFitMode = .smaller
        case .fit16x9:
            p.videoAspectRatio = "16:9"
            p.scaleFactor = 0
            p.videoFitMode = .smaller
        case .fit4x3:
            p.videoAspectRatio = "4:3"
            p.scaleFactor = 0
            p.videoFitMode = .smaller
        case .fit21x9:
            p.videoAspectRatio = "21:9"
            p.scaleFactor = 0
            p.videoFitMode = .smaller
        case .fit1x1:
            p.videoAspectRatio = "1:1"
            p.scaleFactor = 0
            p.videoFitMode = .smaller
        case .fill:
            p.videoAspectRatio = nil
            p.scaleFactor = 0
            p.videoFitMode = .larger
        case .stretch:
            p.scaleFactor = 0
            let w = Int(vlcCanvasView.bounds.width.rounded())
            let h = Int(vlcCanvasView.bounds.height.rounded())
            if w > 0 && h > 0 {
                p.videoAspectRatio = "\(w):\(h)"
                p.videoFitMode = .smaller
            } else {
                p.videoAspectRatio = nil
                p.videoFitMode = .larger
            }
        }
    }

    public func currentCanvasTransform() -> CGAffineTransform {
        var t = CGAffineTransform.identity
        t = t.translatedBy(x: panOffset.width, y: panOffset.height)
        t = t.scaledBy(x: pinchZoomScale * (isFlippedHorizontal ? -1 : 1), y: pinchZoomScale * (isFlippedVertical ? -1 : 1))
        if rotationDegrees != 0 {
            t = t.rotated(by: CGFloat(rotationDegrees) * .pi / 180)
        }
        return t
    }

    public func applyCanvasTransform() {
        let t = currentCanvasTransform()
        UIView.animate(withDuration: 0.12) {
            self.vlcCanvasView.transform = t
            self.avContainerView.transform = t
        }
    }

    public func resetVideoTransform() {
        isFlippedHorizontal = false
        isFlippedVertical = false
        rotationDegrees = 0
        pinchZoomScale = 1.0
        panOffset = .zero
        aspectPreset = .auto
        applyAspectAndFit()
        applyCanvasTransform()
    }

    public func rotate90() {
        rotationDegrees = (rotationDegrees + 90) % 360
        applyCanvasTransform()
    }

    public func applyColorPreset(_ preset: ColorPreset) {
        activeColorPreset = preset
        let v = preset.values
        brightness = v.brightness
        contrast = v.contrast
        saturation = v.saturation
        hue = v.hue
        gamma = v.gamma
        colorEnabled = (preset != .original)
        applyColorFilter()
    }

    public func applyColorFilter() {
        guard let p = vlcPlayer else { return }
        let filter = p.adjustFilter
        filter.isEnabled = colorEnabled
        if colorEnabled {
            filter.brightness.value = NSNumber(value: brightness)
            filter.contrast.value = NSNumber(value: contrast)
            filter.saturation.value = NSNumber(value: saturation)
            filter.hue.value = NSNumber(value: hue)
            filter.gamma.value = NSNumber(value: gamma)
        }
    }

    public func selectEQPreset(index: Int) {
        eqPresetIndex = index
        if index < 0 {
            eqEnabled = false
            vlcEqualizer = nil
            vlcPlayer?.equalizer = nil
            return
        }
        let presets = VLCAudioEqualizer.presets
        guard presets.indices.contains(index) else { return }
        let eq = VLCAudioEqualizer(preset: presets[index])
        vlcEqualizer = eq
        eqPreamp = eq.preAmplification
        eqBands = eq.bands.prefix(10).map { $0.amplification }
        if eqBands.count < 10 {
            eqBands.append(contentsOf: Array(repeating: 0, count: 10 - eqBands.count))
        }
        eqEnabled = true
        vlcPlayer?.equalizer = eq
    }

    public func updateEQBand(index: Int, value: Float) {
        guard eqBands.indices.contains(index) else { return }
        eqBands[index] = value
        eqEnabled = true
        applyEqualizer()
    }

    public func applyEqualizer() {
        guard let p = vlcPlayer else { return }
        if !eqEnabled {
            p.equalizer = nil
            return
        }
        let eq = vlcEqualizer ?? VLCAudioEqualizer()
        eq.preAmplification = eqPreamp
        for (idx, band) in eq.bands.prefix(10).enumerated() {
            band.amplification = eqBands[idx]
        }
        vlcEqualizer = eq
        p.equalizer = eq
    }

    public func setVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        volumeLevel = clamped
        isMuted = clamped <= 0.001
        SystemMediaControlBridge.shared.setSystemVolume(clamped)
        vlcPlayer?.audio?.isMuted = isMuted
        avPlayer?.volume = isMuted ? 0 : 1.0
    }

    public func setSoftwareAudioBoost(percent: Int) {
        let clamped = max(100, min(200, percent))
        softwareAudioBoostPercent = clamped
        vlcPlayer?.audio?.volume = Int32(clamped)
    }

    public func setBrightnessGesture(_ value: CGFloat) {
        let clamped = max(-0.5, min(1.0, value))
        screenBrightnessLevel = clamped
        extraDimOpacity = SystemMediaControlBridge.shared.applyBrightness(clamped)
    }

    public func toggleMute() {
        isMuted.toggle()
        vlcPlayer?.audio?.isMuted = isMuted
        avPlayer?.volume = isMuted ? 0 : 1.0
        showToast(isMuted ? String(localized: "player.muted") : String(localized: "player.unmuted"))
    }

    // MARK: - Snapshot & Recording

    public func takeSnapshot() {
        guard activeEngine == .vlc, let p = vlcPlayer else {
            showToast(String(localized: "player.snapshot.vlc_only"))
            return
        }
        let docs = LocalLibraryService.shared.documentsURL
        let snapDir = docs.appendingPathComponent("Snapshots", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: snapDir, withIntermediateDirectories: true)
        } catch {
            showToast(error.localizedDescription)
            return
        }
        let filename = "DuoPlayer-\(Int(Date().timeIntervalSince1970)).png"
        let path = snapDir.appendingPathComponent(filename).path
        p.saveVideoSnapshot(at: path, withWidth: 0, andHeight: 0)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // Wait briefly for VLC to flush the PNG, then copy to Photos if authorized.
        Task { @MainActor [weak self] in
            var savedImage: UIImage?
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(150))
                if let img = UIImage(contentsOfFile: path) {
                    savedImage = img
                    break
                }
            }
            guard let img = savedImage else {
                self?.showToast(String(localized: "player.snapshot.saved"))
                return
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            if status == .authorized || status == .limited {
                try? await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }
                self?.showToast(String(localized: "player.snapshot.saved_photos"))
            } else {
                self?.showToast(String(localized: "player.snapshot.saved"))
            }
        }
    }

    public func toggleRecording() {
        guard activeEngine == .vlc, let p = vlcPlayer else {
            showToast(String(localized: "player.record.vlc_only"))
            return
        }
        if isRecording {
            p.stopRecording()
            isRecording = false
            showToast(String(localized: "player.record.stopped"))
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                LocalLibraryService.shared.refresh()
            }
        } else {
            let docs = LocalLibraryService.shared.documentsURL
            p.startRecording(atPath: docs.path)
            isRecording = true
            showToast(String(localized: "player.record.started"))
        }
    }

    // MARK: - Sleep Timer

    public func setSleepTimer(_ option: SleepTimerOption) {
        cancelSleepTimer()
        sleepTimerOption = option
        if option == .off || option == .endOfItem { return }
        sleepTimerRemainingSeconds = option.rawValue * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.sleepTimerRemainingSeconds > 1 {
                    self.sleepTimerRemainingSeconds -= 1
                } else {
                    self.cancelSleepTimer()
                    self.pauseIfPlaying()
                    self.showToast(String(localized: "sleep.triggered"))
                }
            }
        }
    }

    public func cancelSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerRemainingSeconds = 0
        sleepTimerOption = .off
    }

    // MARK: - Helpers & Lifecycle

    public func handleSceneEnteredBackground() {
        saveCurrentProgress()
        // Zero background CPU if background audio is disabled or nothing is playing.
        if !AppDataStore.shared.settings.backgroundAudioEnabled && isPlaying {
            pauseIfPlaying()
        }
    }

    public func showToast(_ text: String) {
        statusToast = text
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled {
                self?.statusToast = nil
            }
        }
    }

    private func resetPerMediaControls() {
        abLoopASeconds = nil
        abLoopBSeconds = nil
        isABLoopActive = false
        lastErrorResumeSeconds = 0
        subtitleDelayMs = 0
        audioDelayMs = 0
        extraDimOpacity = 0.0
        pinchZoomScale = 1.0
        panOffset = .zero
        vlcPlayer?.resetABLoop()
        vlcPlayer?.currentVideoSubTitleDelay = 0
        vlcPlayer?.currentAudioPlaybackDelay = 0
        applyCanvasTransform()
        selectedSubtitleOrder = []
        selectedSubtitleIDs = []
        subtitleCues = []
        currentSubtitleCueIndex = nil
        activeSubtitleSourceURL = nil
        audioTracks = []
        videoTracks = []
        subtitleTracks = []
        currentTimeSeconds = 0
        durationSeconds = 0
        videoWidth = 0
        videoHeight = 0
        videoCodecName = "-"
        audioCodecName = "-"
        streamBitrateKbps = 0
        lostFramesCount = 0
        isRecording = false
    }

    private func throttledProgressSave() {
        if Date().timeIntervalSince(lastNowPlayingUpdate) >= 5.0 {
            lastNowPlayingUpdate = Date()
            updateNowPlayingInfo()
        }
        guard Date().timeIntervalSince(lastSavedAt) >= 4.0 else { return }
        saveCurrentProgress()
    }

    private func saveCurrentProgress() {
        guard let item = currentItem else { return }
        lastSavedAt = Date()
        AppDataStore.shared.updateProgress(for: item, position: currentTimeSeconds, duration: durationSeconds)
    }

    private func handleItemFinished() {
        if let item = currentItem {
            AppDataStore.shared.updateProgress(for: item, position: durationSeconds, duration: durationSeconds)
        }
        if sleepTimerOption == .endOfItem {
            sleepTimerOption = .off
            isPlaying = false
            return
        }
        if queueIndex + 1 < queue.count {
            playNext()
        } else {
            isPlaying = false
        }
    }

    private func refreshAVVideoSize() {
        guard let size = avPlayer?.currentItem?.presentationSize, size.width > 0 else { return }
        videoWidth = Int(size.width)
        videoHeight = Int(size.height)
        videoCodecName = "AVFoundation"
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pauseIfPlaying() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(toSeconds: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let item = currentItem else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyPlaybackDuration: durationSeconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTimeSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0,
        ]
    }
}

extension PlayerEngineController: VLCMediaPlayerDelegate {
    nonisolated public func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        Task { @MainActor [weak self] in
            guard let self, self.activeEngine == .vlc else { return }
            switch newState {
            case .opening:
                self.isBuffering = true
                self.playbackError = nil
            case .playing:
                self.isPlaying = true
                self.isBuffering = false
                self.isSeekable = self.vlcPlayer?.isSeekable ?? false
                self.applyAspectAndFit()
                if self.suppressVLCTextTracks {
                    self.vlcPlayer?.deselectAllTextTracks()
                }
                self.refreshTracks()
                self.updateNowPlayingInfo()
            case .paused:
                self.isPlaying = false
                self.isBuffering = false
                self.updateNowPlayingInfo()
            case .stopped:
                let nearEnd = self.durationSeconds > 2 && self.currentTimeSeconds >= self.durationSeconds - 1.2
                self.isPlaying = false
                self.isBuffering = false
                if nearEnd {
                    self.handleItemFinished()
                }
            case .error:
                self.lastErrorResumeSeconds = self.currentTimeSeconds
                self.isPlaying = false
                self.isBuffering = false
                self.playbackError = String(localized: "player.error.stream_failed")
            default:
                break
            }
        }
    }

    nonisolated public func mediaPlayerBufferingChanged(_ progress: Float) {
        Task { @MainActor [weak self] in
            guard let self, self.activeEngine == .vlc else { return }
            // VLCKit 4.0 reports buffering progress in 0.0...1.0 (not 0...100).
            let normalized = progress > 1.0 ? (progress / 100.0) : progress
            self.bufferingProgress = normalized * 100.0
            self.isBuffering = normalized < 0.995
        }
    }

    nonisolated public func mediaPlayerLengthChanged(_ length: Int64) {
        Task { @MainActor [weak self] in
            guard let self, self.activeEngine == .vlc else { return }
            if length > 0 {
                self.durationSeconds = Double(length) / 1000.0
                self.isSeekable = self.vlcPlayer?.isSeekable ?? true
            }
        }
    }

    nonisolated public func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, self.activeEngine == .vlc, let p = self.vlcPlayer else { return }
            let ms = p.time.intValue
            if ms >= 0 {
                let sec = Double(ms) / 1000.0
                if sec > self.currentTimeSeconds + 0.01 {
                    self.isBuffering = false
                }
                self.currentTimeSeconds = sec
            }
            if let lenMs = p.media?.length.intValue, lenMs > 0 {
                self.durationSeconds = Double(lenMs) / 1000.0
            }
            if self.videoWidth == 0 {
                let sz = p.videoSize
                if sz.width > 0 {
                    self.videoWidth = Int(sz.width)
                    self.videoHeight = Int(sz.height)
                }
            }
            if let stats = p.media?.statistics {
                self.streamBitrateKbps = Double(stats.inputBitrate) * 8000.0
                self.lostFramesCount = Int(stats.lostPictures)
            }
            if !self.subtitleCues.isEmpty {
                let adjustedTime = max(0, self.currentTimeSeconds - Double(self.subtitleDelayMs) / 1000.0)
                self.currentSubtitleCueIndex = SubtitleCueParser.activeCueIndex(in: self.subtitleCues, at: adjustedTime)
            }
            self.throttledProgressSave()
        }
    }

    nonisolated public func mediaPlayerTrackAdded(_ trackId: String, with trackType: VLCMedia.TrackType) {
        Task { @MainActor [weak self] in self?.refreshTracks() }
    }

    nonisolated public func mediaPlayerTrackRemoved(_ trackId: String, with trackType: VLCMedia.TrackType) {
        Task { @MainActor [weak self] in self?.refreshTracks() }
    }

    nonisolated public func mediaPlayerTrackSelected(_ trackType: VLCMedia.TrackType, selectedId: String, unselectedId: String) {
        Task { @MainActor [weak self] in self?.refreshTracks() }
    }
}

public final class VLCDrawableHostView: UIView {
    public var onBoundsChanged: ((CGSize) -> Void)?
    private var lastReportedSize: CGSize = .zero

    public override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        // Prevent VLCKit 4.0's internal VLCVideoUIView from receiving taps (click-to-pause).
        subview.isUserInteractionEnabled = false
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        // Keep VLCKit 4.0's internal rendering subview/layer pinned and centered across Duo fold/resize.
        for sub in subviews {
            sub.isUserInteractionEnabled = false
            if sub.frame != bounds {
                sub.frame = bounds
            }
            sub.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        if let sublayers = layer.sublayers {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for sl in sublayers {
                sl.frame = bounds
            }
            CATransaction.commit()
        }
        let rounded = CGSize(width: bounds.width.rounded(), height: bounds.height.rounded())
        if rounded.width > 0 && rounded.height > 0 && rounded != lastReportedSize {
            lastReportedSize = rounded
            onBoundsChanged?(bounds.size)
        }
    }
}

public final class AVPlayerLayerHostView: UIView {
    public override class var layerClass: AnyClass { AVPlayerLayer.self }
    public var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Re-parents the single persistent video canvas view seamlessly across fold/unfold/tabletop layout transitions.
public struct ReparentingVideoView: UIViewRepresentable {
    public let hostedView: UIView

    public func makeUIView(context: Context) -> ContainerView {
        let container = ContainerView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        container.attach(hostedView)
        return container
    }

    public func updateUIView(_ uiView: ContainerView, context: Context) {
        uiView.attach(hostedView)
    }

    public final class ContainerView: UIView {
        private weak var currentChild: UIView?
        private var pinnedConstraints: [NSLayoutConstraint] = []

        func attach(_ child: UIView) {
            if let previous = currentChild, previous !== child, previous.superview === self {
                NSLayoutConstraint.deactivate(pinnedConstraints)
                pinnedConstraints.removeAll()
                previous.removeFromSuperview()
            }
            if child.superview !== self {
                child.removeFromSuperview()
                child.translatesAutoresizingMaskIntoConstraints = false
                addSubview(child)
                pinnedConstraints = [
                    child.leadingAnchor.constraint(equalTo: leadingAnchor),
                    child.trailingAnchor.constraint(equalTo: trailingAnchor),
                    child.topAnchor.constraint(equalTo: topAnchor),
                    child.bottomAnchor.constraint(equalTo: bottomAnchor),
                ]
                NSLayoutConstraint.activate(pinnedConstraints)
                currentChild = child
            }
            setNeedsLayout()
            layoutIfNeeded()
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            currentChild?.setNeedsLayout()
            currentChild?.layoutIfNeeded()
        }
    }
}

public struct AirPlayRoutePicker: UIViewRepresentable {
    public var tintColor: UIColor = .white

    public init(tintColor: UIColor = .white) {
        self.tintColor = tintColor
    }

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tintColor
        v.activeTintColor = UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1)
        v.prioritizesVideoDevices = true
        return v
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
