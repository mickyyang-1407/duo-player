import Foundation

public struct SubtitleCue: Identifiable, Equatable, Sendable {
    public var id: Int
    public var startSeconds: Double
    public var endSeconds: Double
    public var text: String
}

public enum SubtitleTextEncoding: String, CaseIterable, Identifiable, Sendable {
    case auto
    case utf8
    case big5
    case gb18030
    case shiftJIS
    case eucKR
    case isoLatin1

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .utf8: return "UTF-8"
        case .big5: return "Big5"
        case .gb18030: return "GB18030"
        case .shiftJIS: return "Shift-JIS"
        case .eucKR: return "EUC-KR"
        case .isoLatin1: return "Latin-1"
        }
    }

    public var stringEncoding: String.Encoding? {
        switch self {
        case .auto: return nil
        case .utf8: return .utf8
        case .big5:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        case .gb18030:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        case .shiftJIS: return .shiftJIS
        case .eucKR:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        case .isoLatin1: return .isoLatin1
        }
    }
}

/// Decodes SRT/VTT files with Asian encoding auto-detection (Big5/GB18030/Shift-JIS/EUC-KR)
/// and provides fast cue lookup for interactive tap-to-seek subtitle transcripts.
public enum SubtitleCueParser {
    public static func decodeText(from data: Data, preferred: SubtitleTextEncoding = .auto) -> (text: String, detected: SubtitleTextEncoding) {
        if let explicit = preferred.stringEncoding {
            if let str = String(data: data, encoding: explicit) {
                return (stripBOM(str), preferred)
            }
        }
        // Check UTF-8 (handles BOM and valid multibyte UTF-8 cleanly)
        if let utf8 = String(data: data, encoding: .utf8) {
            return (stripBOM(utf8), .utf8)
        }
        // Heuristic fallback order for Traditional/Simplified Chinese, Japanese, Korean
        let candidates: [SubtitleTextEncoding] = [.big5, .gb18030, .shiftJIS, .eucKR, .isoLatin1]
        for enc in candidates {
            if let strEnc = enc.stringEncoding, let decoded = String(data: data, encoding: strEnc) {
                return (stripBOM(decoded), enc)
            }
        }
        return (String(decoding: data, as: UTF8.self), .utf8)
    }

    public static func writeUTF8TempCopy(from sourceURL: URL, preferred: SubtitleTextEncoding = .auto) -> URL? {
        guard let data = try? Data(contentsOf: sourceURL) else { return nil }
        let (text, _) = decodeText(from: data, preferred: preferred)
        let ext = sourceURL.pathExtension.isEmpty ? "srt" : sourceURL.pathExtension
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("duo-sub-\(UUID().uuidString).\(ext)")
        do {
            try text.write(to: out, atomically: true, encoding: .utf8)
            return out
        } catch {
            return nil
        }
    }

    public static func parse(from rawText: String) -> [SubtitleCue] {
        let normalized = stripBOM(rawText)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        var nextID = 0

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].uppercased().hasPrefix("WEBVTT") || lines[0].uppercased().hasPrefix("NOTE") { continue }

            guard let timeLineIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeParts = lines[timeLineIdx].components(separatedBy: "-->")
            let endToken = timeParts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first ?? ""
            guard timeParts.count >= 2,
                  let start = parseTimestamp(timeParts[0]),
                  let end = parseTimestamp(endToken) else {
                continue
            }

            let textLines = lines.dropFirst(timeLineIdx + 1)
            let rawDialogue = textLines.joined(separator: "\n")
            let cleaned = stripHTMLTags(rawDialogue).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            cues.append(SubtitleCue(id: nextID, startSeconds: start, endSeconds: max(start, end), text: cleaned))
            nextID += 1
        }
        return cues.sorted { $0.startSeconds < $1.startSeconds }
    }

    public static func loadCues(from url: URL, preferred: SubtitleTextEncoding = .auto) -> (cues: [SubtitleCue], detected: SubtitleTextEncoding) {
        guard let data = try? Data(contentsOf: url) else { return ([], .auto) }
        let (text, enc) = decodeText(from: data, preferred: preferred)
        return (parse(from: text), enc)
    }

    /// Binary search for the active cue index at a given playback timestamp.
    public static func activeCueIndex(in cues: [SubtitleCue], at seconds: Double) -> Int? {
        guard !cues.isEmpty else { return nil }
        var low = 0
        var high = cues.count - 1
        var best: Int?
        while low <= high {
            let mid = (low + high) / 2
            let cue = cues[mid]
            if seconds < cue.startSeconds {
                high = mid - 1
            } else if seconds > cue.endSeconds {
                best = mid
                low = mid + 1
            } else {
                return mid
            }
        }
        if let best, abs(seconds - cues[best].endSeconds) <= 0.3 {
            return best
        }
        return nil
    }

    public static func parseTimestamp(_ raw: String) -> Double? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = trimmed.components(separatedBy: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        if parts.count == 3 {
            guard let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) else { return nil }
            return h * 3600 + m * 60 + s
        } else {
            guard let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
            return m * 60 + s
        }
    }

    private static func stripBOM(_ s: String) -> String {
        s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    private static func stripHTMLTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{\\\\[^}]+\\}", with: "", options: .regularExpression)
    }
}
