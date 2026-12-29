import SwiftUI

@main
struct DuoPlayerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    let store = AppDataStore.shared
    #if DEBUG
    @State private var didApplyLaunchRoute = false
    #endif

    private var activeLocale: Locale {
        #if DEBUG
        if let forced = Self.launchValue(for: "--uitest-lang"), !forced.isEmpty {
            return Locale(identifier: forced)
        }
        #endif
        switch store.settings.preferredLanguage {
        case "zh-Hant": return Locale(identifier: "zh-Hant")
        case "en": return Locale(identifier: "en")
        default: return Locale.autoupdatingCurrent
        }
    }

    var body: some Scene {
        WindowGroup {
            RootNavigationView()
                .environment(\.locale, activeLocale)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        PlayerEngineController.shared.handleSceneEnteredBackground()
                        NetworkBrowserService.shared.stopDiscovery()
                        WiFiUploadServer.shared.beginBackgroundGraceIfNeeded()
                    case .active:
                        WiFiUploadServer.shared.endBackgroundGrace()
                    default:
                        break
                    }
                }
                #if DEBUG
                .onAppear {
                    guard !didApplyLaunchRoute else { return }
                    didApplyLaunchRoute = true
                    applyDebugLaunchRouteIfNeeded()
                }
                #endif
        }
    }

    #if DEBUG
    private static func launchValue(for flag: String) -> String? {
        let prefix = flag + "="
        for arg in ProcessInfo.processInfo.arguments {
            if arg.hasPrefix(prefix) {
                return String(arg.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private func applyDebugLaunchRouteIfNeeded() {
        guard let screen = Self.launchValue(for: "--uitest-screen") else { return }
        let lib = LocalLibraryService.shared
        let player = PlayerEngineController.shared
        switch screen {
        case "network":
            NotificationCenter.default.post(name: .duoPlayerDebugSelectTab, object: AppTab.network)
        case "library":
            NotificationCenter.default.post(name: .duoPlayerDebugSelectTab, object: AppTab.library)
        case "settings":
            NotificationCenter.default.post(name: .duoPlayerDebugSelectTab, object: AppTab.settings)
        case "book":
            NotificationCenter.default.post(name: .duoPlayerDebugPreviewMode, object: DuoPreviewOverride.book)
        case "player-demo":
            if let demo = lib.localItems.first ?? lib.bundledDemoItem {
                player.play(item: demo, queue: lib.localItems.isEmpty ? [demo] : lib.localItems)
            }
        case "player-drawer":
            if let demo = lib.localItems.first ?? lib.bundledDemoItem {
                player.play(item: demo, queue: lib.localItems.isEmpty ? [demo] : lib.localItems)
                NotificationCenter.default.post(name: .duoPlayerDebugOpenDrawer, object: PlayerToolTab.tracks)
            }
        case "player-eq":
            if let demo = lib.localItems.first ?? lib.bundledDemoItem {
                player.play(item: demo, queue: lib.localItems.isEmpty ? [demo] : lib.localItems)
                NotificationCenter.default.post(name: .duoPlayerDebugOpenDrawer, object: PlayerToolTab.eqAndColor)
            }
        case "player-tabletop":
            NotificationCenter.default.post(name: .duoPlayerDebugPreviewMode, object: DuoPreviewOverride.tabletop)
            if let demo = lib.localItems.first ?? lib.bundledDemoItem {
                player.play(item: demo, queue: lib.localItems.isEmpty ? [demo] : lib.localItems)
            }
        case "player-hls":
            if let hls = lib.sampleNetworkStreams.first {
                player.play(item: hls, queue: lib.sampleNetworkStreams)
                NotificationCenter.default.post(name: .duoPlayerDebugOpenDrawer, object: PlayerToolTab.info)
            }
        default:
            break
        }
    }
    #endif

    private func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            if let imported = LocalLibraryService.shared.importFile(from: url) {
                PlayerEngineController.shared.play(item: imported)
            }
            return
        }
        if url.scheme?.lowercased() == "duoplayer",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let rawTarget = comps.queryItems?.first(where: { $0.name == "url" })?.value,
           let targetURL = URL(string: rawTarget),
           let targetScheme = targetURL.scheme?.lowercased(),
           ["http", "https", "rtsp", "rtmp", "smb", "ftp", "sftp"].contains(targetScheme) {
            let item = MediaItem(
                id: "url:\(rawTarget)",
                title: targetURL.lastPathComponent.isEmpty ? (targetURL.host ?? rawTarget) : targetURL.lastPathComponent,
                urlString: rawTarget,
                sourceKind: targetScheme == "smb" ? .smb : .networkURL
            )
            PlayerEngineController.shared.play(item: item)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if ["http", "https", "rtsp", "rtmp", "smb", "ftp", "sftp"].contains(scheme) {
            let item = MediaItem(
                id: "url:\(url.absoluteString)",
                title: url.lastPathComponent.isEmpty ? (url.host ?? url.absoluteString) : url.lastPathComponent,
                urlString: url.absoluteString,
                sourceKind: scheme == "smb" ? .smb : .networkURL
            )
            PlayerEngineController.shared.play(item: item)
        }
    }
}

#if DEBUG
extension Notification.Name {
    static let duoPlayerDebugSelectTab = Notification.Name("duoPlayerDebugSelectTab")
    static let duoPlayerDebugPreviewMode = Notification.Name("duoPlayerDebugPreviewMode")
    static let duoPlayerDebugOpenDrawer = Notification.Name("duoPlayerDebugOpenDrawer")
}
#endif
