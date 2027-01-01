import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// macOS 기본 `/usr/bin/zip`·`/usr/bin/unzip`에 비밀번호를 프로세스 인자(`-P`)·환경 변수·
/// 로그·임시 파일 없이 비공개 PTY로만 전달하는 보조 실행기.
public enum MediaArchiveCryptoProcess {
    public struct RunResult: Sendable, Equatable {
        public let exitCode: Int32
        public let output: String

        public init(exitCode: Int32, output: String) {
            self.exitCode = exitCode
            self.output = output
        }
    }

    public static func zipCreateArguments(
        stagingPath: String,
        folderName: String,
        encrypted: Bool
    ) -> [String] {
        var args: [String] = []
        if encrypted {
            args.append("-e")
        }
        args.append(contentsOf: ["-r", "-q", stagingPath, folderName, "-x", "*.DS_Store", "*__MACOSX*", "*/._*"])
        return args
    }

    public static func unzipExtractArguments(
        archivePath: String,
        destinationPath: String
    ) -> [String] {
        ["-q", archivePath, "-d", destinationPath]
    }

    public static func unzipTestArguments(archivePath: String) -> [String] {
        ["-t", "-qq", archivePath]
    }

    /// Info-ZIP `ttyio`가 읽을 수 있는 암호 길이 상한(IZ_PWLEN 80, 종료 문자 제외).
    public static let maxSecretBytes = 79

    /// 터미널 줄 규율이 해석하는 제어 문자와, 잘려서 전달될 만큼 긴 암호는 받지 않는다.
    public static func isAcceptableSecret(_ secret: String) -> Bool {
        let bytes = secret.utf8
        return bytes.count <= maxSecretBytes && !bytes.contains { $0 < 0x20 || $0 == 0x7F }
    }

    public static func isPasswordPrompt(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasSuffix("password:") || lower.hasSuffix("password: ")
    }

    /// unzip이 틀린 암호 뒤에 다시 묻는 프롬프트.
    public static func isRetryPrompt(_ text: String) -> Bool {
        text.lowercased().contains("password incorrect--reenter")
    }

    public static func isWrongPasswordOutput(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("incorrect password")
            || lower.contains("bad password")
            || lower.contains("skipping:") && lower.contains("password")
    }

    public static func sanitizeOutput(_ raw: String, redacting secret: String) -> String {
        guard !secret.isEmpty else { return raw }
        return raw.replacingOccurrences(of: secret, with: "")
    }

    /// 문자열의 UTF-8 바이트 복사본을 콜백에 전달하고 종료 직후 메모리 버퍼를 0으로 덮어쓴다.
    public static func withZeroedUTF8Buffer<T>(
        _ value: String,
        _ body: (UnsafeBufferPointer<UInt8>) throws -> T
    ) rethrows -> T {
        var bytes = Array(value.utf8)
        defer { zeroBytes(&bytes) }
        return try bytes.withUnsafeBufferPointer(body)
    }

