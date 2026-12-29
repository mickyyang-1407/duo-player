import XCTest
@testable import DuoPlayer

final class DuoPlayerTests: XCTestCase {

    // MARK: - M3U IPTV Parser

    func testM3UParserParsesMetadataAndVLCOptions() {
        let m3u = """
        #EXTM3U
        #EXTINF:-1 tvg-name="News HD" tvg-logo="https://example.com/news.png" group-title="News",國際新聞台
        #EXTVLCOPT:http-user-agent=DuoAgent/1.0
        #EXTVLCOPT:http-referrer=https://example.com/
        https://stream.example.com/live/news.m3u8
        #EXTINF:120 group-title="Movies",Demo Movie
        https://cdn.example.com/movies/demo.mp4
        """
        let items = M3UParser.parse(m3u)
        XCTAssertEqual(items.count, 2)

        XCTAssertEqual(items[0].title, "國際新聞台")
        XCTAssertEqual(items[0].groupTitle, "News")
        XCTAssertEqual(items[0].artworkURLString, "https://example.com/news.png")
        XCTAssertEqual(items[0].customUserAgent, "DuoAgent/1.0")
        XCTAssertEqual(items[0].customReferer, "https://example.com/")
        XCTAssertTrue(items[0].isLiveStream)

        XCTAssertEqual(items[1].title, "Demo Movie")
        XCTAssertEqual(items[1].groupTitle, "Movies")
        XCTAssertEqual(items[1].durationSeconds, 120)
        XCTAssertFalse(items[1].isLiveStream)
    }

    func testM3UParserHandlesEmptyOrMalformedInput() {
        XCTAssertTrue(M3UParser.parse("").isEmpty)
        XCTAssertTrue(M3UParser.parse("#EXTM3U\n#EXTINF:-1,MissingURL").isEmpty)
    }

    // MARK: - WebDAV XML & HTML Directory Parsers

