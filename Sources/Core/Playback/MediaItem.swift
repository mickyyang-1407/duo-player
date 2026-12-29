import Foundation

public enum MediaSourceKind: String, Codable, Hashable, Sendable {
    case bundledDemo
    case localFile
    case networkURL
    case smb
    case webdav
    case ftp
    case sftp
    case upnp
    case iptvChannel

    public var isNetwork: Bool {
        switch self {
        case .bundledDemo, .localFile: return false
        default: return true
        }
    }

    public var badgeLabel: String {
        switch self {
        case .bundledDemo: return "DEMO"
        case .localFile: return "LOCAL"
        case .networkURL: return "URL"
        case .smb: return "SMB"
        case .webdav: return "DAV"
        case .ftp: return "FTP"
        case .sftp: return "SFTP"
        case .upnp: return "UPnP"
        case .iptvChannel: return "IPTV"
        }
    }

    public var iconName: String {
        switch self {
        case .bundledDemo: return "sparkles.tv"
        case .localFile: return "film"
        case .networkURL: return "globe"
        case .smb: return "externaldrive.connected.to.line.below"
        case .webdav: return "icloud"
        case .ftp: return "server.rack"
        case .sftp: return "lock.shield"
        case .upnp: return "dot.radiowaves.left.and.right"
        case .iptvChannel: return "tv"
        }
    }
}

public struct MediaItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var urlString: String
    public var sourceKind: MediaSourceKind
    public var subtitlePaths: [String]
    public var groupTitle: String?
    public var artworkURLString: String?
    public var durationSeconds: Double
    public var fileSizeBytes: Int64?
    public var modifiedAt: Date?
    /// References a Keychain entry for server credentials or custom headers (never raw passwords in JSON).
    public var serverCredentialID: String?
    public var customUserAgent: String?
    public var customReferer: String?
    public var customAuthKeychainID: String?
    public var isLiveStream: Bool

    public init(
        id: String? = nil,
        title: String,
        urlString: String,
        sourceKind: MediaSourceKind,
        subtitlePaths: [String] = [],
        groupTitle: String? = nil,
        artworkURLString: String? = nil,
        durationSeconds: Double = 0,
        fileSizeBytes: Int64? = nil,
        modifiedAt: Date? = nil,
        serverCredentialID: String? = nil,
        customUserAgent: String? = nil,
        customReferer: String? = nil,
        customAuthKeychainID: String? = nil,
        isLiveStream: Bool = false
    ) {
        self.id = id ?? urlString
        self.title = title
        self.urlString = urlString
        self.sourceKind = sourceKind
        self.subtitlePaths = subtitlePaths
        self.groupTitle = groupTitle
        self.artworkURLString = artworkURLString
        self.durationSeconds = durationSeconds
        self.fileSizeBytes = fileSizeBytes
        self.modifiedAt = modifiedAt
        self.serverCredentialID = serverCredentialID
        self.customUserAgent = customUserAgent
        self.customReferer = customReferer
        self.customAuthKeychainID = customAuthKeychainID
        self.isLiveStream = isLiveStream
    }

    public var url: URL? {
        if sourceKind == .localFile || sourceKind == .bundledDemo {
            if urlString.hasPrefix("file://") {
                return URL(string: urlString)
            }
            return URL(fileURLWithPath: urlString)
        }
        return URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var isNativeAVCompatible: Bool {
        guard let u = url else { return false }
        let ext = u.pathExtension.lowercased()
        let scheme = (u.scheme ?? "").lowercased()
        if scheme == "file" {
            return ["mp4", "m4v", "mov", "mp3", "m4a", "aac", "wav"].contains(ext)
        }
        if scheme == "http" || scheme == "https" {
            return ["m3u8", "mp4", "m4v", "mov", "mp3", "m4a", "aac"].contains(ext) || urlString.lowercased().contains(".m3u8")
        }
        return false
    }

    public var fileExtensionBadge: String {
        let ext = (url?.pathExtension ?? "").uppercased()
        return ext.isEmpty ? sourceKind.badgeLabel : ext
    }
}

