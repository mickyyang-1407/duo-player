import Foundation
import Network
import Observation
import UIKit

/// Streaming local HTTP upload server using Network.framework.
/// Hardened: parses headers once, streams request body straight to disk (no RAM OOM), enforces Content-Length & 4 GB cap,
/// protects uploads with a per-session 6-digit PIN, sanitizes filenames without overwriting existing files, and avoids cellular interfaces.
@MainActor
@Observable
public final class WiFiUploadServer {
    public static let shared = WiFiUploadServer()

    public var isRunning = false
    public var serverAddress: String?
    public var sessionPIN: String = ""
    public var uploadedFilesCount = 0
    public var lastUploadedName: String?
    public var lastStatusMessage: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.utuvo.duoplayer.wifiupload", qos: .utility)
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid
    nonisolated private static let maxUploadBytes: Int64 = 4_000_000_000 // 4 GB cap

    public init() {}

    public func start(port: UInt16 = 8080) {
        guard !isRunning else { return }
        let pin = String(format: "%06d", Int.random(in: 100000...999999))
        sessionPIN = pin
        lastStatusMessage = nil

        do {
            let nwPort = NWEndpoint.Port(rawValue: port) ?? 8080
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        let ip = Self.wifiIPv4Address() ?? "127.0.0.1"
                        self.serverAddress = "http://\(ip):\(port)"
                        self.lastStatusMessage = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.lastStatusMessage = error.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                        self.serverAddress = nil
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                guard let self else { conn.cancel(); return }
                self.handleConnection(conn, expectedPIN: pin)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            lastStatusMessage = error.localizedDescription
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        serverAddress = nil
        endBackgroundGrace()
    }

    public func beginBackgroundGraceIfNeeded() {
        guard isRunning, bgTaskID == .invalid else { return }
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "DuoPlayerWiFiUpload") { [weak self] in
            Task { @MainActor in
                self?.stop()
            }
        }
    }

