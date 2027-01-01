import Foundation

extension SmartMathSheetEvaluator {
    // MARK: - Tokenizer & Recursive-Descent Parser

    enum Token: Equatable {
        case number(CalcNumber)
        case ident(String)
        case lineRef(Int)
        case danglingRef
        case op(Character)
        case cmpOp(String)
        case percent
        case lparen
        case rparen
        case colon
        case comma
    }

    static func tokenize(_ s: String) -> Result<[Token], CalcLineError> {
        var tokens: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c.isWhitespace {
                i = s.index(after: i)
            } else if c.isNumber || c == "." {
                var end = i
                var sawDot = false
                var sawExp = false
                while end < s.endIndex {
                    let ch = s[end]
                    if ch.isNumber {
                        end = s.index(after: end)
                    } else if ch == "," {
                        // Allow thousands separator only when followed by 3 digits and before decimal/exponent
                        if sawDot || sawExp { return .failure(.syntaxError) }
                        let next1 = s.index(after: end)
                        // Inside parentheses a comma not followed by exactly 3 digits separates arguments.
                        let digits = s[next1...].prefix(while: { $0.isNumber }).count
                        let depth = tokens.reduce(0) { $0 + ($1 == .lparen ? 1 : ($1 == .rparen ? -1 : 0)) }
                        if depth > 0 && digits != 3 { break }
                        guard next1 < s.endIndex, s[next1].isNumber else { return .failure(.syntaxError) }
                        end = next1
                    } else if ch == "." && !sawDot && !sawExp {
                        sawDot = true
                        end = s.index(after: end)
                    } else if (ch == "e" || ch == "E") && !sawExp {
                        let nextIdx = s.index(after: end)
                        if nextIdx < s.endIndex && (s[nextIdx].isNumber || s[nextIdx] == "+" || s[nextIdx] == "-") {
                            sawExp = true
                            end = s.index(after: nextIdx)
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }
                let rawNum = String(s[i..<end])
                if rawNum.contains(",,") || rawNum.hasSuffix(",") {
                    return .failure(.syntaxError)
                }
                guard let num = CalcNumber.parse(rawNum) else {
                    return .failure(.syntaxError)
                }
                tokens.append(.number(num))
                i = end
            } else if c == "@" {
                let next = s.index(after: i)
                if next < s.endIndex && s[next].isNumber {
                    var end = next
                    while end < s.endIndex && s[end].isNumber {
                        end = s.index(after: end)
                    }
                    if let n = Int(s[next..<end]), n > 0 {
                        tokens.append(.lineRef(n))
                        i = end
                    } else {
                        return .failure(.danglingLineReference)
                    }
                } else {
                    var end = next
                    while end < s.endIndex && (s[end].isLetter || s[end] == "_") {
                        end = s.index(after: end)
                    }
                    let tag = String(s[next..<end]).lowercased()
                    if tag == "missing" || tag == "deleted" {
                        tokens.append(.danglingRef)
                        i = end
                    } else {
                        return .failure(.syntaxError)
                    }
                }
            } else if c == "(" {
                tokens.append(.lparen); i = s.index(after: i)
            } else if c == ")" {
                tokens.append(.rparen); i = s.index(after: i)
            } else if c == ":" {
                tokens.append(.colon); i = s.index(after: i)
            } else if c == "," {
                tokens.append(.comma); i = s.index(after: i)
            } else if c == "%" {
                tokens.append(.percent); i = s.index(after: i)
            } else if "+-*/^".contains(c) {
                tokens.append(.op(c)); i = s.index(after: i)
            } else if c == "×" {
                tokens.append(.op("*")); i = s.index(after: i)
            } else if c == "÷" {
                tokens.append(.op("/")); i = s.index(after: i)
            } else if c == "=" || c == "!" || c == "<" || c == ">" {
                let next = s.index(after: i)
                if next < s.endIndex {
                    let two = String([c, s[next]])
                    if two == "==" || two == "!=" || two == "<=" || two == ">=" || two == "<>" {
                        tokens.append(.cmpOp(two))
                        i = s.index(after: next)
                        continue
                    }
                }
                if c == "=" || c == "<" || c == ">" {
                    tokens.append(.cmpOp(String(c)))
                    i = next
                } else {
                    return .failure(.syntaxError)
                }
            } else if c.isLetter || c == "_" {
                var end = i
                while end < s.endIndex && (s[end].isLetter || s[end].isNumber || s[end] == "_") {
                    end = s.index(after: end)
                }
                tokens.append(.ident(String(s[i..<end])))
                i = end
            } else {
                return .failure(.syntaxError)
            }
        }
        return .success(tokens)
    }

    static func parseAddSub(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var left: CalcQuantity
        switch parseMulDiv(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): left = v
        case .failure(let err): return .failure(err)
        }

        while pos < tokens.count {
            if case .op(let c) = tokens[pos], c == "+" || c == "-" {
                pos += 1
                // Check for Soulver percentage addition/subtraction: "A + B%" -> A * (1 + B/100)
                let savedPos = pos
                if let pctVal = tryParseTrailingPercentTerm(tokens: tokens, pos: &pos, resolver: resolver) {
                    switch pctVal {
                    case .failure(let err): return .failure(err)
                    case .success(let p):
                        switch CalcNumber.divide(p.number, .hundred) {
                        case .failure(let err): return .failure(err)
                        case .success(let frac):
                            let factorRes = (c == "+")
                                ? CalcNumber.add(.one, frac)
                                : CalcNumber.subtract(.one, frac)
                            switch factorRes {
                            case .failure(let err): return .failure(err)
                            case .success(let factor):
                                switch CalcNumber.multiply(left.number, factor) {
                                case .failure(let err): return .failure(err)
                                case .success(let next):
                                    left = CalcQuantity(number: next, unit: left.unit)
                                }
                            }
                        }
                    }
                    continue
                }
                pos = savedPos

                let right: CalcQuantity
                switch parseMulDiv(tokens: tokens, pos: &pos, resolver: resolver) {
                case .success(let v): right = v
                case .failure(let err): return .failure(err)
                }
                let combined = SmartMathUnitAlgebra.combineAddSub(left, right, isAdd: c == "+", rates: resolver.rates)
                switch combined {
                case .success(let v): left = v
                case .failure(let err): return .failure(err)
                }
            } else {
                break
            }
        }
        return .success(left)
    }