    func testWebDAVPropfindXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/movies/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/movies/SciFi/</D:href>
            <D:propstat><D:prop><D:displayname>SciFi</D:displayname><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/movies/demo.mkv</D:href>
            <D:propstat><D:prop><D:displayname>demo.mkv</D:displayname><D:getcontentlength>4096</D:getcontentlength><D:resourcetype/></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/movies/readme.txt</D:href>
            <D:propstat><D:prop><D:displayname>readme.txt</D:displayname><D:resourcetype/></D:prop></D:propstat>
          </D:response>
        </D:multistatus>
        """
        let base = URL(string: "https://nas.local/movies/")!
        let entries = WebDAVParser.parsePropfindXML(Data(xml.utf8), baseURL: base)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertEqual(entries[0].name, "SciFi")
        XCTAssertFalse(entries[1].isDirectory)
        XCTAssertEqual(entries[1].name, "demo.mkv")
        XCTAssertEqual(entries[1].sizeBytes, 4096)
    }

    func testHTMLDirectoryParsing() {
        let html = """
        <html><body>
        <a href="../">../</a>
        <a href="Season1/">Season1/</a>
        <a href="ep01.mp4">ep01.mp4</a>
        <a href="ep01.zh-Hant.srt">ep01.zh-Hant.srt</a>
        <a href="ignore.pdf">ignore.pdf</a>
        </body></html>
        """
        let base = URL(string: "http://192.168.1.5/shows/")!
        let entries = WebDAVParser.parseHTMLDirectory(html, baseURL: base)
        XCTAssertEqual(entries.map(\.name), ["Season1", "ep01.mp4", "ep01.zh-Hant.srt"])
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertTrue(entries[1].isMediaFile)
        XCTAssertTrue(entries[2].isSubtitleFile)
    }

    // MARK: - iPhone Duo Geometry & Hinge Clearance

    func testDuoGeometryBreakPoints() {
        // Cover screen (< 600 wide)
        XCTAssertEqual(
            DuoGeometry.classify(windowSize: CGSize(width: 466, height: 678), divisionRect: nil, isPartiallyOpen: false),
            .compactSingle
        )
        // Unfolded portrait (600..839)
        XCTAssertEqual(
            DuoGeometry.classify(windowSize: CGSize(width: 669, height: 951), divisionRect: nil, isPartiallyOpen: false),
            .expandedPortrait
        )
        // Unfolded landscape (>= 840 wide and >= 480 tall)
        XCTAssertEqual(
            DuoGeometry.classify(windowSize: CGSize(width: 951, height: 669), divisionRect: nil, isPartiallyOpen: false),
            .expandedLandscape
        )
        // Short landscape phone (< 480 tall) stays single
        XCTAssertEqual(
            DuoGeometry.classify(windowSize: CGSize(width: 874, height: 402), divisionRect: nil, isPartiallyOpen: false),
            .compactSingle
        )
    }

    func testTabletopAndBookHingeClearance() {
        let horizHinge = CGRect(x: 0, y: 320, width: 951, height: 28)
        let modeT = DuoGeometry.classify(windowSize: CGSize(width: 951, height: 669), divisionRect: horizHinge, isPartiallyOpen: true)
        guard case .tabletop(let tRect) = modeT else {
            return XCTFail("Expected tabletop mode")
        }
        XCTAssertGreaterThanOrEqual(tRect.height, DuoGeometry.minimumHingeClearance)
        let splits = DuoGeometry.tabletopSplits(totalHeight: 669, hingeRect: tRect)
        XCTAssertEqual(splits.upper + splits.gap + splits.lower, 669)
        XCTAssertGreaterThanOrEqual(splits.gap, 40)

        let vertHinge = CGRect(x: 462, y: 0, width: 26, height: 669)
        let modeB = DuoGeometry.classify(windowSize: CGSize(width: 951, height: 669), divisionRect: vertHinge, isPartiallyOpen: true)
        guard case .book(let bRect) = modeB else {
            return XCTFail("Expected book mode")
        }
        XCTAssertGreaterThanOrEqual(bRect.width, DuoGeometry.minimumHingeClearance)
        let bSplits = DuoGeometry.bookSplits(totalWidth: 951, hingeRect: bRect)
        XCTAssertEqual(bSplits.leading + bSplits.gap + bSplits.trailing, 951)
    }

    // MARK: - Persistence & Secret Isolation

    @MainActor
    func testAppDataStoreDoesNotPersistPasswordsInJSON() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("duo-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = AppDataStore(storeURL: tempURL)
        let server = NetworkServerProfile(
            name: "Home NAS",
            protocolKind: .smb,
            host: "192.168.1.10",
            username: "micky"
        )
        store.addOrUpdateServer(server, password: "SUPER_SECRET_TEST_PW_999")
        store.saveNow()

        let jsonText = try String(contentsOf: tempURL, encoding: .utf8)
        XCTAssertFalse(jsonText.contains("SUPER_SECRET_TEST_PW_999"), "Password must never appear in state JSON")
        KeychainCredentialStore.shared.deleteSecret(forKey: "server:\(server.id)")
    }

    func testTimeFormatter() {
        XCTAssertEqual(TimeFormatter.string(from: 0), "00:00")
        XCTAssertEqual(TimeFormatter.string(from: 65), "01:05")
        XCTAssertEqual(TimeFormatter.string(from: 3723), "1:02:03")
        XCTAssertEqual(TimeFormatter.string(from: -5), "00:00")
    }

    func testM3UParserEXTGRPAndStableID() {
        let m3uA = """
        #EXTM3U
        #EXTINF:-1,Channel A
        #EXTGRP:Sports
        https://stream.example.com/a.m3u8
        #EXTINF:-1,Channel B
        https://stream.example.com/b.m3u8
        """
        let m3uB = """
        #EXTM3U
        #EXTINF:-1,Channel B
        https://stream.example.com/b.m3u8
        #EXTINF:-1,Channel A
        #EXTGRP:Sports
        https://stream.example.com/a.m3u8
        """
        let parsedA = M3UParser.parse(m3uA, defaultGroup: "Uncategorized")
        let parsedB = M3UParser.parse(m3uB, defaultGroup: "Uncategorized")
        XCTAssertEqual(parsedA.count, 2)
        XCTAssertEqual(parsedA[0].groupTitle, "Sports")
        XCTAssertEqual(parsedA[0].id, parsedB[1].id, "IPTV item ID must remain stable when playlist order changes")
        XCTAssertEqual(parsedA[1].id, parsedB[0].id)
    }

    func testSanitizedFilenameBlocksTraversalAndNulls() {
        XCTAssertEqual(LocalLibraryService.sanitizedFilename("../../etc/passwd.mp4"), "passwd.mp4")
        XCTAssertEqual(LocalLibraryService.sanitizedFilename("..\\bad\\clip\0.mkv"), "clip.mkv")
        let hidden = LocalLibraryService.sanitizedFilename("...hidden")
        XCTAssertFalse(hidden.hasPrefix("."))
        XCTAssertFalse(hidden.contains("/"))
        let empty = LocalLibraryService.sanitizedFilename("   ")
        XCTAssertTrue(empty.hasSuffix(".mp4"))
    }

    func testURLWithCredentials() {
        let sftpURL = URL(string: "sftp://nas.local:22/movies/")!
        let authed = NetworkBrowserService.urlWithCredentials(url: sftpURL, username: "micky", password: "pw", sourceKind: .sftp)
        XCTAssertEqual(URLComponents(url: authed, resolvingAgainstBaseURL: false)?.user, "micky")
        XCTAssertEqual(URLComponents(url: authed, resolvingAgainstBaseURL: false)?.password, "pw")

        let smbURL = URL(string: "smb://nas.local/share/")!
        let authedSMB = NetworkBrowserService.urlWithCredentials(url: smbURL, username: "DOMAIN\\micky", password: "p@w#1", sourceKind: .smb)
        XCTAssertEqual(URLComponents(url: authedSMB, resolvingAgainstBaseURL: false)?.user, "micky")
        XCTAssertEqual(URLComponents(url: authedSMB, resolvingAgainstBaseURL: false)?.password, "p@w#1")

        let (dom, usr) = NetworkBrowserService.parseCredentialDomain("WORKGROUP\\micky")
        XCTAssertEqual(dom, "WORKGROUP")
        XCTAssertEqual(usr, "micky")

        XCTAssertTrue(NetworkBrowserService.shouldHideSMBEntry(name: "IPC$", isRootShareList: true))
        XCTAssertTrue(NetworkBrowserService.shouldHideSMBEntry(name: ".DS_Store", isRootShareList: false))
        XCTAssertFalse(NetworkBrowserService.shouldHideSMBEntry(name: "Movies", isRootShareList: true))
        XCTAssertEqual(NetworkBrowserService.fallbackBonjourHostname(name: "Micky MBP 16", domain: "local."), "Micky-MBP-16.local")
    }

    func testSMBHostNormalizationIPv4AndRedaction() {
        XCTAssertEqual(NetworkServerProfile.normalizedHost("Mac Studio.local"), "Mac-Studio.local")
        XCTAssertEqual(NetworkServerProfile.normalizedHost("smb://192.168.1.50/"), "192.168.1.50")
        XCTAssertEqual(NetworkServerProfile.normalizedHost("192.168.1.50/Movies"), "192.168.1.50")

        let profile = NetworkServerProfile(
            name: "M3",
            protocolKind: .smb,
            host: "Mac Studio.local"
        )
        XCTAssertEqual(profile.host, "Mac-Studio.local")
        XCTAssertNotNil(profile.baseURL)
        XCTAssertEqual(profile.baseURL?.host, "Mac-Studio.local")

        XCTAssertTrue(NetworkBrowserService.isIPv4Address("192.168.1.50"))
        XCTAssertFalse(NetworkBrowserService.isIPv4Address("Mac-Studio.local"))
        XCTAssertFalse(NetworkBrowserService.isIPv4Address("fe80::1"))

        let redacted = NetworkBrowserService.redactDiagnostic(
            "Failed smb://micky:SuperSecret!@192.168.1.50/ pwd=SuperSecret!",
            secret: "SuperSecret!"
        )
        XCTAssertFalse(redacted.contains("SuperSecret!"))
        XCTAssertTrue(redacted.contains("smb://***@192.168.1.50/"))
        XCTAssertTrue(redacted.contains("pwd=***"))
    }

    func testSubtitleCueParserSRTAndBinarySearch() {
        let srt = """
        1
        00:00:00,500 --> 00:00:03,000
        <i>第一句對白</i>

