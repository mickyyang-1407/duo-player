import Darwin
import Foundation
import Network
import Observation
import VLCKit

private final class VLCBrowseDiagnosticLogger: NSObject, VLCLogging, @unchecked Sendable {
    var level: VLCLogLevel = .warning
    private let lock = NSLock()
    private var active = false
    private var redactedSecret: String?
    private var lines: [String] = []
    private let maxLines = 20

    func beginCapture(secret: String?) {
        lock.lock()
        active = true
        redactedSecret = secret
        lines.removeAll()
        lock.unlock()
    }

    func endCapture() -> [String] {
        lock.lock()
        active = false
        redactedSecret = nil
        let snapshot = lines
        lines.removeAll()
        lock.unlock()
        return snapshot
    }

    func handleMessage(_ message: String, logLevel level: VLCLogLevel, context: VLCLogContext?) {
        lock.lock()
        let isActive = active
        let secret = redactedSecret
        lock.unlock()
        guard isActive else { return }

        let module = context?.module ?? ""
        let combined = (module + " " + message).lowercased()
        let keywords = ["smb", "dsm", "sftp", "ftp", "access", "directory", "auth", "logon", "guest", "share", "connect", "netshare"]
        guard keywords.contains(where: { combined.contains($0) }) else { return }

        let sanitized = NetworkBrowserService.redactDiagnostic(message, secret: secret)
        let formatted = module.isEmpty ? sanitized : "[\(module)] \(sanitized)"

        lock.lock()
        if lines.count >= maxLines {
            lines.removeFirst()
        }
        lines.append(formatted)
        lock.unlock()
    }
}

public struct DiscoveredNetworkHost: Identifiable, Hashable, Sendable {
    public var id: String { "\(protocolName):\(name):\(port)" }
    public var name: String
    /// Resolved IPv4 address (preferred) or clean DNS hostname (e.g. Mac-Studio.local) — never contains spaces.
    public var host: String
    public var resolvedHostname: String?
    public var port: Int
    public var protocolName: String

    public var suggestedProtocol: NetworkServerProfile.ProtocolKind {
        switch protocolName.lowercased() {
        case "smb": return .smb
        case "webdav", "webdavs": return protocolName.lowercased() == "webdavs" ? .webdavs : .webdav
        case "ftp": return .ftp
        case "sftp": return .sftp
        default: return .http
        }
    }

    public var displayAddress: String {
        if let hn = resolvedHostname, !hn.isEmpty, hn != host {
            return "\(protocolName) · \(host) (\(hn))"
        }
        return "\(protocolName) · \(host)"
    }
}

/// Discovers LAN servers with real Bonjour NetService IPv4/hostname resolution,
/// handles libVLC 4.0 `smb2`/FTP/SFTP interactive login dialogs via VLCDialogProvider,
/// and properly preserves macOS/Windows/NAS SMB root shares and subfolders.
@MainActor
@Observable
public final class NetworkBrowserService: NSObject {
    public static let shared = NetworkBrowserService()

    public var discoveredHosts: [DiscoveredNetworkHost] = []
    public var isDiscovering = false
    public var currentEntries: [RemoteDirectoryEntry] = []
    public var isLoadingDirectory = false
    public var directoryError: String?
    public var lastTargetSummary: String?

    private var browsers: [NWBrowser] = []
    private var hostsByProtocol: [String: [DiscoveredNetworkHost]] = [:]
    private var activeResolvers: [NetService] = []
    private var resolverMeta: [ObjectIdentifier: (label: String, defaultPort: Int)] = [:]

    private var vlcParser: VLCMediaParser?
    private var dialogProvider: VLCDialogProvider?
    private let diagnosticLogger = VLCBrowseDiagnosticLogger()
    private var pendingVLCContinuation: CheckedContinuation<[RemoteDirectoryEntry], Error>?
    private var pendingVLCMedia: VLCMedia?
    private var pendingIsRootSMBShares = false
    private var timeoutTask: Task<Void, Never>?

    // Shared active credentials fed to VLCDialogProvider for both browsing and playback
    private var activeDomain: String?
    private var activeUsername = ""
    private var activePassword = ""
    private var loginAttempts = 0
    private var lastVLCError: String?
    private var lastDiagnosticLines: [String] = []

