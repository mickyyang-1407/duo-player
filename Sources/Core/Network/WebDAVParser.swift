import Foundation

public struct RemoteDirectoryEntry: Identifiable, Hashable, Sendable {
    public var id: String { urlString }
    public var name: String
    public var urlString: String
    public var isDirectory: Bool
    public var sizeBytes: Int64?
    public var modifiedAt: Date?
    public var sourceKind: MediaSourceKind

    public var isMediaFile: Bool {
        guard !isDirectory else { return false }
        let ext = (URL(string: urlString)?.pathExtension ?? URL(fileURLWithPath: name).pathExtension).lowercased()
        return MediaFileTypes.mediaExtensions.contains(ext)
    }

    public var isSubtitleFile: Bool {
        guard !isDirectory else { return false }
        let ext = (URL(string: urlString)?.pathExtension ?? URL(fileURLWithPath: name).pathExtension).lowercased()
        return MediaFileTypes.subtitleExtensions.contains(ext)
    }
}

public enum MediaFileTypes {
    public static let videoExtensions: Set<String> = [
        "mp4", "mkv", "mov", "m4v", "avi", "flv", "wmv", "webm", "ts", "m2ts", "mts",
        "mpg", "mpeg", "vob", "ogv", "rmvb", "rm", "3gp", "f4v", "asf", "divx", "mxf", "m3u8"
    ]
    public static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "wma", "aiff", "alac", "ac3", "dts", "ape"
    ]
    public static let subtitleExtensions: Set<String> = [
        "srt", "ass", "ssa", "vtt", "sub", "smi", "idx"
    ]
    public static let playlistExtensions: Set<String> = [
        "m3u", "m3u8", "pls"
    ]
    public static let mediaExtensions: Set<String> = videoExtensions.union(audioExtensions)
}

/// Parses WebDAV PROPFIND XML responses and fallback Apache/nginx HTML directory listings.
public enum WebDAVParser {
    public static func parsePropfindXML(_ data: Data, baseURL: URL, sourceKind: MediaSourceKind = .webdav) -> [RemoteDirectoryEntry] {
        let delegate = PropfindXMLDelegate(baseURL: baseURL, sourceKind: sourceKind)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.parse()
        return delegate.entries
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    public static func parseHTMLDirectory(_ html: String, baseURL: URL, sourceKind: MediaSourceKind = .networkURL) -> [RemoteDirectoryEntry] {
        guard let regex = try? NSRegularExpression(pattern: #"<a\s+[^>]*href=["']([^"'#?]+)["'][^>]*>"#, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: range)
        var seen = Set<String>()
        var results: [RemoteDirectoryEntry] = []

        for match in matches {
            guard let r = Range(match.range(at: 1), in: html) else { continue }
            let href = String(html[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            if href.isEmpty || href == "../" || href == "./" || href == "/" || href.hasPrefix("?") { continue }
            guard let resolved = URL(string: href, relativeTo: baseURL)?.absoluteURL else { continue }
            if resolved.standardized.path == baseURL.standardized.path { continue }
            if seen.contains(resolved.absoluteString) { continue }
            seen.insert(resolved.absoluteString)

            let isDir = href.hasSuffix("/")
            let name = resolved.lastPathComponent.removingPercentEncoding ?? resolved.lastPathComponent
            if name.isEmpty || name == "." || name == ".." { continue }
            let entry = RemoteDirectoryEntry(
                name: name,
                urlString: resolved.absoluteString,
                isDirectory: isDir,
                sizeBytes: nil,
                modifiedAt: nil,
                sourceKind: sourceKind
            )
            if isDir || entry.isMediaFile || entry.isSubtitleFile {
                results.append(entry)
            }
        }
        return results.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

private final class PropfindXMLDelegate: NSObject, XMLParserDelegate {
    let baseURL: URL
    let sourceKind: MediaSourceKind
    var entries: [RemoteDirectoryEntry] = []

    private var inResponse = false
    private var currentElement = ""
    private var currentText = ""
    private var href = ""
    private var displayName = ""
    private var isCollection = false
    private var contentLength: Int64?

    init(baseURL: URL, sourceKind: MediaSourceKind) {
        self.baseURL = baseURL
        self.sourceKind = sourceKind
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        currentElement = local
        currentText = ""
        if local == "response" {
            inResponse = true
            href = ""
            displayName = ""
            isCollection = false
            contentLength = nil
        } else if inResponse && local == "collection" {
            isCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if inResponse {
            switch local {
            case "href":
                if !trimmed.isEmpty { href = trimmed }
            case "displayname":
                if !trimmed.isEmpty { displayName = trimmed }
            case "getcontentlength":
                contentLength = Int64(trimmed)
            case "response":
                finalizeResponse()
                inResponse = false
            default:
                break
            }
        }
        currentText = ""
    }

    private func finalizeResponse() {
        guard !href.isEmpty else { return }
        guard let resolved = URL(string: href, relativeTo: baseURL)?.absoluteURL else { return }
        let basePath = normalizedPath(baseURL.path)
        let entryPath = normalizedPath(resolved.path)
        if basePath == entryPath { return }

        let fallbackName = resolved.lastPathComponent.removingPercentEncoding ?? resolved.lastPathComponent
        let finalName = displayName.isEmpty ? fallbackName : displayName
        if finalName.isEmpty || finalName.hasPrefix(".") { return }

        let entry = RemoteDirectoryEntry(
            name: finalName,
            urlString: resolved.absoluteString,
            isDirectory: isCollection || href.hasSuffix("/"),
            sizeBytes: contentLength,
            modifiedAt: nil,
            sourceKind: sourceKind
        )
        if entry.isDirectory || entry.isMediaFile || entry.isSubtitleFile {
            entries.append(entry)
        }
    }

    private func normalizedPath(_ path: String) -> String {
        let decoded = path.removingPercentEncoding ?? path
        if decoded.count > 1 && decoded.hasSuffix("/") {
            return String(decoded.dropLast())
        }
        return decoded
    }
}
