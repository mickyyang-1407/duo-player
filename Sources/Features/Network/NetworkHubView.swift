import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import Observation
import UniformTypeIdentifiers

public struct ServerEditorDraft: Identifiable, Sendable {
    public let id = UUID()
    public let existing: NetworkServerProfile?
}

public struct IPTVChannelSheetPayload: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let channels: [MediaItem]
}

/// Holds network modal state above `DuoPostureReader` so keyboard appearances or folding/unfolding
/// iPhone Duo mid-typing NEVER dismisses the sheet or loses entered credentials.
@MainActor
@Observable
public final class NetworkModalCoordinator {
    public static let shared = NetworkModalCoordinator()

    public var serverEditorDraft: ServerEditorDraft?
    public var browsingServer: NetworkServerProfile?
    public var showAddIPTV = false
    public var iptvName = ""
    public var iptvURL = ""
    public var isLoadingIPTV = false
    public var iptvError: String?
    public var iptvChannelSheet: IPTVChannelSheetPayload?

    public func openNewServer() {
        serverEditorDraft = ServerEditorDraft(existing: nil)
    }

    public func openEditServer(_ server: NetworkServerProfile) {
        serverEditorDraft = ServerEditorDraft(existing: server)
    }

    public func loadIPTV(name: String, urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            iptvError = String(localized: "network.error.invalid_url")
            return
        }
        isLoadingIPTV = true
        iptvError = nil
        do {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                iptvError = "HTTP \(http.statusCode)"
                isLoadingIPTV = false
                return
            }
            if data.count > 12_000_000 {
                iptvError = String(localized: "network.error.browse_failed")
                isLoadingIPTV = false
                return
            }
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let channels = M3UParser.parse(text)
            let displayName = name.trimmingCharacters(in: .whitespaces).isEmpty ? (url.host ?? "IPTV") : name
            AppDataStore.shared.addIPTVSource(name: displayName, urlString: trimmed, count: channels.count)
            if !channels.isEmpty {
                iptvChannelSheet = IPTVChannelSheetPayload(title: displayName, channels: channels)
            }
        } catch {
            iptvError = error.localizedDescription
        }
        isLoadingIPTV = false
    }
}

public struct NetworkHubView: View {
    @Environment(\.duoLayoutMode) private var layoutMode
    @State private var urlText = ""
    @State private var uaText = ""
    @State private var refText = ""
    @State private var urlError: String?
    @State private var showM3UImporter = false

