import CryptoKit
import Foundation

public enum SecurityCheckStatus: String, Codable, Sendable, Equatable {
    case passed
    case warning
    case failed
}

public struct SecurityGateCheck: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let titleKo: String
    public let titleEn: String
    public let status: SecurityCheckStatus
    public let detail: String

    public init(id: String, titleKo: String, titleEn: String, status: SecurityCheckStatus, detail: String) {
        self.id = id
        self.titleKo = titleKo
        self.titleEn = titleEn
        self.status = status
        self.detail = detail
    }
}

public struct SecurityGateReport: Sendable, Equatable {
    public let passed: Bool
    public let grade: String
    public let sha256Hex: String
    public let renderLatencyMs: Double
    public let checks: [SecurityGateCheck]
    public let blockingReasons: [String]
    public let auditedAt: Date

    public init(
        passed: Bool,
        grade: String,
        sha256Hex: String,
        renderLatencyMs: Double,
        checks: [SecurityGateCheck],
        blockingReasons: [String],
        auditedAt: Date = Date()
    ) {
        self.passed = passed
        self.grade = grade
        self.sha256Hex = sha256Hex
        self.renderLatencyMs = renderLatencyMs
        self.checks = checks
        self.blockingReasons = blockingReasons
        self.auditedAt = auditedAt
    }
}

public enum SecurityGateError: Error, LocalizedError, Sendable {
    case blocked([String])

    public var errorDescription: String? {
        switch self {
        case .blocked(let reasons):
            return "필수 보안 검증 차단: " + reasons.joined(separator: " / ")
        }
    }
}

/// 모든 커스텀·AI·외부 모듈 설치·마켓 배포·내보내기 직전에 반드시 통과해야 하는 7단계 필수 보안 게이트.
public enum ModuleSecurityGate {
    public static let maxScriptBytes: Int = 256 * 1024
    public static let maxRenderLatencyMs: Double = 150.0