    public static func zeroBytes(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            #if canImport(Darwin)
            _ = memset_s(base, raw.count, 0, raw.count)
            #else
            memset(base, 0, raw.count)
            #endif
        }
    }

    /// `forkpty`로 자식에게 비공개 제어 터미널을 주고, 암호 프롬프트에만 암호를 써 넣는다.
    /// `posix_spawn`은 제어 터미널을 지정할 수 없어 `zip -e`가 실패한다.
    public static func runWithPTY(
        executablePath: String,
        arguments: [String],
        secret: String,
        workingDirectory: URL? = nil,
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval = 300
    ) -> RunResult {
        #if canImport(Darwin)
        // fork 뒤 자식에서는 메모리를 할당할 수 없으므로 C 문자열을 모두 미리 만든다.
        let envDict = environment ?? ProcessInfo.processInfo.environment
        let cPath = strdup(executablePath)
        let cDir = workingDirectory.map { strdup($0.path) } ?? nil
        let cArgs: [UnsafeMutablePointer<CChar>?] = ([executablePath] + arguments).map { strdup($0) } + [nil]
        let cEnv: [UnsafeMutablePointer<CChar>?] = envDict.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for ptr in cArgs + cEnv + [cPath, cDir] {
                if let ptr { free(ptr) }
            }
        }
        guard let cPath else {
            return RunResult(exitCode: -1, output: "Failed to prepare helper process")
        }

        var masterFD: Int32 = -1
        let pid = forkpty(&masterFD, nil, nil, nil)
        if pid < 0 {
            return RunResult(exitCode: -1, output: "Failed to allocate private PTY")
        }
        if pid == 0 {
            if let cDir, chdir(cDir) != 0 { _exit(126) }
            _ = execve(cPath, cArgs, cEnv)
            _exit(127)
        }
        defer { close(masterFD) }

        var outputBytes: [UInt8] = []
        var pendingText = ""
        var promptsAnswered = 0
        let maxPrompts = 2 // zip: 입력과 확인, unzip: 입력 1회
        var rejected = false
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var readBuf = [UInt8](repeating: 0, count: 4096)
        defer { zeroBytes(&readBuf) }

        var reaped = false
        var status: Int32 = 0

        while Date() < deadline {
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, 100) > 0 else {
                if waitpid(pid, &status, WNOHANG) == pid {
                    reaped = true
                    break
                }
                continue
            }
            let n = read(masterFD, &readBuf, readBuf.count)
            if n <= 0 { break }
            outputBytes.append(contentsOf: readBuf[0..<n])
            pendingText.append(String(decoding: readBuf[0..<n], as: UTF8.self))

            if isRetryPrompt(pendingText) {
                rejected = true
                break
            }
            // 덮어쓰기 질문(중복 항목)에는 답하지 않고 실패 처리한다.
            if pendingText.contains("replace ") && pendingText.contains("[y]es") { break }

            if isPasswordPrompt(pendingText) {
                guard promptsAnswered < maxPrompts, waitForEchoOff(masterFD) else { break }
                promptsAnswered += 1
                pendingText = ""
                var secretBytes = Array(secret.utf8)
                secretBytes.append(0x0A)
                _ = secretBytes.withUnsafeBytes { raw in
                    write(masterFD, raw.baseAddress, raw.count)
                }
                zeroBytes(&secretBytes)
            }
            if pendingText.count > 512 {
                pendingText = String(pendingText.suffix(256))
            }
        }

        // 출력이 닫힌 직후에는 자식이 아직 종료 중일 수 있어 잠시 기다린다.
        if !reaped && !rejected {
            let exitDeadline = min(deadline, Date().addingTimeInterval(5))
            repeat {
                if waitpid(pid, &status, WNOHANG) == pid {
                    reaped = true
                    break
                }
                usleep(10_000)
            } while Date() < exitDeadline
        }
        if !reaped {
            _ = kill(pid, SIGKILL)
            _ = waitpid(pid, &status, 0)
        }

        let raw = String(decoding: outputBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let output = sanitizeOutput(raw, redacting: secret)
        if rejected { return RunResult(exitCode: -3, output: output) }
        if !reaped { return RunResult(exitCode: -2, output: output) }
        let exitCode: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
        return RunResult(exitCode: exitCode, output: output)
        #else
        return RunResult(exitCode: -1, output: "Private PTY execution requires macOS")
        #endif
    }

    #if canImport(Darwin)
    /// 프롬프트 직후 도구가 에코를 끄며 입력 버퍼를 비우므로, 꺼진 것을 확인한 뒤에 써야
    /// 암호가 버려지거나 출력으로 되돌아오지 않는다.
    private static func waitForEchoOff(_ fd: Int32) -> Bool {
        var tty = termios()
        for _ in 0..<400 {
            guard tcgetattr(fd, &tty) == 0 else { return false }
            if (tty.c_lflag & tcflag_t(ECHO)) == 0 { return true }
            usleep(5_000)
        }
        return false
    }
    #endif
}
