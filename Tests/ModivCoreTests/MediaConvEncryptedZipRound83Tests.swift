import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MediaConvEncryptedZipRound83Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-r83-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testZipArgumentsNeverExposeSecretFlag() {
        let encArgs = MediaArchiveCryptoProcess.zipCreateArguments(
            stagingPath: "/tmp/out.zip",
            folderName: "Sample",
            encrypted: true
        )
        XCTAssertTrue(encArgs.contains("-e"))
        XCTAssertFalse(encArgs.contains("-P"))

        let plainArgs = MediaArchiveCryptoProcess.zipCreateArguments(
            stagingPath: "/tmp/out.zip",
            folderName: "Sample",
            encrypted: false
        )
        XCTAssertFalse(plainArgs.contains("-e"))
        XCTAssertFalse(plainArgs.contains("-P"))

        let extractArgs = MediaArchiveCryptoProcess.unzipExtractArguments(
            archivePath: "/tmp/in.zip",
            destinationPath: "/tmp/dest"
        )
        XCTAssertFalse(extractArgs.contains("-P"))

        let testArgs = MediaArchiveCryptoProcess.unzipTestArguments(archivePath: "/tmp/in.zip")
        XCTAssertFalse(testArgs.contains("-P"))
    }

    func testPromptAndWrongSecretDetection() {
        XCTAssertTrue(MediaArchiveCryptoProcess.isPasswordPrompt("Enter password: "))
        XCTAssertTrue(MediaArchiveCryptoProcess.isPasswordPrompt("Verify password:"))
        XCTAssertFalse(MediaArchiveCryptoProcess.isPasswordPrompt("adding: file.txt"))
        XCTAssertTrue(MediaArchiveCryptoProcess.isRetryPrompt("password incorrect--reenter: "))
        XCTAssertTrue(MediaArchiveCryptoProcess.isAcceptableSecret("한글 암호 1"))
        XCTAssertFalse(MediaArchiveCryptoProcess.isAcceptableSecret("a\u{3}b"))
        XCTAssertFalse(MediaArchiveCryptoProcess.isAcceptableSecret(String(repeating: "a", count: 80)))

        XCTAssertTrue(MediaArchiveCryptoProcess.isWrongPasswordOutput("skipping: file.txt  incorrect password"))
        XCTAssertTrue(MediaArchiveCryptoProcess.isWrongPasswordOutput("bad password"))
        XCTAssertFalse(MediaArchiveCryptoProcess.isWrongPasswordOutput("No errors detected"))

        let sanitized = MediaArchiveCryptoProcess.sanitizeOutput("msg my-pass-123 end", redacting: "my-pass-123")
        XCTAssertFalse(sanitized.contains("my-pass-123"))
    }

    func testZeroedUTF8BufferPassesExactBytes() {
        let result = MediaArchiveCryptoProcess.withZeroedUTF8Buffer("hello-zip") { buf in
            String(decoding: buf, as: UTF8.self)
        }
        XCTAssertEqual(result, "hello-zip")
    }

    func testEncryptedZipInspectionHonorsAllowEncryptedAndSecurityChecks() throws {
        let encZip = tempRoot.appendingPathComponent("enc.zip")
        try makeSyntheticZip(
            at: encZip,
            entries: [SyntheticEntry(name: "doc.txt", flags: 0x0001, method: 8, compSize: 12, uncompSize: 100)]
        )

        let blockedReport = ZipCentralDirectoryInspector.inspect(archiveURL: encZip)
        XCTAssertEqual(blockedReport.status, .encrypted)
        XCTAssertEqual(blockedReport.blockingError, .archiveEncrypted)
        XCTAssertTrue(blockedReport.isSafeToExtractWithPassword)
        XCTAssertFalse(blockedReport.hasAESEncryption)

        let allowedReport = ZipCentralDirectoryInspector.inspect(archiveURL: encZip, allowEncrypted: true)
        XCTAssertEqual(allowedReport.status, .safe)
        XCTAssertNil(allowedReport.blockingError)

        // 경로 탈출
        let traversalZip = tempRoot.appendingPathComponent("enc-traversal.zip")
        try makeSyntheticZip(
            at: traversalZip,
            entries: [SyntheticEntry(name: "../evil.txt", flags: 0x0001, method: 8, compSize: 12, uncompSize: 100)]
        )
        let traversalReport = ZipCentralDirectoryInspector.inspect(archiveURL: traversalZip, allowEncrypted: true)
        XCTAssertEqual(traversalReport.status, .unsafePath(["../evil.txt"]))

        // 심볼릭 링크
        let symlinkZip = tempRoot.appendingPathComponent("enc-symlink.zip")
        try makeSyntheticZip(
            at: symlinkZip,
            entries: [SyntheticEntry(name: "link", flags: 0x0001, method: 0, compSize: 8, uncompSize: 8, externalAttr: 0xA1FF_0000)]
        )
        let symlinkReport = ZipCentralDirectoryInspector.inspect(archiveURL: symlinkZip, allowEncrypted: true)
        XCTAssertEqual(symlinkReport.status, .containsSymlinks(["link"]))

        // 압축 폭탄
        let bombZip = tempRoot.appendingPathComponent("enc-bomb.zip")
        try makeSyntheticZip(
            at: bombZip,
            entries: [SyntheticEntry(name: "huge.bin", flags: 0x0001, method: 8, compSize: 100, uncompSize: 50 * 1024 * 1024)]
        )
        let bombReport = ZipCentralDirectoryInspector.inspect(archiveURL: bombZip, allowEncrypted: true)
        if case .bombDetected(.suspiciousCompressionRatio) = bombReport.status {
            // expected
        } else {
            XCTFail("Expected compression ratio bomb, got \(bombReport.status)")
        }
    }

    func testWinZipAESDetection() throws {
        let aesMethodZip = tempRoot.appendingPathComponent("aes-method.zip")
        try makeSyntheticZip(
            at: aesMethodZip,
            entries: [SyntheticEntry(name: "secret.txt", flags: 0x0001, method: 99, compSize: 24, uncompSize: 64)]
        )
        let report1 = ZipCentralDirectoryInspector.inspect(archiveURL: aesMethodZip, allowEncrypted: true)
        XCTAssertTrue(report1.hasAESEncryption)
        XCTAssertEqual(report1.status, .unsupportedEncryption("WinZip AES"))
        XCTAssertEqual(report1.blockingError, .archiveEncryptionUnsupported("WinZip AES"))

        // Extra field 0x9901 (WinZip AES)
        var extra = Data()
        appendUInt16(0x9901, to: &extra)
        appendUInt16(7, to: &extra)
        extra.append(contentsOf: [0x02, 0x00, 0x41, 0x45, 0x03, 0x08, 0x00])
        let aesExtraZip = tempRoot.appendingPathComponent("aes-extra.zip")
        try makeSyntheticZip(
            at: aesExtraZip,
            entries: [SyntheticEntry(name: "extra.txt", flags: 0x0001, method: 8, compSize: 24, uncompSize: 64, extra: extra)]
        )
        let report2 = ZipCentralDirectoryInspector.inspect(archiveURL: aesExtraZip, allowEncrypted: true)
        XCTAssertTrue(report2.hasAESEncryption)
        XCTAssertEqual(report2.status, .unsupportedEncryption("WinZip AES"))
    }

    func testTarGzRejectsPasswordProtection() throws {
        let srcDir = tempRoot.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("sample".utf8).write(to: srcDir.appendingPathComponent("a.txt"))
        let outURL = tempRoot.appendingPathComponent("folder.tar.gz")

        let res = MediaArchiveBroker.shared.createCleanArchiveDetailed(
            sourceDir: srcDir,
            outputURL: outURL,
            format: .tarGz,
            password: "demo"
        )
        switch res {
        case .failure(let err):
            XCTAssertEqual(err, .archivePasswordFormatUnsupported)
        case .success:
            XCTFail("Expected .tar.gz with password to be rejected")
        }
    }

    func testAllTenLanguagesHaveEncryptedZipKeys() {
        let requiredKeys = [
            "mediaconv.archive.password_placeholder",
            "mediaconv.archive.password_hint",
            "mediaconv.archive.extract_password_placeholder",
            "mediaconv.archive.unlock_extract",
            "mediaconv.archive.aes_unsupported_hint",
            "mediaconv.zip.status.unsupported_encryption",
            "mediaconv.error.archive_password_required",
            "mediaconv.error.archive_wrong_password",
            "mediaconv.error.archive_encryption_unsupported",
            "mediaconv.error.archive_password_format_unsupported",
            "mediaconv.error.archive_password_invalid"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nMediaConvTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing key \(key) for \(lang)")
            }
        }
    }

    #if os(macOS)
    func testEncryptedZipRoundTripOnMacOS() throws {
        let srcDir = tempRoot.appendingPathComponent("roundtrip", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let payload = "modiv-round83-payload"
        try Data(payload.utf8).write(to: srcDir.appendingPathComponent("note.txt"))
        let zipURL = tempRoot.appendingPathComponent("roundtrip.zip")

        let createRes = MediaArchiveBroker.shared.createCleanArchiveDetailed(
            sourceDir: srcDir,
            outputURL: zipURL,
            format: .zipClean,
            password: "한글 value-83"
        )
        guard case .success = createRes else {
            return XCTFail("Expected encrypted zip creation to succeed: \(createRes)")
        }

        let destWrong = tempRoot.appendingPathComponent("dest-wrong", isDirectory: true)
        let wrongRes = MediaArchiveBroker.shared.safeExtractZipDetailed(
            archiveURL: zipURL,
            destinationDir: destWrong,
            password: "wrong-value"
        )
        if case .failure(let err) = wrongRes {
            XCTAssertEqual(err, .archiveWrongPassword)
        } else {
            XCTFail("Expected wrong password failure")
        }
        // 틀린 암호는 결과 폴더도 임시 폴더도 남기지 않는다.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        XCTAssertEqual(Set(leftovers), ["roundtrip", "roundtrip.zip"])

        let destOk = tempRoot.appendingPathComponent("dest-ok", isDirectory: true)
        let okRes = MediaArchiveBroker.shared.safeExtractZipDetailed(
            archiveURL: zipURL,
            destinationDir: destOk,
            password: "한글 value-83"
        )
        guard case .success = okRes else {
            return XCTFail("Expected encrypted zip extraction to succeed: \(okRes)")
        }
        let extracted = try String(contentsOf: destOk.appendingPathComponent("roundtrip/note.txt"), encoding: .utf8)
        XCTAssertEqual(extracted, payload)
    }
    #endif

    // MARK: - Synthetic ZIP Builder

    private struct SyntheticEntry {
        let name: String
        let flags: UInt16
        let method: UInt16
        let compSize: UInt32
        let uncompSize: UInt32
        let externalAttr: UInt32
        let extra: Data

        init(
            name: String,
            flags: UInt16 = 0,
            method: UInt16 = 0,
            compSize: UInt32 = 0,
            uncompSize: UInt32 = 0,
            externalAttr: UInt32 = 0,
            extra: Data = Data()
        ) {
            self.name = name
            self.flags = flags
            self.method = method
            self.compSize = compSize
            self.uncompSize = uncompSize
            self.externalAttr = externalAttr
            self.extra = extra
        }
    }

    private func makeSyntheticZip(at url: URL, entries: [SyntheticEntry]) throws {
        var cd = Data()
        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            appendUInt32(0x0201_4b50, to: &cd)
            appendUInt16((3 << 8) | 20, to: &cd) // version made by: Unix
            appendUInt16(20, to: &cd)            // version needed
            appendUInt16(entry.flags, to: &cd)
            appendUInt16(entry.method, to: &cd)
            appendUInt16(0, to: &cd)             // mod time
            appendUInt16(0, to: &cd)             // mod date
            appendUInt32(0, to: &cd)             // crc32
            appendUInt32(entry.compSize, to: &cd)
            appendUInt32(entry.uncompSize, to: &cd)
            appendUInt16(UInt16(nameBytes.count), to: &cd)
            appendUInt16(UInt16(entry.extra.count), to: &cd)
            appendUInt16(0, to: &cd)             // comment length
            appendUInt16(0, to: &cd)             // disk number start
            appendUInt16(0, to: &cd)             // internal attr
            appendUInt32(entry.externalAttr, to: &cd)
            appendUInt32(0, to: &cd)             // local header offset
            cd.append(nameBytes)
            cd.append(entry.extra)
        }

        var eocd = Data()
        appendUInt32(0x0605_4b50, to: &eocd)
        appendUInt16(0, to: &eocd)
        appendUInt16(0, to: &eocd)
        appendUInt16(UInt16(entries.count), to: &eocd)
        appendUInt16(UInt16(entries.count), to: &eocd)
        appendUInt32(UInt32(cd.count), to: &eocd)
        appendUInt32(0, to: &eocd) // cd offset = 0
        appendUInt16(0, to: &eocd)

        var out = Data()
        out.append(cd)
        out.append(eocd)
        try out.write(to: url)
    }

    private func appendUInt16(_ v: UInt16, to data: inout Data) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }

    private func appendUInt32(_ v: UInt32, to data: inout Data) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }
}