    private static let extendedDangerousPatterns: [(pattern: String, label: String)] = [
        (#"\bchild_process\b"#, "child_process 실행 차단"),
        (#"\bosascript\b"#, "osascript 셸 호출 차단"),
        (#"/bin/(sh|bash|zsh)"#, "셸 바이너리 경로 참조 차단"),
        (#"\brm\s+-rf\b"#, "파괴적 삭제 명령 문자열 차단"),
        (#"\bsudo\s+"#, "권한 상승(sudo) 참조 차단"),
        (#"\bXMLHttpRequest\b"#, "비승인 XMLHttpRequest 차단"),
        (#"\bWebSocket\s*\("#, "비승인 WebSocket 차단"),
        (#"~/.ssh|~/.aws|/etc/passwd|Library/Keychains"#, "민감 시스템/키체인 경로 접근 차단")
    ]

    private static let secretPatterns: [(pattern: String, label: String)] = [
        (#"sk-[A-Za-z0-9]{20,}"#, "하드코딩된 API 시크릿 키(sk-) 감지"),
        (#"AIza[0-9A-Za-z\-_]{30,}"#, "하드코딩된 Google API 키(AIza) 감지"),
        (#"gh[po]_[A-Za-z0-9]{30,}"#, "하드코딩된 GitHub 토큰 감지"),
        (#"xox[baprs]-[A-Za-z0-9\-]{10,}"#, "하드코딩된 Slack 토큰 감지"),
        (#"-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----"#, "하드코딩된 개인 키(Private Key) 감지")
    ]

    private static let privateNetworkPatterns: [String] = [
        "localhost", "127.", "0.0.0.0", "::1", "169.254.", "10.", "192.168.",
        "172.16.", "172.17.", "172.18.", "172.19.", "172.20.", "172.21.",
        "172.22.", "172.23.", "172.24.", "172.25.", "172.26.", "172.27.",
        "172.28.", "172.29.", "172.30.", "172.31.", ".local"
    ]

    /// 7단계 필수 최종 보안 감사 실행.
    public static func evaluate(
        _ package: ModivPackage,
        sandbox: ScriptSandbox = ScriptSandbox(),
        allowOfficialIDs: Bool = false
    ) -> SecurityGateReport {
        var checks: [SecurityGateCheck] = []
        var blockers: [String] = []
        let payload = package.payloadData
        let sha = MarketplaceClient.sha256Hex(of: payload)
        var measuredLatencyMs: Double = 0

        // 1. 매니페스트 스키마 · 공식 ID 사칭 방지 · 용량 상한
        let officialIDs = Set(FlagshipCatalog.all.map(\.id))
        let isImpersonating = !allowOfficialIDs
            && package.manifest.runtimeKind != .nativeFlagship
            && officialIDs.contains(package.manifest.id)

        if !package.manifest.isValid() {
            let msg = "매니페스트 필수 항목 또는 ID 형식 오류(\(package.manifest.id))"
            checks.append(SecurityGateCheck(id: "manifest", titleKo: "매니페스트 · ID 무결성", titleEn: "Manifest & ID Integrity", status: .failed, detail: msg))
            blockers.append(msg)
        } else if isImpersonating {
            let msg = "공식 플래그십 ID(\(package.manifest.id)) 사칭 차단"
            checks.append(SecurityGateCheck(id: "manifest", titleKo: "매니페스트 · ID 무결성", titleEn: "Manifest & ID Integrity", status: .failed, detail: msg))
            blockers.append(msg)
        } else if package.manifest.runtimeKind == .script && payload.count > maxScriptBytes {
            let msg = "스크립트 크기 상한 초과(\(payload.count) B > \(maxScriptBytes) B)"
            checks.append(SecurityGateCheck(id: "manifest", titleKo: "매니페스트 · ID 무결성", titleEn: "Manifest & ID Integrity", status: .failed, detail: msg))
            blockers.append(msg)
        } else {
            checks.append(SecurityGateCheck(
                id: "manifest",
                titleKo: "매니페스트 · ID 무결성",
                titleEn: "Manifest & ID Integrity",
                status: .passed,
                detail: "\(package.manifest.id) · v\(package.manifest.version) · \(payload.count) B"
            ))
        }

        // 2. 코드 인젝션 · 샌드박스 탈출 정적 감사
        if package.manifest.runtimeKind == .script {
            let src = package.scriptSource ?? ""
            var injectionError: String? = nil
            do {
                try ScriptSandbox.auditScript(src)
            } catch {
                injectionError = error.localizedDescription
            }
            if injectionError == nil {
                for rule in extendedDangerousPatterns {
                    if src.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                        injectionError = rule.label
                        break
                    }
                }
            }
            if let injectionError {
                checks.append(SecurityGateCheck(id: "code_safety", titleKo: "스크립트 정적 검사", titleEn: "Static Script Scan", status: .failed, detail: injectionError))
                blockers.append(injectionError)
            } else {
                checks.append(SecurityGateCheck(id: "code_safety", titleKo: "스크립트 정적 검사", titleEn: "Static Script Scan", status: .passed, detail: "eval · Function · __proto__ · 셸 호출 0건"))
            }

            // 3. 비밀 · API 키 하드코딩 유출 검사
            var secretHit: String? = nil
            for rule in secretPatterns {
                if src.range(of: rule.pattern, options: .regularExpression) != nil {
                    secretHit = rule.label
                    break
                }
            }
            if let secretHit {
                checks.append(SecurityGateCheck(id: "secret_hygiene", titleKo: "알려진 비밀키 패턴 검사", titleEn: "Known Secret Pattern Scan", status: .failed, detail: secretHit))
                blockers.append(secretHit)
            } else {
                checks.append(SecurityGateCheck(id: "secret_hygiene", titleKo: "알려진 비밀키 패턴 검사", titleEn: "Known Secret Pattern Scan", status: .passed, detail: "하드코딩 키·토큰·개인키 0건"))
            }

            // 4. 네트워크 · SSRF 정책 검증
            let net = package.manifest.networkPolicy
            if net.allowOutbound {
                var badDomain: String? = nil
                if net.allowedDomains.isEmpty {
                    badDomain = "외부 네트워크 허용 시 도메인 화이트리스트 필수"
                } else {
                    for domain in net.allowedDomains {
                        let lower = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if lower == "*" || privateNetworkPatterns.contains(where: { lower.hasPrefix($0) || lower.hasSuffix($0) || lower == $0 }) {
                            badDomain = "사설망·와일드카드 도메인 차단(\(domain))"
                            break
                        }
                    }
                }
                if let badDomain {
                    checks.append(SecurityGateCheck(id: "network_policy", titleKo: "네트워크 · SSRF 차단", titleEn: "Network & SSRF Policy", status: .failed, detail: badDomain))
                    blockers.append(badDomain)
                } else {
                    checks.append(SecurityGateCheck(id: "network_policy", titleKo: "네트워크 · SSRF 차단", titleEn: "Network & SSRF Policy", status: .passed, detail: "허용 도메인 \(net.allowedDomains.count)건 · 사설대역 차단"))
                }
            } else {
                checks.append(SecurityGateCheck(id: "network_policy", titleKo: "네트워크 · SSRF 차단", titleEn: "Network & SSRF Policy", status: .passed, detail: "매니페스트에 외부 연결 비활성화 선언됨"))
            }

            // 5. 최소 권한 · 브로커 명령 선언 일치 검증
            let brokerCommands = extractBrokerCommands(from: src)
            var undeclared: [String] = []
            for cmd in brokerCommands {
                if !ScriptSandbox.isBrokerCommandAllowed(cmd, manifest: package.manifest) {
                    undeclared.append(cmd)
                }
            }
            if !undeclared.isEmpty {
                let msg = "미선언 시스템 브로커 호출 차단: \(undeclared.joined(separator: ", "))"
                checks.append(SecurityGateCheck(id: "capability_boundary", titleKo: "최소 권한 · 브로커 경계", titleEn: "Capability & Broker Boundary", status: .failed, detail: msg))
                blockers.append(msg)
            } else {
                checks.append(SecurityGateCheck(
                    id: "capability_boundary",
                    titleKo: "최소 권한 · 브로커 경계",
                    titleEn: "Capability & Broker Boundary",
                    status: .passed,
                    detail: brokerCommands.isEmpty ? "정적 검사에서 브로커 명령이 발견되지 않음" : "선언 권한 \(brokerCommands.count)건 검증 일치"
                ))
            }

            // 6. 격리 샌드박스 드라이런 실행 및 성능 SLA 검증 (< 150ms)
            if blockers.isEmpty {
                do {
                    // Assessment must not borrow any live module broker session.
                    let assessment = ScriptSandbox(brokerDispatch: { _, _ in
                        ["ok": false, "error": "assessment_broker_unavailable"]
                    })
                    let state = try assessment.initialState(script: src, manifest: package.manifest, deadlineMs: 500)
                    let rendered = try assessment.render(script: src, manifest: package.manifest, stateJSON: state, surface: .commandBar, deadlineMs: 500)
                    measuredLatencyMs = rendered.latencyMs
                    if rendered.latencyMs > maxRenderLatencyMs {
                        let msg = String(format: "초기 렌더 지연 초과 (%.1f ms > %.0f ms)", rendered.latencyMs, maxRenderLatencyMs)
                        checks.append(SecurityGateCheck(id: "sandbox_sla", titleKo: "샌드박스 실실행 · 속도 SLA", titleEn: "Sandbox Dry-Run & Speed SLA", status: .failed, detail: msg))
                        blockers.append(msg)
                    } else {
                        checks.append(SecurityGateCheck(
                            id: "sandbox_sla",
                            titleKo: "샌드박스 실실행 · 속도 SLA",
                            titleEn: "Sandbox Dry-Run & Speed SLA",
                            status: .passed,
                            detail: String(format: "렌더 %.2f ms · UITree 유효 · 메모리 상한 %d MB", rendered.latencyMs, max(8, package.manifest.resourceLimits.maxMemoryBytes / (1024 * 1024)))
                        ))
                    }
                } catch {
                    let msg = "샌드박스 실행 실패: \(error.localizedDescription)"
                    checks.append(SecurityGateCheck(id: "sandbox_sla", titleKo: "샌드박스 실실행 · 속도 SLA", titleEn: "Sandbox Dry-Run & Speed SLA", status: .failed, detail: msg))
                    blockers.append(msg)
                }
            } else {
                checks.append(SecurityGateCheck(id: "sandbox_sla", titleKo: "샌드박스 실실행 · 속도 SLA", titleEn: "Sandbox Dry-Run & Speed SLA", status: .failed, detail: "선행 정적 보안 실패로 실행 차단"))
            }
        } else {
            // Native and WASI payloads are not examined by the script scanner.
            for (id, name) in [("code_safety", "Runtime isolation"),
                               ("secret_hygiene", "Credential handling"),
                               ("network_policy", "Network behavior"),
                               ("capability_boundary", "Capability boundary"),
                               ("sandbox_sla", "Execution latency")] {
                checks.append(SecurityGateCheck(id: id, titleKo: name, titleEn: name,
                                                status: .warning, detail: "Not measured by this assessment"))
            }
        }

        // A computed digest by itself does not establish integrity or origin.
        if package.sha256Hex.isEmpty {
            checks.append(SecurityGateCheck(id: "crypto_sign", titleKo: "SHA-256", titleEn: "SHA-256",
                                            status: .warning, detail: "No expected digest supplied"))
        } else if package.sha256Hex != sha {
            let msg = "Package SHA-256 mismatch"
            checks.append(SecurityGateCheck(id: "crypto_sign", titleKo: "SHA-256", titleEn: "SHA-256", status: .failed, detail: msg))
            blockers.append(msg)
        } else {
            checks.append(SecurityGateCheck(id: "crypto_sign", titleKo: "SHA-256", titleEn: "SHA-256",
                                            status: .passed, detail: "Matches the supplied digest"))
        }

        let passed = blockers.isEmpty
        let grade = !passed ? "BLOCK" : "unknown"
        return SecurityGateReport(
            passed: passed,
            grade: grade,
            sha256Hex: sha,
            renderLatencyMs: measuredLatencyMs,
            checks: checks,
            blockingReasons: blockers
        )
    }

    public static func enforce(
        _ package: ModivPackage,
        sandbox: ScriptSandbox = ScriptSandbox(),
        allowOfficialIDs: Bool = false
    ) throws -> SecurityGateReport {
        let report = evaluate(package, sandbox: sandbox, allowOfficialIDs: allowOfficialIDs)
        guard report.passed else {
            throw SecurityGateError.blocked(report.blockingReasons)
        }
        return report
    }

    private static func extractBrokerCommands(from source: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"modivBroker\s*\(\s*['"]([^'"]+)['"]"#) else {
            return []
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let matches = regex.matches(in: source, range: range)
        var seen = Set<String>()
        var ordered: [String] = []
        for match in matches where match.numberOfRanges >= 2 {
            if let r = Range(match.range(at: 1), in: source) {
                let cmd = String(source[r])
                if seen.insert(cmd).inserted {
                    ordered.append(cmd)
                }
            }
        }
        return ordered
    }
}