public struct WatchProgress: Codable, Hashable, Sendable {
    public var mediaID: String
    public var title: String
    public var urlString: String
    public var sourceKind: MediaSourceKind
    public var positionSeconds: Double
    public var durationSeconds: Double
    public var updatedAt: Date
    public var serverCredentialID: String?
    public var customUserAgent: String?
    public var customReferer: String?

    public var fraction: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(1, max(0, positionSeconds / durationSeconds))
    }

    public var remainingSeconds: Double {
        max(0, durationSeconds - positionSeconds)
    }

    public func toMediaItem() -> MediaItem {
        MediaItem(
            id: mediaID,
            title: title,
            urlString: urlString,
            sourceKind: sourceKind,
            durationSeconds: durationSeconds,
            serverCredentialID: serverCredentialID,
            customUserAgent: customUserAgent,
            customReferer: customReferer
        )
    }
}

public struct NetworkServerProfile: Identifiable, Codable, Hashable, Sendable {
    public enum ProtocolKind: String, Codable, CaseIterable, Identifiable, Sendable {
        case smb
        case webdav
        case webdavs
        case ftp
        case sftp
        case http

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .smb: return "SMB"
            case .webdav: return "WebDAV"
            case .webdavs: return "WebDAV (HTTPS)"
            case .ftp: return "FTP"
            case .sftp: return "SFTP"
            case .http: return "HTTP"
            }
        }

        public var defaultPort: Int {
            switch self {
            case .smb: return 445
            case .webdav: return 80
            case .webdavs: return 443
            case .ftp: return 21
            case .sftp: return 22
            case .http: return 80
            }
        }

        public var scheme: String {
            switch self {
            case .smb: return "smb"
            case .webdav: return "http"
            case .webdavs: return "https"
            case .ftp: return "ftp"
            case .sftp: return "sftp"
            case .http: return "http"
            }
        }

        public var sourceKind: MediaSourceKind {
            switch self {
            case .smb: return .smb
            case .webdav, .webdavs: return .webdav
            case .ftp: return .ftp
            case .sftp: return .sftp
            case .http: return .networkURL
            }
        }
    }

    public var id: String
    public var name: String
    public var protocolKind: ProtocolKind
    public var host: String
    public var port: Int
    public var path: String
    public var username: String
    public var hasStoredPassword: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        protocolKind: ProtocolKind,
        host: String,
        port: Int? = nil,
        path: String = "/",
        username: String = "",
        hasStoredPassword: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.protocolKind = protocolKind
        self.host = Self.normalizedHost(host)
        self.port = port ?? protocolKind.defaultPort
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        self.path = trimmedPath.isEmpty ? "/" : (trimmedPath.hasPrefix("/") ? trimmedPath : "/" + trimmedPath)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.hasStoredPassword = hasStoredPassword
        self.createdAt = createdAt
    }

    nonisolated public static func normalizedHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        for prefix in ["smb://", "webdavs://", "webdav://", "https://", "http://", "sftp://", "ftp://"] {
            if lower.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                break
            }
        }
        if let slashIndex = value.firstIndex(of: "/") {
            value = String(value[..<slashIndex])
        }
        return value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
    }

    public var baseURL: URL? {
        var components = URLComponents()
        components.scheme = protocolKind.scheme
        components.host = Self.normalizedHost(host)
        if port != protocolKind.defaultPort {
            components.port = port
        }
        components.path = path
        return components.url
    }

    public var subtitleSummary: String {
        let userPart = username.isEmpty ? "" : "\(username)@"
        let portPart = port == protocolKind.defaultPort ? "" : ":\(port)"
        return "\(protocolKind.displayName) · \(userPart)\(host)\(portPart)\(path)"
    }
}

public struct IPTVPlaylistSource: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var urlString: String
    public var channelCount: Int
    public var lastUpdatedAt: Date

    public init(id: String = UUID().uuidString, name: String, urlString: String, channelCount: Int = 0, lastUpdatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.channelCount = channelCount
        self.lastUpdatedAt = lastUpdatedAt
    }
}

public struct UserPlaylist: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var items: [MediaItem]
    public var createdAt: Date

    public init(id: String = UUID().uuidString, name: String, items: [MediaItem] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.items = items
        self.createdAt = createdAt
    }
}

public enum TimeFormatter {
    public static func string(from seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func byteCount(_ bytes: Int64?) -> String {
        guard let bytes, bytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
