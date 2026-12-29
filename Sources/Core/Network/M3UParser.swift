import Foundation
import CryptoKit

/// Parses #EXTM3U / #EXTINF IPTV playlists including tvg-name, tvg-logo, group-title, #EXTGRP, and #EXTVLCOPT headers.
public enum M3UParser {
    public static func parse(_ rawText: String, defaultGroup: String? = nil) -> [MediaItem] {
        let fallbackGroup = defaultGroup ?? String(localized: "network.iptv.uncategorized")
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var items: [MediaItem] = []
        var pendingTitle: String?
        var pendingGroup: String?
        var pendingLogo: String?
        var pendingUserAgent: String?
        var pendingReferer: String?
        var pendingDuration: Double = -1

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF:") {
                let info = String(line.dropFirst("#EXTINF:".count))
                pendingDuration = parseDuration(from: info)
                pendingLogo = parseAttribute(named: "tvg-logo", in: info)
                pendingGroup = parseAttribute(named: "group-title", in: info)
                let tvgName = parseAttribute(named: "tvg-name", in: info)
                if let commaIdx = findTitleComma(in: info) {
                    let after = info[info.index(after: commaIdx)...].trimmingCharacters(in: .whitespaces)
                    pendingTitle = after.isEmpty ? tvgName : after
                } else {
                    pendingTitle = tvgName
                }
            } else if line.hasPrefix("#EXTGRP:") {
                let grp = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !grp.isEmpty { pendingGroup = grp }
            } else if line.hasPrefix("#EXTVLCOPT:") {
                let opt = String(line.dropFirst("#EXTVLCOPT:".count))
                let lower = opt.lowercased()
                if lower.hasPrefix("http-user-agent=") {
                    pendingUserAgent = String(opt.dropFirst("http-user-agent=".count))
                } else if lower.hasPrefix("http-referrer=") {
                    pendingReferer = String(opt.dropFirst("http-referrer=".count))
                } else if lower.hasPrefix("http-referer=") {
                    pendingReferer = String(opt.dropFirst("http-referer=".count))
                }
            } else if line.hasPrefix("#") {
                continue
            } else if isLikelyStreamURL(line) {
                let fallbackTitle = URL(string: line)?.lastPathComponent.removingPercentEncoding ?? "Channel \(items.count + 1)"
                let title = (pendingTitle?.isEmpty == false ? pendingTitle! : fallbackTitle)
                let group = (pendingGroup?.isEmpty == false ? pendingGroup! : fallbackGroup)
                let isLive = pendingDuration <= 0 || line.lowercased().contains(".m3u8")
                let stableHash = SHA256.hash(data: Data(line.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
                items.append(
                    MediaItem(
                        id: "iptv:\(stableHash)",
                        title: title,
                        urlString: line,
                        sourceKind: .iptvChannel,
                        groupTitle: group,
                        artworkURLString: pendingLogo,
                        durationSeconds: max(0, pendingDuration),
                        customUserAgent: pendingUserAgent,
                        customReferer: pendingReferer,
                        isLiveStream: isLive
                    )
                )
                pendingTitle = nil
                pendingGroup = nil
                pendingLogo = nil
                pendingUserAgent = nil
                pendingReferer = nil
                pendingDuration = -1
            }
        }
        return items
    }

    private static func isLikelyStreamURL(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.hasPrefix("http://") ||
            lower.hasPrefix("https://") ||
            lower.hasPrefix("rtsp://") ||
            lower.hasPrefix("rtmp://") ||
            lower.hasPrefix("udp://") ||
            lower.hasPrefix("mms://") ||
            lower.hasPrefix("smb://")
    }

    private static func parseDuration(from info: String) -> Double {
        let prefix = info.prefix(while: { $0.isNumber || $0 == "-" || $0 == "." })
        return Double(prefix) ?? -1
    }

    private static func parseAttribute(named name: String, in text: String) -> String? {
        let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"="([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let value = String(text[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func findTitleComma(in text: String) -> String.Index? {
        var inQuotes = false
        for idx in text.indices {
            let ch = text[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                return idx
            }
        }
        return nil
    }
}