    public func endBackgroundGrace() {
        if bgTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskID)
            bgTaskID = .invalid
        }
    }

    private final class UploadSessionState: @unchecked Sendable {
        var headerParsed = false
        var headerBuffer = Data()
        var contentLength: Int64 = 0
        var bytesWritten: Int64 = 0
        var tempURL: URL?
        var fileHandle: FileHandle?
        var targetFilename: String = "video.mp4"
    }

    nonisolated private func handleConnection(_ connection: NWConnection, expectedPIN: String) {
        connection.start(queue: queue)
        let state = UploadSessionState()
        receiveNextChunk(on: connection, state: state, expectedPIN: expectedPIN)
    }

    nonisolated private func receiveNextChunk(on connection: NWConnection, state: UploadSessionState, expectedPIN: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                Self.cleanupTemp(state)
                connection.cancel()
                return
            }

            if !state.headerParsed {
                if let data { state.headerBuffer.append(data) }
                // Reject abusive oversized headers (> 32 KB)
                if state.headerBuffer.count > 32 * 1024 {
                    self.sendResponse(connection, status: "431 Request Header Fields Too Large", contentType: "text/plain", body: Data("Header too large".utf8))
                    return
                }
                let sep = Data("\r\n\r\n".utf8)
                guard let sepRange = state.headerBuffer.range(of: sep) else {
                    if isComplete || error != nil { connection.cancel(); return }
                    self.receiveNextChunk(on: connection, state: state, expectedPIN: expectedPIN)
                    return
                }

                let headerData = state.headerBuffer[..<sepRange.lowerBound]
                let initialBody = Data(state.headerBuffer[sepRange.upperBound...])
                state.headerBuffer.removeAll(keepingCapacity: false)
                state.headerParsed = true

                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let lines = headerText.components(separatedBy: "\r\n")
                let requestLine = lines.first ?? ""

                if requestLine.hasPrefix("GET ") {
                    let html = Self.uploadPageHTML()
                    self.sendResponse(connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
                    return
                }

                if requestLine.hasPrefix("POST /upload") {
                    let providedPIN = Self.parseHeader("x-upload-pin", from: lines) ?? ""
                    guard providedPIN == expectedPIN else {
                        self.sendResponse(connection, status: "403 Forbidden", contentType: "application/json", body: Data("{\"error\":\"invalid_pin\"}".utf8))
                        return
                    }
                    if Self.parseHeader("transfer-encoding", from: lines)?.lowercased().contains("chunked") == true {
                        self.sendResponse(connection, status: "411 Length Required", contentType: "application/json", body: Data("{\"error\":\"chunked_not_supported\"}".utf8))
                        return
                    }
                    guard let clString = Self.parseHeader("content-length", from: lines),
                          let cl = Int64(clString), cl > 0 else {
                        self.sendResponse(connection, status: "411 Length Required", contentType: "application/json", body: Data("{\"error\":\"missing_length\"}".utf8))
                        return
                    }
                    guard cl <= Self.maxUploadBytes else {
                        self.sendResponse(connection, status: "413 Payload Too Large", contentType: "application/json", body: Data("{\"error\":\"too_large\"}".utf8))
                        return
                    }
                    state.contentLength = cl
                    state.targetFilename = Self.parseFilename(from: requestLine, headers: lines)

                    let tmp = FileManager.default.temporaryDirectory
                        .appendingPathComponent("duo-upload-\(UUID().uuidString).part")
                    FileManager.default.createFile(atPath: tmp.path, contents: nil)
                    guard let handle = try? FileHandle(forWritingTo: tmp) else {
                        self.sendResponse(connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"error\":\"io\"}".utf8))
                        return
                    }
                    state.tempURL = tmp
                    state.fileHandle = handle

                    if !initialBody.isEmpty {
                        Self.appendBody(initialBody, state: state)
                    }
                    if state.bytesWritten >= state.contentLength {
                        self.finalizeUpload(connection, state: state)
                        return
                    }
                    if isComplete || error != nil {
                        Self.cleanupTemp(state)
                        self.sendResponse(connection, status: "400 Bad Request", contentType: "application/json", body: Data("{\"error\":\"incomplete\"}".utf8))
                        return
                    }
                    self.receiveNextChunk(on: connection, state: state, expectedPIN: expectedPIN)
                    return
                }

                self.sendResponse(connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
                return
            }

            // Streaming body chunk straight to disk
            if let data, !data.isEmpty {
                Self.appendBody(data, state: state)
            }
            if state.bytesWritten > Self.maxUploadBytes {
                Self.cleanupTemp(state)
                self.sendResponse(connection, status: "413 Payload Too Large", contentType: "application/json", body: Data("{\"error\":\"too_large\"}".utf8))
                return
            }
            if state.bytesWritten >= state.contentLength {
                self.finalizeUpload(connection, state: state)
                return
            }
            if isComplete || error != nil {
                Self.cleanupTemp(state)
                self.sendResponse(connection, status: "400 Bad Request", contentType: "application/json", body: Data("{\"error\":\"incomplete\"}".utf8))
                return
            }
            self.receiveNextChunk(on: connection, state: state, expectedPIN: expectedPIN)
        }
    }

    nonisolated private static func appendBody(_ chunk: Data, state: UploadSessionState) {
        let remaining = max(0, state.contentLength - state.bytesWritten)
        let slice = Int64(chunk.count) > remaining ? chunk.prefix(Int(remaining)) : chunk
        try? state.fileHandle?.write(contentsOf: slice)
        state.bytesWritten += Int64(slice.count)
    }

    nonisolated private func finalizeUpload(_ connection: NWConnection, state: UploadSessionState) {
        try? state.fileHandle?.close()
        state.fileHandle = nil
        guard let tempURL = state.tempURL else {
            sendResponse(connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"error\":\"missing_tmp\"}".utf8))
            return
        }
        state.tempURL = nil

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeName = LocalLibraryService.sanitizedFilename(state.targetFilename)
        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: safeName)
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        var dest = docs.appendingPathComponent(safeName)
        var n = 1
        while fm.fileExists(atPath: dest.path) {
            let candidate = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            dest = docs.appendingPathComponent(candidate)
            n += 1
        }
        do {
            try fm.moveItem(at: tempURL, to: dest)
            let savedName = dest.lastPathComponent
            Task { @MainActor [weak self] in
                self?.uploadedFilesCount += 1
                self?.lastUploadedName = savedName
                LocalLibraryService.shared.refresh()
            }
            sendResponse(connection, status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true}".utf8))
        } catch {
            try? fm.removeItem(at: tempURL)
            Task { @MainActor [weak self] in
                self?.lastStatusMessage = error.localizedDescription
            }
            sendResponse(connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"error\":\"move_failed\"}".utf8))
        }
    }

    nonisolated private static func cleanupTemp(_ state: UploadSessionState) {
        try? state.fileHandle?.close()
        state.fileHandle = nil
        if let tmp = state.tempURL {
            try? FileManager.default.removeItem(at: tmp)
            state.tempURL = nil
        }
    }

    nonisolated private func sendResponse(_ connection: NWConnection, status: String, contentType: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private static func parseHeader(_ name: String, from lines: [String]) -> String? {
        let target = name.lowercased() + ":"
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix(target) {
                return line.dropFirst(target.count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    nonisolated private static func parseFilename(from requestLine: String, headers: [String]) -> String {
        if let raw = parseHeader("x-file-name", from: headers) {
            return raw.removingPercentEncoding ?? raw
        }
        return "video.mp4"
    }

    /// Returns active Wi-Fi IPv4 (en0/en1 only — never cellular pdp_ip0).
    nonisolated private static func wifiIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let addrPtr = iface.ifa_addr else { continue }
            guard addrPtr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            if name == "en0" || name == "en1" {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addrPtr, socklen_t(addrPtr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: hostname)
                if name == "en0" { break }
            }
        }
        return address
    }

    nonisolated private static func uploadPageHTML() -> String {
        """
        <!doctype html>
        <html lang="zh-Hant">
        <head>
        <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>DuoPlayer Wi-Fi 傳檔</title>
        <style>
          body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#06070A;color:#F4F7FB;font-family:-apple-system,BlinkMacSystemFont,sans-serif}
          .card{width:min(520px,90vw);padding:32px;border-radius:20px;background:#11141B;border:1px solid rgba(255,255,255,.1);text-align:center}
          h1{margin:0 0 8px;font-size:24px} p{color:#9FB1C9;font-size:14px}
          .pin{width:180px;margin:14px auto;padding:12px;font-size:22px;letter-spacing:4px;text-align:center;border-radius:12px;border:1px solid rgba(255,255,255,.18);background:#1B1F2A;color:#fff}
          .drop{display:block;margin:18px 0;padding:40px 18px;border:2px dashed #38BDF8;border-radius:16px;background:rgba(56,189,248,.06);cursor:pointer}
          input[type=file]{display:none} #status{margin-top:14px;font-size:14px;color:#34D399}
          progress{width:100%;height:8px;margin-top:10px;display:none}
        </style>
        </head>
        <body>
        <div class="card">
          <h1>DuoPlayer Wi-Fi 傳檔</h1>
          <p>請輸入手機上顯示的 6 位數驗證碼，再拖放影片或字幕</p>
          <input class="pin" id="pin" maxlength="6" placeholder="000000" inputmode="numeric">
          <label class="drop" id="drop">點擊選擇或拖放檔案<input id="file" type="file" multiple></label>
          <progress id="bar" max="100" value="0"></progress>
          <div id="status"></div>
        </div>
        <script>
        const input=document.getElementById('file'), drop=document.getElementById('drop'),
              status=document.getElementById('status'), pin=document.getElementById('pin'),
              bar=document.getElementById('bar');
        function uploadOne(f){
          return new Promise((resolve,reject)=>{
            const xhr=new XMLHttpRequest();
            xhr.open('POST','/upload');
            xhr.setRequestHeader('X-File-Name',encodeURIComponent(f.name));
            xhr.setRequestHeader('X-Upload-PIN',pin.value.trim());
            bar.style.display='block';
            xhr.upload.onprogress=e=>{if(e.lengthComputable)bar.value=Math.round(e.loaded/e.total*100);};
            xhr.onload=()=>{xhr.status===200?resolve():reject(xhr.status);};
            xhr.onerror=()=>reject('network');
            xhr.send(f);
          });
        }
        async function uploadFiles(files){
          if(pin.value.trim().length<6){status.style.color='#F87171';status.textContent='請先輸入 6 位數驗證碼';return;}
          for(const f of files){
            status.style.color='#38BDF8';status.textContent='上傳中：'+f.name;
            try{await uploadOne(f);status.style.color='#34D399';status.textContent='已完成：'+f.name;}
            catch(err){status.style.color='#F87171';status.textContent='失敗 ('+err+')：'+f.name;}
          }
          bar.style.display='none';
        }
        input.addEventListener('change',()=>uploadFiles(input.files));
        drop.addEventListener('dragover',e=>e.preventDefault());
        drop.addEventListener('drop',e=>{e.preventDefault();uploadFiles(e.dataTransfer.files);});
        </script>
        </body></html>
        """
    }
}