    let store = AppDataStore.shared
    let browser = NetworkBrowserService.shared
    let wifi = WiFiUploadServer.shared
    let player = PlayerEngineController.shared
    let modals = NetworkModalCoordinator.shared

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                directURLSection
                savedServersSection
                lanDiscoverySection
                iptvSection
                wifiUploadSection
                if !store.recentURLs.isEmpty {
                    recentURLsSection
                }
            }
            .padding(.horizontal, layoutMode.isWide ? 24 : 16)
            .padding(.vertical, 16)
            .padding(.bottom, player.currentItem != nil ? 96 : 24)
            .frame(maxWidth: layoutMode.isWide ? 1100 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .keepsPlace()
        .background(CinemaTheme.stageBlack)
        .navigationTitle("network.title")
        .onAppear {
            browser.startDiscovery()
        }
        .onDisappear {
            browser.stopDiscovery()
        }
        .fileImporter(isPresented: $showM3UImporter, allowedContentTypes: [.data, .plainText], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    let channels = M3UParser.parse(text)
                    let title = url.deletingPathExtension().lastPathComponent
                    if !channels.isEmpty {
                        modals.iptvChannelSheet = IPTVChannelSheetPayload(title: title, channels: channels)
                    }
                }
            }
        }
    }

    private var directURLSection: some View {
        NetworkCard(titleKey: "network.section.url", icon: "globe") {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField("home.quick_url.placeholder", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(12)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        .submitLabel(.go)
                        .onSubmit { playDirectURL() }

                    Button {
                        if let clip = UIPasteboard.general.string {
                            urlText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .frame(width: 44, height: 44)
                            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                    }

                    Button {
                        playDirectURL()
                    } label: {
                        Image(systemName: "play.fill")
                            .foregroundStyle(CinemaTheme.stageBlack)
                            .frame(width: 48, height: 44)
                            .background(CinemaTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                TextField("network.url.ua", text: $uaText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption)
                    .padding(10)
                    .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                TextField("network.url.referer", text: $refText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption)
                    .padding(10)
                    .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                if let urlError {
                    Text(urlError)
                        .font(.caption)
                        .foregroundStyle(CinemaTheme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var savedServersSection: some View {
        NetworkCard(
            titleKey: "network.section.servers",
            icon: "externaldrive.connected.to.line.below",
            trailing: {
                Button {
                    modals.openNewServer()
                } label: {
                    Label("network.server.add", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CinemaTheme.accent)
                }
            }
        ) {
            if store.servers.isEmpty {
                Text("network.server.empty")
                    .font(.subheadline)
                    .foregroundStyle(CinemaTheme.textSecondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.servers) { server in
                        HStack(spacing: 12) {
                            Image(systemName: server.protocolKind.sourceKind.iconName)
                                .font(.title3)
                                .foregroundStyle(CinemaTheme.accent)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                Text(server.subtitleSummary)
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(CinemaTheme.textSecondary)
                        }
                        .padding(12)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            modals.browsingServer = server
                        }
                        .contextMenu {
                            Button {
                                modals.openEditServer(server)
                            } label: {
                                Label("network.server.edit", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                store.deleteServer(server)
                            } label: {
                                Label("library.action.delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var lanDiscoverySection: some View {
        NetworkCard(
            titleKey: "network.section.lan",
            icon: "wifi",
            trailing: {
                Button {
                    browser.stopDiscovery()
                    browser.startDiscovery()
                } label: {
                    Text("network.lan.rescan")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CinemaTheme.accent)
                }
            }
        ) {
            if browser.discoveredHosts.isEmpty {
                HStack(spacing: 10) {
                    if browser.isDiscovering {
                        ProgressView().tint(CinemaTheme.accent)
                    }
                    Text(browser.isDiscovering ? "network.lan.scanning" : "network.lan.empty")
                        .font(.subheadline)
                        .foregroundStyle(CinemaTheme.textSecondary)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    ForEach(browser.discoveredHosts) { host in
                        Button {
                            modals.openEditServer(NetworkServerProfile(
                                name: host.name,
                                protocolKind: host.suggestedProtocol,
                                host: host.host,
                                port: host.port
                            ))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: host.suggestedProtocol.sourceKind.iconName)
                                    .foregroundStyle(CinemaTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CinemaTheme.textPrimary)
                                    Text(host.displayAddress)
                                        .font(.caption)
                                        .foregroundStyle(CinemaTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(CinemaTheme.accent)
                            }
                            .padding(12)
                            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
        }
    }

    private var iptvSection: some View {
        NetworkCard(
            titleKey: "network.section.iptv",
            icon: "tv",
            trailing: {
                HStack(spacing: 12) {
                    Button { showM3UImporter = true } label: {
                        Image(systemName: "doc.badge.plus")
                            .foregroundStyle(CinemaTheme.accent)
                    }
                    Button {
                        modals.iptvName = ""
                        modals.iptvURL = ""
                        modals.showAddIPTV = true
                    } label: {
                        Label("network.iptv.add", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CinemaTheme.accent)
                    }
                }
            }
        ) {
            if modals.isLoadingIPTV {
                ProgressView().tint(CinemaTheme.accent)
            }
            if let iptvError = modals.iptvError {
                Text(iptvError)
                    .font(.caption)
                    .foregroundStyle(CinemaTheme.danger)
            }
            if store.iptvSources.isEmpty {
                Text("M3U / M3U8 · #EXTINF · #EXTVLCOPT")
                    .font(.caption)
                    .foregroundStyle(CinemaTheme.textSecondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.iptvSources) { src in
                        Button {
                            Task { await modals.loadIPTV(name: src.name, urlString: src.urlString) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CinemaTheme.textPrimary)
                                    Text("\(src.channelCount) ch · \(src.urlString)")
                                        .font(.caption)
                                        .foregroundStyle(CinemaTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                            }
                            .padding(12)
                            .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                store.removeIPTVSource(src)
                            } label: {
                                Label("library.action.delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var wifiUploadSection: some View {
        NetworkCard(titleKey: "network.section.wifi", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("network.wifi.enable", isOn: Binding(
                    get: { wifi.isRunning },
                    set: { on in on ? wifi.start() : wifi.stop() }
                ))
                .tint(CinemaTheme.accent)

                if wifi.isRunning, let addr = wifi.serverAddress {
                    HStack(spacing: 14) {
                        if let qr = QRCodeGenerator.image(for: addr) {
                            Image(uiImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 84, height: 84)
                                .padding(6)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("network.wifi.running")
                                .font(.caption)
                                .foregroundStyle(CinemaTheme.textSecondary)
                            Text(addr)
                                .font(.subheadline.monospaced().bold())
                                .foregroundStyle(CinemaTheme.accent)
                                .textSelection(.enabled)
                            HStack(spacing: 6) {
                                Text("network.wifi.pin")
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                                Text(wifi.sessionPIN)
                                    .font(.headline.monospaced().bold())
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                            }
                            if wifi.uploadedFilesCount > 0 {
                                Text(String(format: String(localized: "network.wifi.uploaded_fmt"), wifi.uploadedFilesCount))
                                    .font(.caption)
                                    .foregroundStyle(CinemaTheme.success)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(CinemaTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                if let msg = wifi.lastStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(CinemaTheme.danger)
                }
            }
        }
    }

    private var recentURLsSection: some View {
        NetworkCard(titleKey: "network.section.history", icon: "clock") {
            VStack(spacing: 8) {
                ForEach(store.recentURLs.prefix(10)) { item in
                    Button {
                        player.play(item: item)
                    } label: {
                        HStack {
                            Image(systemName: item.sourceKind.iconName)
                                .foregroundStyle(CinemaTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                    .lineLimit(1)
                                Text(item.urlString)
                                    .font(.caption2)
                                    .foregroundStyle(CinemaTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(CinemaTheme.textSecondary)
                        }
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func playDirectURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            urlError = String(localized: "network.error.invalid_url")
            return
        }
        urlError = nil
        let title = url.lastPathComponent.removingPercentEncoding?.isEmpty == false
            ? (url.lastPathComponent.removingPercentEncoding ?? url.host ?? trimmed)
            : (url.host ?? trimmed)
        let item = MediaItem(
            id: "url:\(trimmed)",
            title: title,
            urlString: trimmed,
            sourceKind: scheme.lowercased() == "smb" ? .smb : (scheme.lowercased() == "ftp" ? .ftp : .networkURL),
            customUserAgent: uaText.isEmpty ? nil : uaText,
            customReferer: refText.isEmpty ? nil : refText,
            isLiveStream: trimmed.lowercased().contains(".m3u8")
        )
        player.play(item: item)
    }

    private func loadIPTV(name: String, urlString: String) async {
        await modals.loadIPTV(name: name, urlString: urlString)
    }
}

struct NetworkCard<Content: View, Trailing: View>: View {
    let titleKey: String
    let icon: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(
        titleKey: String,
        icon: String,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.titleKey = titleKey
        self.icon = icon
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(LocalizedStringKey(titleKey), systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(CinemaTheme.textPrimary)
                Spacer()
                trailing()
            }
            content()
        }
        .padding(16)
        .background(CinemaTheme.surfaceBase, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CinemaTheme.borderSubtle, lineWidth: 1))
    }
}

struct ServerEditorSheet: View {
    enum Field: Hashable {
        case name, host, port, path, username, password
    }

    @Environment(\.dismiss) private var dismiss
    let existing: NetworkServerProfile?
    var onSave: (NetworkServerProfile, String?) -> Void

    @State private var name = ""
    @State private var protocolKind: NetworkServerProfile.ProtocolKind = .smb
    @State private var host = ""
    @State private var portText = "445"
    @State private var path = "/"
    @State private var username = ""
    @State private var password = ""
    @State private var clearSavedPassword = false
    @State private var showPassword = false
    @State private var didSeed = false
    @FocusState private var focusedField: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("network.server.name", text: $name)
                        .focused($focusedField, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .host }
                    Picker("network.server.protocol", selection: $protocolKind) {
                        ForEach(NetworkServerProfile.ProtocolKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .onChange(of: protocolKind) { _, newKind in
                        portText = String(newKind.defaultPort)
                    }
                    TextField("network.server.host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .host)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .port }
                    TextField("network.server.port", text: $portText)
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .port)
                    TextField("network.server.path", text: $path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .path)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .username }
                }
                .listRowBackground(CinemaTheme.surfaceBase)

                Section {
                    TextField("network.server.user", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .focused($focusedField, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                    HStack {
                        Group {
                            if showPassword {
                                TextField("network.server.password", text: $password)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                SecureField("network.server.password", text: $password)
                            }
                        }
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                        .disabled(clearSavedPassword)

                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(CinemaTheme.textSecondary)
                                .frame(width: 36, height: 32)
                        }
                        .buttonStyle(.plain)
                        .disabled(clearSavedPassword)
                    }
                    if existing?.hasStoredPassword == true {
                        Toggle("network.server.clear_password", isOn: $clearSavedPassword)
                            .tint(CinemaTheme.danger)
                            .onChange(of: clearSavedPassword) { _, on in
                                if on { password = "" }
                            }
                    }
                }
                .listRowBackground(CinemaTheme.surfaceBase)
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(CinemaTheme.stageBlack)
            .navigationTitle(existing == nil ? "network.server.add" : "network.server.edit")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!host.isEmpty || !username.isEmpty || !password.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("network.server.save") {
                        let port = Int(portText) ?? protocolKind.defaultPort
                        let profile = NetworkServerProfile(
                            id: existing?.id ?? UUID().uuidString,
                            name: name.isEmpty ? host : name,
                            protocolKind: protocolKind,
                            host: host,
                            port: port,
                            path: path,
                            username: username,
                            hasStoredPassword: existing?.hasStoredPassword ?? false
                        )
                        let pwdToSave: String?
                        if clearSavedPassword {
                            pwdToSave = ""
                        } else if existing != nil && password.isEmpty {
                            pwdToSave = nil
                        } else {
                            pwdToSave = password
                        }
                        onSave(profile, pwdToSave)
                        dismiss()
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard !didSeed else { return }
                didSeed = true
                if let e = existing {
                    name = e.name
                    protocolKind = e.protocolKind
                    host = e.host
                    portText = String(e.port)
                    path = e.path
                    username = e.username
                }
            }
        }
    }
}

enum QRCodeGenerator {
    static func image(for string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct AddIPTVSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var name: String
    @Binding var urlString: String
    var onLoad: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("network.iptv.name", text: $name)
                    .listRowBackground(CinemaTheme.surfaceBase)
                TextField("network.iptv.url", text: $urlString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .listRowBackground(CinemaTheme.surfaceBase)
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.stageBlack)
            .navigationTitle("network.iptv.add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("network.iptv.load") {
                        onLoad()
                        dismiss()
                    }
                    .disabled(urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct RemoteDirectoryBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    let server: NetworkServerProfile
    @State private var urlStack: [URL] = []
    let browser = NetworkBrowserService.shared
    let player = PlayerEngineController.shared

    var currentURL: URL? { urlStack.last ?? server.baseURL }

    var body: some View {
        List {
            if browser.isLoadingDirectory {
                HStack { Spacer(); ProgressView().tint(CinemaTheme.accent); Spacer() }
                    .listRowBackground(CinemaTheme.stageBlack)
            } else if let err = browser.directoryError {
                VStack(alignment: .leading, spacing: 10) {
                    Text(err)
                        .foregroundStyle(CinemaTheme.danger)
                    if let target = browser.lastTargetSummary {
                        Text(target)
                            .font(.caption2.monospaced())
                            .foregroundStyle(CinemaTheme.textSecondary)
                    }
                    HStack(spacing: 10) {
                        Button("common.retry") {
                            if let u = currentURL {
                                Task { await browser.browse(server: server, at: u) }
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.stageBlack)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.accent, in: Capsule())

                        Button("network.server.edit") {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250))
                                NetworkModalCoordinator.shared.openEditServer(server)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.surfaceElevated, in: Capsule())
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(CinemaTheme.surfaceBase)
            } else if browser.currentEntries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("network.dir.empty")
                        .foregroundStyle(CinemaTheme.textPrimary)
                    Text("network.dir.empty_hint")
                        .font(.caption)
                        .foregroundStyle(CinemaTheme.textSecondary)
                    if let target = browser.lastTargetSummary {
                        Text(target)
                            .font(.caption2.monospaced())
                            .foregroundStyle(CinemaTheme.textSecondary.opacity(0.75))
                    }
                    HStack(spacing: 10) {
                        Button("common.retry") {
                            if let u = currentURL {
                                Task { await browser.browse(server: server, at: u) }
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.stageBlack)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.accent, in: Capsule())

                        Button("network.server.edit") {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250))
                                NetworkModalCoordinator.shared.openEditServer(server)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CinemaTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.surfaceElevated, in: Capsule())
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(CinemaTheme.surfaceBase)
            } else {
                ForEach(browser.currentEntries) { entry in
                    Button {
                        if entry.isDirectory, let nextURL = URL(string: entry.urlString) {
                            urlStack.append(nextURL)
                            Task { await browser.browse(server: server, at: nextURL) }
                        } else if entry.isMediaFile {
                            let item = MediaItem(
                                id: "remote:\(server.id):\(entry.urlString)",
                                title: entry.name,
                                urlString: entry.urlString,
                                sourceKind: entry.sourceKind,
                                fileSizeBytes: entry.sizeBytes,
                                serverCredentialID: server.id
                            )
                            dismiss()
                            player.play(item: item)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.isDirectory ? "folder.fill" : (entry.isSubtitleFile ? "captions.bubble" : "film"))
                                .foregroundStyle(entry.isDirectory ? CinemaTheme.warning : CinemaTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                    .lineLimit(2)
                                if let sz = entry.sizeBytes {
                                    Text(TimeFormatter.byteCount(sz))
                                        .font(.caption2)
                                        .foregroundStyle(CinemaTheme.textSecondary)
                                }
                            }
                            Spacer()
                            if entry.isDirectory {
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(CinemaTheme.textSecondary)
                            }
                        }
                    }
                    .listRowBackground(CinemaTheme.surfaceBase)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CinemaTheme.stageBlack)
        .navigationTitle(currentURL?.lastPathComponent.isEmpty == false ? (currentURL?.lastPathComponent ?? server.name) : server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if urlStack.count > 1 {
                    Button {
                        urlStack.removeLast()
                        if let u = urlStack.last {
                            Task { await browser.browse(server: server, at: u) }
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    Button {
                        if let u = currentURL {
                            Task { await browser.browse(server: server, at: u) }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button("common.close") { dismiss() }
                }
            }
        }
        .task {
            if let base = server.baseURL {
                urlStack = [base]
                await browser.browse(server: server, at: base)
            } else {
                browser.directoryError = String(localized: "network.error.invalid_url")
            }
        }
    }
}

struct IPTVChannelsView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let channels: [MediaItem]
    @State private var selectedGroup = "ALL"
    @State private var searchText = ""
    let player = PlayerEngineController.shared

    private var groups: [String] {
        var set = Set<String>()
        for c in channels {
            if let g = c.groupTitle, !g.isEmpty { set.insert(g) }
        }
        return ["ALL"] + set.sorted()
    }

    private var filtered: [MediaItem] {
        channels.filter { ch in
            let matchGroup = selectedGroup == "ALL" || ch.groupTitle == selectedGroup
            let matchSearch = searchText.isEmpty || ch.title.localizedCaseInsensitiveContains(searchText)
            return matchGroup && matchSearch
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(groups, id: \.self) { g in
                        Button {
                            selectedGroup = g
                        } label: {
                            Text(g == "ALL" ? String(localized: "network.iptv.all") : g)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selectedGroup == g ? CinemaTheme.stageBlack : CinemaTheme.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selectedGroup == g ? CinemaTheme.accent : CinemaTheme.surfaceElevated, in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            List {
                ForEach(filtered) { ch in
                    Button {
                        dismiss()
                        player.play(item: ch, queue: filtered)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "tv")
                                .foregroundStyle(CinemaTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ch.title)
                                    .foregroundStyle(CinemaTheme.textPrimary)
                                    .lineLimit(1)
                                if let g = ch.groupTitle {
                                    Text(g).font(.caption2).foregroundStyle(CinemaTheme.textSecondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "play.fill").font(.caption).foregroundStyle(CinemaTheme.accent)
                        }
                    }
                    .listRowBackground(CinemaTheme.surfaceBase)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(CinemaTheme.stageBlack)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("common.close") { dismiss() } }
        }
    }
}