    /// Parses a term immediately followed by `%` when not followed by `*`, `/`, or `^`
    /// so `100 + 20% + 10%` computes `(100 * 1.2) * 1.1 = 132`.
    private static func tryParseTrailingPercentTerm(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError>? {
        let start = pos
        let baseRes = parsePrimary(tokens: tokens, pos: &pos, resolver: resolver)
        if pos < tokens.count && tokens[pos] == .percent {
            let afterPercent = pos + 1
            if afterPercent < tokens.count, case .op(let nextOp) = tokens[afterPercent],
               nextOp == "*" || nextOp == "/" || nextOp == "^" {
                pos = start
                return nil
            }
            pos = afterPercent
            return baseRes
        }
        pos = start
        return nil
    }

    private static func parseMulDiv(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var left: CalcQuantity
        switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): left = v
        case .failure(let err): return .failure(err)
        }

        while pos < tokens.count {
            if case .op(let c) = tokens[pos], c == "*" || c == "/" {
                pos += 1
                let right: CalcQuantity
                switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
                case .success(let v): right = v
                case .failure(let err): return .failure(err)
                }
                let combined = SmartMathUnitAlgebra.combineMulDiv(left, right, isMul: c == "*", rates: resolver.rates)
                switch combined {
                case .success(let v): left = v
                case .failure(let err): return .failure(err)
                }
            } else {
                break
            }
        }
        return .success(left)
    }

    /// Unary minus/plus binds looser than power (`-2^2 == -4`, `(-2)^2 == 4`),
    /// while exponents accept unary signs (`2^-3 == 0.125`).
    private static func parseUnary(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        guard pos < tokens.count else { return .failure(.syntaxError) }
        if case .op("-") = tokens[pos] {
            pos += 1
            return parseUnary(tokens: tokens, pos: &pos, resolver: resolver)
                .map { CalcQuantity(number: $0.number.negated(), unit: $0.unit) }
        }
        if case .op("+") = tokens[pos] {
            pos += 1
            return parseUnary(tokens: tokens, pos: &pos, resolver: resolver)
        }
        return parsePower(tokens: tokens, pos: &pos, resolver: resolver)
    }

    private static func parsePower(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var base: CalcQuantity
        switch parsePostfix(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): base = v
        case .failure(let err): return .failure(err)
        }
        if pos < tokens.count, case .op("^") = tokens[pos] {
            pos += 1
            switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
            case .failure(let err): return .failure(err)
            case .success(let exp):
                return CalcNumber.power(base.number, exp.number).map {
                    CalcQuantity(number: $0, unit: base.unit)
                }
            }
        }
        return .success(base)
    }

    private static func parsePostfix(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var val: CalcQuantity
        switch parsePrimary(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): val = v
        case .failure(let err): return .failure(err)
        }
        while pos < tokens.count && tokens[pos] == .percent {
            pos += 1
            switch CalcNumber.divide(val.number, .hundred) {
            case .success(let d): val = CalcQuantity(number: d, unit: val.unit)
            case .failure(let err): return .failure(err)
            }
        }
        return .success(val)
    }

    private static func parsePrimary(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        guard pos < tokens.count else { return .failure(.syntaxError) }
        switch tokens[pos] {
        case .number(let n):
            pos += 1
            if pos < tokens.count, case .ident(let rawUnit) = tokens[pos] {
                let nextIsCall = (pos + 1 < tokens.count && tokens[pos + 1] == .lparen)
                if !nextIsCall,
                   let unit = SmartMathUnitAlgebra.standaloneUnitDisplay(rawUnit, rates: resolver.rates) {
                    pos += 1
                    return .success(CalcQuantity(number: n, unit: unit))
                }
            }
            return .success(CalcQuantity(number: n, unit: nil))
        case .lineRef(let n):
            pos += 1
            return resolver.resolveLineRef(n)
        case .danglingRef:
            pos += 1
            return .failure(.danglingLineReference)
        case .lparen:
            pos += 1
            let inner = parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
            guard case .success(let val) = inner else { return inner }
            guard pos < tokens.count && tokens[pos] == .rparen else { return .failure(.syntaxError) }
            pos += 1
            return .success(val)
        case .ident(let name):
            if name.lowercased() == "if" {
                pos += 1
                return parseInlineConditional(tokens: tokens, pos: &pos, resolver: resolver)
            }
            pos += 1
            if pos < tokens.count && tokens[pos] == .lparen {
                pos += 1
                return parseFunctionCall(name: name, tokens: tokens, pos: &pos, resolver: resolver)
            }
            return resolver.resolveIdentifier(name)
        default:
            return .failure(.syntaxError)
        }
    }

    private static func parseInlineConditional(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        let condRes = parseComparison(items: tokens, pos: &pos, resolver: resolver)
        guard case .success(let isTrue) = condRes else {
            if case .failure(let err) = condRes { return .failure(err) }
            return .failure(.syntaxError)
        }
        guard pos < tokens.count, case .ident(let thenKw) = tokens[pos], thenKw.lowercased() == "then" else {
            return .failure(.syntaxError)
        }
        pos += 1

        if isTrue {
            let valRes = parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
            guard case .success(let val) = valRes else { return valRes }
            guard pos < tokens.count, case .ident(let elseKw) = tokens[pos], elseKw.lowercased() == "else" else {
                return .failure(.syntaxError)
            }
            pos += 1
            guard skipInlineBranch(tokens: tokens, pos: &pos) else {
                return .failure(.syntaxError)
            }
            return .success(val)
        } else {
            guard skipInlineBranch(tokens: tokens, pos: &pos, stopAtElse: true) else {
                return .failure(.syntaxError)
            }
            guard pos < tokens.count, case .ident(let elseKw) = tokens[pos], elseKw.lowercased() == "else" else {
                return .failure(.syntaxError)
            }
            pos += 1
            return parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
        }
    }

    private static func skipInlineBranch(
        tokens: [Token],
        pos: inout Int,
        stopAtElse: Bool = false
    ) -> Bool {
        let start = pos
        var parenDepth = 0
        var ifDepth = 0
        while pos < tokens.count {
            switch tokens[pos] {
            case .lparen:
                parenDepth += 1
                pos += 1
            case .rparen:
                if parenDepth == 0 {
                    return pos > start
                }
                parenDepth -= 1
                pos += 1
            case .comma:
                if parenDepth == 0 {
                    return pos > start
                }
                pos += 1
            case .ident(let w):
                let lw = w.lowercased()
                if parenDepth == 0 {
                    if lw == "if" {
                        ifDepth += 1
                    } else if lw == "else" {
                        if ifDepth == 0 {
                            return stopAtElse && pos > start
                        } else {
                            ifDepth -= 1
                        }
                    }
                }
                pos += 1
            default:
                pos += 1
            }
        }
        return !stopAtElse && pos > start
    }

    private static func parseFunctionCall(
        name: String,
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        let lower = name.lowercased()

        // Range aggregate functions: sum(line1:line3), avg(@1:@4)
        if (lower == "sum" || lower == "avg" || lower == "average" || lower == "min" || lower == "max"),
           let rangeRes = tryParseLineRangeArgs(tokens: tokens, pos: &pos, resolver: resolver) {
            switch rangeRes {
            case .failure(let err): return .failure(err)
            case .success(let values):
                return evaluateAggregate(lower, values: values, rates: resolver.rates)
            }
        }

        // Standard 1-or-more argument list
        var args: [CalcQuantity] = []
        while pos < tokens.count && tokens[pos] != .rparen {
            switch parseAddSub(tokens: tokens, pos: &pos, resolver: resolver) {
            case .failure(let err): return .failure(err)
            case .success(let v): args.append(v)
            }
            if pos < tokens.count && tokens[pos] == .comma {
                pos += 1
            } else {
                break
            }
        }
        guard pos < tokens.count && tokens[pos] == .rparen else {
            return .failure(.syntaxError)
        }
        pos += 1

        if lower == "sum" || lower == "avg" || lower == "average" || lower == "min" || lower == "max" {
            return evaluateAggregate(lower, values: args, rates: resolver.rates)
        }

        if let finResult = evaluateFinancialFunction(lower, args: args, rates: resolver.rates) {
            return finResult
        }

        guard let arg = args.first else { return .failure(.syntaxError) }
        let dv = arg.number.doubleValue

        switch lower {
        case "sqrt":
            guard dv >= 0 else { return .failure(.domainError) }
            let r = sqrt(dv)
            return r.isFinite
                ? .success(CalcQuantity(number: CalcNumber.fromDouble(r) ?? .double(r), unit: nil))
                : .failure(.overflow)
        case "abs":
            if case .decimal(let d) = arg.number {
                return .success(CalcQuantity(number: .decimal(d < 0 ? -d : d), unit: arg.unit))
            }
            return .success(CalcQuantity(number: .double(abs(dv)), unit: arg.unit))
        case "round":
            let scale = args.count >= 2 ? Int(args[1].number.doubleValue.rounded()) : 0
            return .success(CalcQuantity(number: arg.number.rounded(scale: max(0, min(scale, 10)), mode: .plain), unit: arg.unit))
        case "floor":
            return .success(CalcQuantity(number: arg.number.rounded(scale: 0, mode: .down), unit: arg.unit))
        case "ceil":
            return .success(CalcQuantity(number: arg.number.rounded(scale: 0, mode: .up), unit: arg.unit))
        case "sin":
            return .success(CalcQuantity(number: .double(sin(dv)), unit: nil))
        case "cos":
            return .success(CalcQuantity(number: .double(cos(dv)), unit: nil))
        case "tan":
            let r = tan(dv)
            return r.isFinite ? .success(CalcQuantity(number: .double(r), unit: nil)) : .failure(.overflow)
        case "ln":
            guard dv > 0 else { return .failure(.domainError) }
            return .success(CalcQuantity(number: .double(log(dv)), unit: nil))
        case "log":
            guard dv > 0 else { return .failure(.domainError) }
            return .success(CalcQuantity(number: .double(log10(dv)), unit: nil))
        default:
            return .failure(.undefinedIdentifier)
        }
    }

    private static func tryParseLineRangeArgs(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<[CalcQuantity], CalcLineError>? {
        let saved = pos
        guard let startLine = extractLineRefToken(tokens: tokens, pos: &pos),
              pos < tokens.count && tokens[pos] == .colon else {
            pos = saved
            return nil
        }
        pos += 1
        guard let endLine = extractLineRefToken(tokens: tokens, pos: &pos),
              pos < tokens.count && tokens[pos] == .rparen else {
            pos = saved
            return nil
        }
        pos += 1
        return resolver.resolveRange(startLine, endLine)
    }

    private static func extractLineRefToken(tokens: [Token], pos: inout Int) -> Int? {
        guard pos < tokens.count else { return nil }
        switch tokens[pos] {
        case .lineRef(let n):
            pos += 1
            return n
        case .ident(let s):
            let lower = s.lowercased()
            if lower.hasPrefix("line"), let n = Int(lower.dropFirst(4)), n > 0 {
                pos += 1
                return n
            }
            if s.hasPrefix("줄"), let n = Int(s.dropFirst(1)), n > 0 {
                pos += 1
                return n
            }
            return nil
        default:
            return nil
        }
    }

    private static func evaluateAggregate(
        _ fn: String,
        values: [CalcQuantity],
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        let op: CalcAggregateOp
        switch fn {
        case "sum": op = .sum
        case "avg", "average": op = .avg
        case "min": op = .min
        case "max": op = .max
        default: return .failure(.undefinedIdentifier)
        }
        return SmartMathUnitAlgebra.aggregate(values, op: op, rates: rates)
    }

    /// Financial functions aligned with Soulver workflows:
    /// - `compound(principal, rate, periods [, compoundsPerYear])` / `fv(...)`
    /// - `pmt(principal, annualRate, months)` / `loan(...)` / `mortgage(...)`
    /// - `roi(initialCost, finalValue)` -> percentage (`%`)
    private static func evaluateFinancialFunction(
        _ fn: String,
        args: [CalcQuantity],
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError>? {
        switch fn {
        case "compound", "fv":
            guard args.count == 3 || args.count == 4 else { return .failure(.syntaxError) }
            let principal = args[0].number.doubleValue
            let rate = args[1].number.doubleValue
            let periods = args[2].number.doubleValue
            let freq = args.count == 4 ? args[3].number.doubleValue : 1.0
            guard principal.isFinite, rate.isFinite, periods.isFinite, freq.isFinite else {
                return .failure(.overflow)
            }
            guard principal >= 0, rate >= 0, periods >= 0, freq > 0 else {
                return .failure(.domainError)
            }
            if principal == 0 {
                return .success(CalcQuantity(number: .zero, unit: args[0].unit))
            }
            if rate == 0 || periods == 0 {
                return .success(CalcQuantity(number: args[0].number, unit: args[0].unit))
            }
            let periodicRate = rate / freq
            let totalPeriods = periods * freq
            let base = 1.0 + periodicRate
            guard base.isFinite, totalPeriods.isFinite else { return .failure(.overflow) }
            let factor = pow(base, totalPeriods)
            if factor.isNaN { return .failure(.domainError) }
            guard factor.isFinite else { return .failure(.overflow) }
            let result = principal * factor
            guard result.isFinite else { return .failure(.overflow) }
            return .success(CalcQuantity(number: CalcNumber.fromDouble(result) ?? .double(result), unit: args[0].unit))

        case "pmt", "loan", "mortgage":
            guard args.count == 3 else { return .failure(.syntaxError) }
            let principal = args[0].number.doubleValue
            let annualRate = args[1].number.doubleValue
            let months = args[2].number.doubleValue
            guard principal.isFinite, annualRate.isFinite, months.isFinite else {
                return .failure(.overflow)
            }
            guard principal >= 0, annualRate >= 0, months > 0 else {
                return .failure(.domainError)
            }
            if principal == 0 {
                return .success(CalcQuantity(number: .zero, unit: args[0].unit))
            }
            if annualRate == 0 {
                return CalcNumber.divide(args[0].number, args[2].number)
                    .map { CalcQuantity(number: $0, unit: args[0].unit) }
            }
            let monthlyRate = annualRate / 12.0
            let logFactor = months * log1p(monthlyRate)
            guard logFactor.isFinite, logFactor <= 709.0 else { return .failure(.overflow) }
            let factor = exp(logFactor)
            let denom = expm1(logFactor)
            guard factor.isFinite, denom.isFinite, denom != 0 else { return .failure(.overflow) }
            let payment = principal * (monthlyRate * factor) / denom
            if payment.isNaN { return .failure(.domainError) }
            guard payment.isFinite else { return .failure(.overflow) }
            return .success(CalcQuantity(number: CalcNumber.fromDouble(payment) ?? .double(payment), unit: args[0].unit))

        case "roi":
            guard args.count == 2 else { return .failure(.syntaxError) }
            let cost = args[0].number.doubleValue
            let finalValue = args[1].number.doubleValue
            guard cost.isFinite, finalValue.isFinite else { return .failure(.overflow) }
            if cost == 0 { return .failure(.divisionByZero) }
            if cost < 0 { return .failure(.domainError) }
            switch SmartMathUnitAlgebra.combineAddSub(args[1], args[0], isAdd: false, rates: rates) {
            case .failure(let err): return .failure(err)
            case .success(let gain):
                switch SmartMathUnitAlgebra.combineMulDiv(gain, args[0], isMul: false, rates: rates) {
                case .failure(let err): return .failure(err)
                case .success(let ratio):
                    return CalcNumber.multiply(ratio.number, .hundred)
                        .map { CalcQuantity(number: $0, unit: "%") }
                }
            }

        default:
            return nil
        }
    }
}