    public override init() {
        super.init()
        let lib = VLCLibrary.shared()
        let dp = VLCDialogProvider(library: lib, customUI: true)
        dp?.customRenderer = self
        self.dialogProvider = dp
        let existingLoggers = lib.loggers ?? []
        if !existingLoggers.contains(where: { ($0 as AnyObject) === self.diagnosticLogger }) {
            lib.loggers = existingLoggers + [self.diagnosticLogger]
        }
    }

    /// Updates active credentials answered by `VLCDialogProvider` during SMB/FTP/SFTP login challenges.
    public func prepareCredentials(username: String, password: String?) {
        let (domain, pureUser) = Self.parseCredentialDomain(username)
        activeDomain = domain
        activeUsername = pureUser
        activePassword = password ?? ""
        loginAttempts = 0
        lastVLCError = nil
    }

    public func startDiscovery() {
        guard !isDiscovering else { return }
        isDiscovering = true
        hostsByProtocol.removeAll()
        discoveredHosts.removeAll()
        cancelResolvers()

        let services: [(String, String, Int)] = [
            ("_smb._tcp", "SMB", 445),
            ("_webdav._tcp", "WebDAV", 80),
            ("_ftp._tcp", "FTP", 21),
            ("_sftp-ssh._tcp", "SFTP", 22),
            ("_http._tcp", "HTTP", 80),
        ]

        for (type, label, defaultPort) in services {
            let descriptor = NWBrowser.Descriptor.bonjour(type: type, domain: "local.")
            let params = NWParameters()
            params.includePeerToPeer = true
            let browser = NWBrowser(for: descriptor, using: params)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor [weak self] in
                    self?.replaceResults(results, serviceType: type, protocolLabel: label, defaultPort: defaultPort)
                }
            }
            browser.start(queue: .global(qos: .utility))
            browsers.append(browser)
        }
    }

    public func stopDiscovery() {
        for b in browsers {
            b.cancel()
        }
        browsers.removeAll()
        cancelResolvers()
        isDiscovering = false
    }

    private func cancelResolvers() {
        for r in activeResolvers {
            r.stop()
            r.delegate = nil
        }
        activeResolvers.removeAll()
        resolverMeta.removeAll()
    }

    private func replaceResults(_ results: Set<NWBrowser.Result>, serviceType: String, protocolLabel: String, defaultPort: Int) {
        var existingByName: [String: DiscoveredNetworkHost] = [:]
        for h in hostsByProtocol[protocolLabel] ?? [] {
            existingByName[h.name] = h
        }

        var fresh: [DiscoveredNetworkHost] = []
        for result in results {
            if case .service(let name, let type, let domain, _) = result.endpoint {
                if let prev = existingByName[name] {
                    fresh.append(prev)
                } else {
                    let fallbackHost = Self.fallbackBonjourHostname(name: name, domain: domain)
                    fresh.append(DiscoveredNetworkHost(
                        name: name,
                        host: fallbackHost,
                        resolvedHostname: fallbackHost,
                        port: defaultPort,
                        protocolName: protocolLabel
                    ))
                }
                let service = NetService(domain: domain, type: type, name: name)
                service.delegate = self
                resolverMeta[ObjectIdentifier(service)] = (protocolLabel, defaultPort)
                activeResolvers.append(service)
                service.resolve(withTimeout: 4.0)
            }
        }
        hostsByProtocol[protocolLabel] = fresh
        rebuildDiscoveredList()
    }

    private func rebuildDiscoveredList() {
        var combined: [String: DiscoveredNetworkHost] = [:]
        for list in hostsByProtocol.values {
            for h in list {
                combined[h.id] = h
            }
        }
        discoveredHosts = combined.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated public static func fallbackBonjourHostname(name: String, domain: String) -> String {
        let safeName = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        let cleanDomain = domain.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleanDomain.isEmpty ? "\(safeName).local" : "\(safeName).\(cleanDomain)"
    }

    nonisolated public static func parseCredentialDomain(_ rawUsername: String) -> (domain: String?, user: String) {
        if let idx = rawUsername.firstIndex(of: "\\") {
            let domain = String(rawUsername[..<idx]).trimmingCharacters(in: .whitespaces)
            let user = String(rawUsername[rawUsername.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            return (domain.isEmpty ? nil : domain, user)
        }
        return (nil, rawUsername)
    }

    nonisolated public static func shouldHideSMBEntry(name: String, isRootShareList: Bool) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." { return true }
        if trimmed.hasPrefix(".") { return true }
        let upper = trimmed.uppercased()
        if isRootShareList && (trimmed.hasSuffix("$") || upper == "IPC$" || upper == "ADMIN$" || upper == "PRINT$") {
            return true
        }
        if upper == "$RECYCLE.BIN" || upper == "SYSTEM VOLUME INFORMATION" {
            return true
        }
        return false
    }

    nonisolated public static func isIPv4Address(_ host: String) -> Bool {
        var addr = in_addr()
        return host.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    nonisolated public static func resolveIPv4ViaSystemDNS(host: String) async -> String? {
        let clean = NetworkServerProfile.normalizedHost(host)
        guard !clean.isEmpty, !isIPv4Address(clean) else { return nil }
        return await Task.detached(priority: .utility) { () -> String? in
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(clean, nil, &hints, &result) == 0, let first = result else {
                return nil
            }
            defer { freeaddrinfo(first) }
            var ptr: UnsafeMutablePointer<addrinfo>? = first
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            while let current = ptr {
                if current.pointee.ai_family == AF_INET, let sa = current.pointee.ai_addr {
                    var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    if inet_ntop(AF_INET, &sin, &buf, socklen_t(buf.count)) != nil {
                        let ip = String(cString: buf)
                        if !ip.hasPrefix("169.254.") {
                            return ip
                        }
                    }
                }
                ptr = current.pointee.ai_next
            }
            return nil
        }.value
    }

    public func cachedIPv4(for host: String, serverName: String? = nil) -> String? {
        let clean = NetworkServerProfile.normalizedHost(host)
        if Self.isIPv4Address(clean) { return nil }
        let cleanLower = clean.lowercased()
        let cleanStem = cleanLower.hasSuffix(".local") ? String(cleanLower.dropLast(6)) : cleanLower
        let nameNorm = serverName.map { NetworkServerProfile.normalizedHost($0).lowercased() }

        for d in discoveredHosts where Self.isIPv4Address(d.host) {
            let dNameNorm = NetworkServerProfile.normalizedHost(d.name).lowercased()
            let dHostNorm = d.resolvedHostname.map { NetworkServerProfile.normalizedHost($0).lowercased() }
            let dHostStem = dHostNorm.map { $0.hasSuffix(".local") ? String($0.dropLast(6)) : $0 }

            if dNameNorm == cleanLower || dNameNorm == cleanStem { return d.host }
            if let dHostNorm, dHostNorm == cleanLower || dHostStem == cleanStem { return d.host }
            if let nameNorm, !nameNorm.isEmpty, (dNameNorm == nameNorm || dHostStem == nameNorm) { return d.host }
        }
        return nil
    }

    public func resolvePreferredIPv4(for host: String, serverName: String? = nil) async -> String? {
        let clean = NetworkServerProfile.normalizedHost(host)
        guard !clean.isEmpty, !Self.isIPv4Address(clean) else { return nil }
        if let cached = cachedIPv4(for: clean, serverName: serverName) {
            return cached
        }
        return await Self.resolveIPv4ViaSystemDNS(host: clean)
    }

    nonisolated public static func replacingHost(in url: URL, with newHost: String) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.host = newHost
        return comps.url ?? url
    }

    nonisolated public static func redactDiagnostic(_ text: String, secret: String?) -> String {
        var sanitized = text
        if let regex = try? NSRegularExpression(pattern: "://[^/\\s@]+@") {
            let range = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
            sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "://***@")
        }
        if let secret, !secret.isEmpty {
            sanitized = sanitized.replacingOccurrences(of: secret, with: "***")
        }
        return sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func summarizeDiagnosticError(from lines: [String]) -> String? {
        guard !lines.isEmpty else { return nil }
        let authMarkers = ["logon_failure", "access_denied", "permission denied", "guest", "authentication"]
        let connMarkers = ["cannot connect", "netshareenumall", "smb2_connect", "failed", "timeout", "refused"]
        if let match = lines.last(where: { line in
            let lower = line.lowercased()
            return authMarkers.contains(where: { lower.contains($0) })
        }) {
            return "\(String(localized: "network.error.auth"))\n\(match)"
        }
        if let match = lines.last(where: { line in
            let lower = line.lowercased()
            return connMarkers.contains(where: { lower.contains($0) })
        }) {
            return "\(String(localized: "network.error.browse_failed"))\n\(match)"
        }
        return nil
    }

    public func browse(server: NetworkServerProfile, at targetURL: URL) async {
        cancelPendingVLCBrowse()
        isLoadingDirectory = true
        directoryError = nil
        currentEntries = []
        lastDiagnosticLines = []

        let sanitizedTarget = Self.sanitizeHostIfNeeded(targetURL)
        let origHost = NetworkServerProfile.normalizedHost(sanitizedTarget.host ?? server.host)
        let port = sanitizedTarget.port ?? server.port
        var resolvedTarget = sanitizedTarget
        lastTargetSummary = "\(server.protocolKind.displayName) · \(origHost):\(port)\(sanitizedTarget.path)"

        let password = KeychainCredentialStore.shared.readSecret(forKey: "server:\(server.id)")
        prepareCredentials(username: server.username, password: password)

        do {
            let entries: [RemoteDirectoryEntry]
            switch server.protocolKind {
            case .webdav, .webdavs, .http:
                entries = try await browseHTTPOrWebDAV(
                    url: sanitizedTarget,
                    username: server.username,
                    password: password,
                    sourceKind: server.protocolKind.sourceKind
                )
            case .smb, .ftp, .sftp:
                if let ipv4 = await resolvePreferredIPv4(for: origHost, serverName: server.name) {
                    resolvedTarget = Self.replacingHost(in: sanitizedTarget, with: ipv4)
                    lastTargetSummary = "\(server.protocolKind.displayName) · \(ipv4) (\(origHost)):\(port)\(sanitizedTarget.path)"
                }
                entries = try await browseViaVLC(
                    url: resolvedTarget,
                    username: server.username,
                    password: password,
                    sourceKind: server.protocolKind.sourceKind
                )
            }
            currentEntries = entries
            if entries.isEmpty {
                if let vlcErr = lastVLCError, !vlcErr.isEmpty {
                    directoryError = vlcErr
                } else if let diagErr = Self.summarizeDiagnosticError(from: lastDiagnosticLines) {
                    directoryError = diagErr
                }
            }
        } catch is CancellationError {
            // Superseded by a newer browse request; keep quiet.
        } catch {
            directoryError = error.localizedDescription
        }
        isLoadingDirectory = false
    }

    public func cancelPendingVLCBrowse() {
        timeoutTask?.cancel()
        timeoutTask = nil
        vlcParser?.cancelAllParsing()
        lastDiagnosticLines = diagnosticLogger.endCapture()
        if let cont = pendingVLCContinuation {
            pendingVLCContinuation = nil
            pendingVLCMedia = nil
            cont.resume(throwing: CancellationError())
        }
    }

    private func browseHTTPOrWebDAV(
        url: URL,
        username: String,
        password: String?,
        sourceKind: MediaSourceKind
    ) async throws -> [RemoteDirectoryEntry] {
        var propReq = URLRequest(url: url, timeoutInterval: 12)
        propReq.httpMethod = "PROPFIND"
        propReq.setValue("1", forHTTPHeaderField: "Depth")
        propReq.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !username.isEmpty, let password {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            propReq.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        propReq.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8" ?>
        <D:propfind xmlns:D="DAV:"><D:prop><D:displayname/><D:resourcetype/><D:getcontentlength/></D:prop></D:propfind>
        """.utf8)

        if let (data, response) = try? await URLSession.shared.data(for: propReq),
           let http = response as? HTTPURLResponse {
            if http.statusCode == 207 || http.statusCode == 200 {
                let parsed = WebDAVParser.parsePropfindXML(data, baseURL: url, sourceKind: sourceKind)
                if !parsed.isEmpty { return parsed }
            }
            if http.statusCode == 401 {
                throw NSError(domain: "DuoPlayer", code: 401, userInfo: [NSLocalizedDescriptionKey: String(localized: "network.error.auth")])
            }
        }

        var getReq = URLRequest(url: url, timeoutInterval: 12)
        if !username.isEmpty, let password {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            getReq.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: getReq)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                throw NSError(domain: "DuoPlayer", code: 401, userInfo: [NSLocalizedDescriptionKey: String(localized: "network.error.auth")])
            }
            if !(200...299).contains(http.statusCode) {
                throw NSError(domain: "DuoPlayer", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        return WebDAVParser.parseHTMLDirectory(html, baseURL: url, sourceKind: sourceKind)
    }

    private func browseViaVLC(
        url: URL,
        username: String,
        password: String?,
        sourceKind: MediaSourceKind
    ) async throws -> [RemoteDirectoryEntry] {
        // Ensure clean host (replace any accidental spaces in manually saved Bonjour display names)
        let sanitizedURL = Self.sanitizeHostIfNeeded(url)
        let (domain, pureUser) = Self.parseCredentialDomain(username)
        let authedURL = Self.urlWithCredentials(url: sanitizedURL, username: pureUser, password: password, sourceKind: sourceKind)
        guard let media = VLCMedia(url: authedURL) else {
            throw NSError(domain: "DuoPlayer", code: -1, userInfo: [NSLocalizedDescriptionKey: String(localized: "network.error.invalid_url")])
        }

        let cleanPath = sanitizedURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isRootShares = (sourceKind == .smb && cleanPath.isEmpty)
        pendingIsRootSMBShares = isRootShares

        switch sourceKind {
        case .smb:
            if let domain { media.addOption(":smb-domain=\(domain)") }
            if !pureUser.isEmpty { media.addOption(":smb-user=\(pureUser)") }
            if let password, !password.isEmpty { media.addOption(":smb-pwd=\(password)") }
        case .ftp:
            if !pureUser.isEmpty { media.addOption(":ftp-user=\(pureUser)") }
            if let password, !password.isEmpty { media.addOption(":ftp-pwd=\(password)") }
        case .sftp:
            if !pureUser.isEmpty { media.addOption(":sftp-user=\(pureUser)") }
            if let password, !password.isEmpty { media.addOption(":sftp-pwd=\(password)") }
        default:
            break
        }

        // Update active credentials for VLCDialogProvider fallback (smb2 challenges via dialog API)
        prepareCredentials(username: username, password: password)

        // IMPORTANT: In VLCKit 4.0, VLCMediaParser(library:timeout:) passes raw `timeout` straight into
        // libvlc_parser_cfg.default_timeout (microseconds, NOT milliseconds — 12000 caused a 12ms abort!).
        // Pass 0 (infinite in libVLC) and enforce our own 15-second ceiling via `timeoutTask`.
        let parser = vlcParser ?? VLCMediaParser(library: VLCLibrary.shared(), timeout: 0)
        parser.delegate = self
        self.vlcParser = parser
        self.pendingVLCMedia = media

        return try await withCheckedThrowingContinuation { continuation in
            self.pendingVLCContinuation = continuation
            self.lastDiagnosticLines = []
            self.diagnosticLogger.beginCapture(secret: password)
            // CRITICAL: .doInteract lets libVLC 4.0 smb2 invoke VLCDialogProvider for SMB3 auth!
            let status = parser.queue(media, options: [.parse, .fetchNetwork, .doInteract])
            if status != 0 {
                self.pendingVLCContinuation = nil
                self.pendingVLCMedia = nil
                self.lastDiagnosticLines = self.diagnosticLogger.endCapture()
                continuation.resume(throwing: NSError(domain: "DuoPlayer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: String(localized: "network.error.browse_failed")]))
                return
            }
            timeoutTask?.cancel()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self, let cont = self.pendingVLCContinuation else { return }
                self.pendingVLCContinuation = nil
                self.pendingVLCMedia = nil
                parser.cancelAllParsing()
                self.lastDiagnosticLines = self.diagnosticLogger.endCapture()
                let entries = self.extractEntries(from: media, sourceKind: sourceKind, isRootSMBShares: isRootShares)
                if entries.isEmpty {
                    if let err = self.lastVLCError, !err.isEmpty {
                        cont.resume(throwing: NSError(domain: "DuoPlayer", code: -3, userInfo: [NSLocalizedDescriptionKey: err]))
                    } else if let diagErr = Self.summarizeDiagnosticError(from: self.lastDiagnosticLines) {
                        cont.resume(throwing: NSError(domain: "DuoPlayer", code: -3, userInfo: [NSLocalizedDescriptionKey: diagErr]))
                    } else {
                        cont.resume(returning: entries)
                    }
                } else {
                    cont.resume(returning: entries)
                }
            }
        }
    }

    nonisolated private static func sanitizeHostIfNeeded(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = comps.host else {
            return url
        }
        if host.contains(" ") {
            comps.host = host.replacingOccurrences(of: " ", with: "-")
            return comps.url ?? url
        }
        return url
    }

    nonisolated public static func urlWithCredentials(url: URL, username: String, password: String?, sourceKind: MediaSourceKind) -> URL {
        guard !username.isEmpty,
              sourceKind == .smb || sourceKind == .sftp || sourceKind == .ftp || sourceKind == .webdav || sourceKind == .networkURL else {
            return url
        }
        let (_, pureUser) = parseCredentialDomain(username)
        guard !pureUser.isEmpty, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if comps.user == nil {
            comps.user = pureUser
            if let password, !password.isEmpty {
                comps.password = password
            }
        }
        return comps.url ?? url
    }

    private func extractEntries(from media: VLCMedia, sourceKind: MediaSourceKind, isRootSMBShares: Bool) -> [RemoteDirectoryEntry] {
        guard let list = media.subitems else { return [] }
        list.lock()
        defer { list.unlock() }
        var entries: [RemoteDirectoryEntry] = []
        for idx in 0..<list.count {
            guard let sub = list.media(at: UInt(idx)), let subURL = sub.url else { continue }
            let rawTitle = sub.metaData.title?.isEmpty == false ? sub.metaData.title! : nil
            let rawName = (rawTitle?.removingPercentEncoding ?? rawTitle)
                ?? subURL.lastPathComponent.removingPercentEncoding
                ?? subURL.lastPathComponent
            if Self.shouldHideSMBEntry(name: rawName, isRootShareList: isRootSMBShares) { continue }

            // Root SMB share names (e.g. smb://host/Movies) have NO trailing slash and may report unknown mediaType!
            let isDir: Bool
            if isRootSMBShares {
                isDir = true
            } else if sub.mediaType == .directory || subURL.absoluteString.hasSuffix("/") {
                isDir = true
            } else if sub.mediaType == .file {
                isDir = false
            } else {
                let ext = subURL.pathExtension.lowercased()
                let isKnownMedia = MediaFileTypes.mediaExtensions.contains(ext) || MediaFileTypes.subtitleExtensions.contains(ext)
                isDir = !isKnownMedia && (ext.isEmpty || ext.count > 5 || ext.allSatisfy(\.isNumber))
            }

            // Strip embedded credentials before displaying/storing URLs
            var cleanURLString = subURL.absoluteString
            if var comps = URLComponents(url: subURL, resolvingAgainstBaseURL: false) {
                comps.user = nil
                comps.password = nil
                if isDir && !comps.percentEncodedPath.hasSuffix("/") {
                    comps.percentEncodedPath += "/"
                }
                cleanURLString = comps.url?.absoluteString ?? cleanURLString
            }

            let entry = RemoteDirectoryEntry(
                name: rawName,
                urlString: cleanURLString,
                isDirectory: isDir,
                sizeBytes: nil,
                modifiedAt: nil,
                sourceKind: sourceKind
            )
            if isDir || entry.isMediaFile || entry.isSubtitleFile {
                entries.append(entry)
            }
        }
        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func extractIPv4(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let found = data.withUnsafeBytes { rawBuf -> String? in
                guard let base = rawBuf.baseAddress else { return nil }
                let sa = base.assumingMemoryBound(to: sockaddr.self)
                guard sa.pointee.sa_family == UInt8(AF_INET) else { return nil }
                let res = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                guard res == 0 else { return nil }
                let ip = String(cString: hostname)
                if ip.hasPrefix("169.254.") { return nil } // skip link-local fallback if real LAN IP exists
                return ip
            }
            if let found { return found }
        }
        return nil
    }
}

extension NetworkBrowserService: NetServiceDelegate {
    nonisolated public func netServiceDidResolveAddress(_ sender: NetService) {
        let oid = ObjectIdentifier(sender)
        let serviceName = sender.name
        let hostName = sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let port = sender.port
        let addresses = sender.addresses

        Task { @MainActor [weak self] in
            guard let self, let meta = self.resolverMeta.removeValue(forKey: oid) else { return }
            self.activeResolvers.removeAll { $0 === sender }
            let ipv4 = self.extractIPv4(from: addresses)
            let resolvedHost = ipv4 ?? (hostName?.isEmpty == false ? hostName! : Self.fallbackBonjourHostname(name: serviceName, domain: "local."))
            let resolvedPort = port > 0 ? port : meta.defaultPort

            var list = self.hostsByProtocol[meta.label] ?? []
            let updated = DiscoveredNetworkHost(
                name: serviceName,
                host: resolvedHost,
                resolvedHostname: hostName,
                port: resolvedPort,
                protocolName: meta.label
            )
            if let idx = list.firstIndex(where: { $0.name == serviceName }) {
                list[idx] = updated
            } else {
                list.append(updated)
            }
            self.hostsByProtocol[meta.label] = list
            self.rebuildDiscoveredList()
        }
    }

    nonisolated public func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        let oid = ObjectIdentifier(sender)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.resolverMeta.removeValue(forKey: oid)
            self.activeResolvers.removeAll { $0 === sender }
        }
    }
}

extension NetworkBrowserService: VLCMediaParserDelegate {
    nonisolated public func mediaFinishedParsing(_ media: VLCMedia, with status: VLCMediaParsedStatus) {
        Task { @MainActor [weak self] in
            guard let self, let cont = self.pendingVLCContinuation, self.pendingVLCMedia == media else { return }
            self.timeoutTask?.cancel()
            self.timeoutTask = nil
            self.pendingVLCContinuation = nil
            self.pendingVLCMedia = nil
            self.lastDiagnosticLines = self.diagnosticLogger.endCapture()
            let isRoot = self.pendingIsRootSMBShares
            let kind: MediaSourceKind
            switch media.url?.scheme?.lowercased() {
            case "smb": kind = .smb
            case "ftp": kind = .ftp
            case "sftp": kind = .sftp
            default: kind = .networkURL
            }
            let entries = self.extractEntries(from: media, sourceKind: kind, isRootSMBShares: isRoot)
            if entries.isEmpty && (status == .failed || status == .timeout || self.lastVLCError != nil) {
                let msg = self.lastVLCError
                    ?? Self.summarizeDiagnosticError(from: self.lastDiagnosticLines)
                    ?? String(localized: "network.error.browse_failed")
                cont.resume(throwing: NSError(domain: "DuoPlayer", code: -2, userInfo: [NSLocalizedDescriptionKey: msg]))
            } else {
                cont.resume(returning: entries)
            }
        }
    }
}

extension NetworkBrowserService: VLCCustomDialogRendererProtocol {
    nonisolated public func showError(withTitle error: String, message: String) {
        let combined = message.isEmpty ? error : "\(error): \(message)"
        Task { @MainActor [weak self] in
            self?.lastVLCError = combined
        }
    }

    nonisolated public func showLogin(
        withTitle title: String,
        message: String,
        defaultUsername username: String?,
        askingForStorage: Bool,
        withReference reference: NSValue
    ) {
        Task { @MainActor [weak self] in
            guard let self, let dp = self.dialogProvider else { return }
            if self.loginAttempts == 0 {
                self.loginAttempts += 1
                let baseUser = self.activeUsername.isEmpty ? (username ?? "guest") : self.activeUsername
                let userToUse: String
                if let dom = self.activeDomain, !dom.isEmpty, !self.activeUsername.isEmpty {
                    userToUse = "\(dom);\(baseUser)"
                } else {
                    userToUse = baseUser
                }
                dp.postUsername(userToUse, andPassword: self.activePassword, forDialogReference: reference, store: false)
            } else {
                self.lastVLCError = String(localized: "network.error.auth")
                dp.dismissDialog(withReference: reference)
            }
        }
    }

    nonisolated public func showQuestion(
        withTitle title: String,
        message: String,
        type questionType: VLCDialogQuestionType,
        cancel cancelString: String?,
        action1String: String?,
        action2String: String?,
        withReference reference: NSValue
    ) {
        Task { @MainActor [weak self] in
            guard let self, let dp = self.dialogProvider else { return }
            let lower = (title + " " + message).lowercased()
            if lower.contains("certificate") || lower.contains("fingerprint") || lower.contains("host key") {
                dp.postAction(1, forDialogReference: reference)
            } else {
                dp.postAction(3, forDialogReference: reference)
            }
        }
    }

    nonisolated public func showProgress(
        withTitle title: String,
        message: String,
        isIndeterminate: Bool,
        position: Float,
        cancel cancelString: String?,
        withReference reference: NSValue
    ) {}

    nonisolated public func updateProgress(withReference reference: NSValue, message: String?, position: Float) {}

    nonisolated public func cancelDialog(withReference reference: NSValue) {}
}
