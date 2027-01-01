import Foundation

// MARK: - Smart Link Router Regex URL Rewrite Models & Pure Logic

public struct LinkRewriteRule: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var pattern: String
    public var replacement: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        replacement: String,
        enabled: Bool = false
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.replacement = replacement
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case id, name, pattern, replacement, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.pattern = try c.decode(String.self, forKey: .pattern)
        self.replacement = try c.decode(String.self, forKey: .replacement)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    }
}

public enum LinkRewriteValidationError: Error, Sendable, Equatable {
    case emptyPattern
    case patternTooLong
    case replacementTooLong
    case invalidRegex(String)
}

public enum LinkRewriteSkipReason: String, Codable, Sendable, Equatable {
    case none
    case disabled
    case inputTooLong
    case unsupportedInputScheme
    case protectedAuthOrSignature
    case blockedOutputScheme
    case outputTooLong
}

public struct LinkRewriteResult: Sendable, Equatable {
    public let originalURL: String
    public let rewrittenURL: String
    public let didRewrite: Bool
    public let appliedRuleNames: [String]
    public let blockedRuleNames: [String]
    public let skipReason: LinkRewriteSkipReason

    public init(
        originalURL: String,
        rewrittenURL: String,
        didRewrite: Bool,
        appliedRuleNames: [String] = [],
        blockedRuleNames: [String] = [],
        skipReason: LinkRewriteSkipReason = .none
    ) {
        self.originalURL = originalURL
        self.rewrittenURL = rewrittenURL
        self.didRewrite = didRewrite
        self.appliedRuleNames = appliedRuleNames
        self.blockedRuleNames = blockedRuleNames
        self.skipReason = skipReason
    }
}

/// Pure, side-effect-free validation and single-pass regex URL rewrite engine.
public enum LinkRouterRewriteLogic {
    public static let maxInputURLLength: Int = 4096
    public static let maxPatternLength: Int = 256
    public static let maxReplacementLength: Int = 512
    public static let allowedSchemes: Set<String> = ["http", "https"]

    /// Allows only absolute `http` / `https` URLs with a non-empty host.
    public static func isAllowedHTTPURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return false
        }
        return URL(string: trimmed) != nil
    }

    /// Validates a regex rewrite pattern and replacement template before saving.
    public static func validateRule(pattern: String, replacement: String) -> LinkRewriteValidationError? {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else {
            return .emptyPattern
        }
        guard trimmedPattern.utf16.count <= maxPatternLength else {
            return .patternTooLong
        }
        guard replacement.utf16.count <= maxReplacementLength else {
            return .replacementTooLong
        }
        do {
            _ = try NSRegularExpression(pattern: trimmedPattern)
            return nil
        } catch {
            return .invalidRegex(error.localizedDescription)
        }
    }

    public static func validateRule(_ rule: LinkRewriteRule) -> LinkRewriteValidationError? {
        validateRule(pattern: rule.pattern, replacement: rule.replacement)
    }

    public static func validateRules(_ rules: [LinkRewriteRule]) -> LinkRewriteValidationError? {
        for rule in rules {
            if let err = validateRule(rule) {
                return err
            }
        }
        return nil
    }

    public static func isValidRule(_ rule: LinkRewriteRule) -> Bool {
        !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        validateRule(rule) == nil
    }

    /// Applies each enabled rewrite rule at most once in order (single pass, no recursion).
    /// Blocks non-http/https outputs, enforces input/output length caps, and skips protected auth/signed URLs.
    public static func applyRules(
        to urlString: String,
        rules: [LinkRewriteRule],
        enabled: Bool,
        isProtected: (String) -> Bool = LinkRouterEngine.isProtectedAuthOrSignedURL
    ) -> LinkRewriteResult {
        guard enabled else {
            return LinkRewriteResult(
                originalURL: urlString,
                rewrittenURL: urlString,
                didRewrite: false,
                skipReason: .disabled
            )
        }
        guard !rules.isEmpty else {
            return LinkRewriteResult(
                originalURL: urlString,
                rewrittenURL: urlString,
                didRewrite: false,
                skipReason: .none
            )
        }
        guard urlString.utf16.count <= maxInputURLLength else {
            return LinkRewriteResult(
                originalURL: urlString,
                rewrittenURL: urlString,
                didRewrite: false,
                skipReason: .inputTooLong
            )
        }
        guard isAllowedHTTPURL(urlString) else {
            return LinkRewriteResult(
                originalURL: urlString,
                rewrittenURL: urlString,
                didRewrite: false,
                skipReason: .unsupportedInputScheme
            )
        }
        if isProtected(urlString) {
            return LinkRewriteResult(
                originalURL: urlString,
                rewrittenURL: urlString,
                didRewrite: false,
                skipReason: .protectedAuthOrSignature
            )
        }

        var current = urlString
        var applied: [String] = []
        var blocked: [String] = []
        var lastBlockReason: LinkRewriteSkipReason = .none

        for rule in rules where rule.enabled {
            let trimmedPattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard validateRule(pattern: trimmedPattern, replacement: rule.replacement) == nil,
                  let regex = try? NSRegularExpression(pattern: trimmedPattern) else {
                continue
            }

            let fullRange = NSRange(location: 0, length: (current as NSString).length)
            guard regex.firstMatch(in: current, options: [], range: fullRange) != nil else {
                continue
            }

            let candidate = regex.stringByReplacingMatches(
                in: current,
                options: [],
                range: fullRange,
                withTemplate: rule.replacement
            )
            if candidate == current {
                continue
            }

            guard candidate.utf16.count <= maxInputURLLength else {
                blocked.append(rule.name)
                lastBlockReason = .outputTooLong
                continue
            }
            guard isAllowedHTTPURL(candidate) else {
                blocked.append(rule.name)
                lastBlockReason = .blockedOutputScheme
                continue
            }

            current = candidate
            applied.append(rule.name)
        }

        let didRewrite = current != urlString
        return LinkRewriteResult(
            originalURL: urlString,
            rewrittenURL: current,
            didRewrite: didRewrite,
            appliedRuleNames: applied,
            blockedRuleNames: blocked,
            skipReason: didRewrite ? .none : lastBlockReason
        )
    }
}