        2
        00:00:04,000 --> 00:00:07,500
        第二句對白
        """
        let cues = SubtitleCueParser.parse(from: srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "第一句對白")
        XCTAssertEqual(SubtitleCueParser.activeCueIndex(in: cues, at: 1.2), 0)
        XCTAssertEqual(SubtitleCueParser.activeCueIndex(in: cues, at: 5.0), 1)
        XCTAssertNil(SubtitleCueParser.activeCueIndex(in: cues, at: 10.0))
    }

    func testSubtitleCueParserWebVTTAndBig5Decode() {
        let vtt = """
        WEBVTT

        00:01.000 --> 00:04.250 align:middle
        Hello VTT
        """
        let cues = SubtitleCueParser.parse(from: vtt)
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues[0].startSeconds, 1.0, accuracy: 0.01)
        XCTAssertEqual(cues[0].text, "Hello VTT")

        // Big5 encoding bytes for "中文" (0xA4 0xA4 0xA4 0xE5)
        let big5Bytes = Data([0xA4, 0xA4, 0xA4, 0xE5])
        let (decoded, detected) = SubtitleCueParser.decodeText(from: big5Bytes, preferred: .auto)
        XCTAssertEqual(decoded, "中文")
        XCTAssertEqual(detected, .big5)
    }
}
