import Foundation

/// A numeric value paired with an optional physical/currency/percentage unit.
public struct CalcQuantity: Sendable, Equatable {
    public let number: CalcNumber
    public let unit: String?

    public init(number: CalcNumber, unit: String? = nil) {
        self.number = number
        self.unit = unit
    }

    public static let zero = CalcQuantity(number: .zero, unit: nil)
}

public enum CalcAggregateOp: Sendable, Equatable {
    case sum
    case avg
    case min
    case max
}

/// Shared unit algebra used consistently by `+`/`-`, `*`/`/`, `subtotal`, `total`, `avg`,
/// sheet `grandTotal`/`average`, and range functions (`sum`/`avg`/`min`/`max`).
public enum SmartMathUnitAlgebra {

    public enum UnitDimension: Equatable, Sendable {
        case unitless
        case currency(code: String)
        case linear(groupIndex: Int, key: String)
        case temperature(key: String)
        case percent
        case other(String)
    }

    // MARK: - Unit Tables

    public static let unitGroups: [[String: Decimal]] = [
        // Length (meter)
        [
            "mm": Decimal(string: "0.001")!,
            "cm": Decimal(string: "0.01")!,
            "m": Decimal(1),
            "km": Decimal(1000),
            "in": Decimal(string: "0.0254")!,
            "inch": Decimal(string: "0.0254")!,
            "ft": Decimal(string: "0.3048")!,
            "yd": Decimal(string: "0.9144")!,
            "mi": Decimal(string: "1609.344")!,
            "mile": Decimal(string: "1609.344")!
        ],
        // Mass (gram)
        [
            "mg": Decimal(string: "0.001")!,
            "g": Decimal(1),
            "kg": Decimal(1000),
            "t": Decimal(1_000_000),
            "ton": Decimal(1_000_000),
            "oz": Decimal(string: "28.349523125")!,
            "lb": Decimal(string: "453.59237")!,
            "lbs": Decimal(string: "453.59237")!,
            "근": Decimal(600)
        ],
        // Data (binary byte)
        [
            "b": Decimal(1),
            "byte": Decimal(1),
            "bytes": Decimal(1),
            "kb": Decimal(1024),
            "kib": Decimal(1024),
            "mb": Decimal(1_048_576),
            "mib": Decimal(1_048_576),
            "gb": Decimal(1_073_741_824),
            "gib": Decimal(1_073_741_824),
            "tb": Decimal(1_099_511_627_776),
            "tib": Decimal(1_099_511_627_776),
            "pb": Decimal(1_125_899_906_842_624)
        ],
        // Area (square meter, including Korean pyeong)
        [
            "m2": Decimal(1),
            "sqm": Decimal(1),
            "km2": Decimal(1_000_000),
            "ft2": Decimal(string: "0.09290304")!,
            "sqft": Decimal(string: "0.09290304")!,
            "ha": Decimal(10_000),
            "acre": Decimal(string: "4046.8564224")!,
            "평": Decimal(string: "3.305785124")!,
            "pyeong": Decimal(string: "3.305785124")!
        ],
        // Time (second)
        [
            "ms": Decimal(string: "0.001")!,
            "s": Decimal(1),
            "sec": Decimal(1),
            "min": Decimal(60),
            "h": Decimal(3600),
            "hr": Decimal(3600),
            "hour": Decimal(3600),
            "hours": Decimal(3600),
            "day": Decimal(86400),
            "days": Decimal(86400),
            "wk": Decimal(604800),
            "week": Decimal(604800),
            "weeks": Decimal(604800)
        ],
        // Volume (milliliter)
        [
            "ml": Decimal(1),
            "l": Decimal(1000),
            "liter": Decimal(1000),
            "liters": Decimal(1000),
            "cup": Decimal(string: "236.5882365")!,
            "floz": Decimal(string: "29.5735295625")!,
            "gal": Decimal(string: "3785.411784")!,
            "gallon": Decimal(string: "3785.411784")!
        ],
        // Speed (m/s)
        [
            "m/s": Decimal(1),
            "km/h": Decimal(string: "0.2777777778")!,
            "kph": Decimal(string: "0.2777777778")!,
            "mph": Decimal(string: "0.44704")!
        ]
    ]

    public static let allKnownUnits: Set<String> = {
        var s: Set<String> = ["c", "f", "k", "°c", "°f", "℃", "℉"]
        for g in unitGroups {
            s.formUnion(g.keys)
        }
        return s
    }()

    /// Identifiers that must never be consumed as inline unit suffixes after a number.
    private static let nonSuffixKeywords: Set<String> = [
        "to", "in", "of", "off", "on", "as", "is", "what",
        "e", "pi", "prev", "last", "subtotal", "total", "sum", "avg", "average",
        "min", "max", "sqrt", "abs", "round", "floor", "ceil", "sin", "cos", "tan", "log", "ln", "exp",
        "compound", "fv", "pmt", "loan", "mortgage", "roi"
    ]

    public static func canonicalCurrency(_ raw: String) -> String {
        switch raw.uppercased() {
        case "원": return "KRW"
        case "달러": return "USD"
        case "엔": return "JPY"
        case "유로": return "EUR"
        case "파운드": return "GBP"
        case "위안": return "CNY"
        default: return raw.uppercased()
        }
    }

    public static func normalizeTempUnit(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "c", "°c", "℃": return "c"
        case "f", "°f", "℉": return "f"
        case "k": return "k"
        default: return nil
        }
    }

    public static func classifyUnit(_ raw: String?, rates: [String: Double]) -> UnitDimension {
        guard let raw else { return .unitless }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .unitless }
        if trimmed == "%" { return .percent }

        let code = canonicalCurrency(trimmed)
        if rates[code] != nil {
            return .currency(code: code)
        }
        if let t = normalizeTempUnit(trimmed) {
            return .temperature(key: t)
        }
        let lower = trimmed.lowercased()
        for (idx, group) in unitGroups.enumerated() {
            if group[lower] != nil {
                return .linear(groupIndex: idx, key: lower)
            }
        }
        return .other(lower)
    }

    /// Returns a display unit string if `ident` is a valid standalone unit or currency suffix
    /// (e.g., `1 km`, `500 m`, `10 USD`, `512 GB`, `10,000원`).
    public static func standaloneUnitDisplay(_ ident: String, rates: [String: Double]) -> String? {
        let lower = ident.lowercased()
        if nonSuffixKeywords.contains(lower) { return nil }
        let code = canonicalCurrency(ident)
        if rates[code] != nil {
            return code
        }
        if let t = normalizeTempUnit(ident) {
            return t.uppercased()
        }
        if allKnownUnits.contains(lower) {
            return ident
        }
        return nil
    }

    // MARK: - Conversion

    public static func convert(
        _ qty: CalcQuantity,
        toUnit targetUnit: String,
        targetDim: UnitDimension,
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        let srcDim = classifyUnit(qty.unit, rates: rates)
        if srcDim == targetDim {
            return .success(CalcQuantity(number: qty.number, unit: targetUnit))
        }

        switch (srcDim, targetDim) {
        case (.currency(let srcCode), .currency(let dstCode)):
            guard let srcRateD = rates[srcCode], let dstRateD = rates[dstCode],
                  srcRateD > 0, dstRateD > 0,
                  let srcRate = CalcNumber.fromDouble(srcRateD),
                  let dstRate = CalcNumber.fromDouble(dstRateD) else {
                return .failure(.incompatibleUnits)
            }
            switch CalcNumber.divide(qty.number, srcRate) {
            case .failure(let err): return .failure(err)
            case .success(let usd):
                return CalcNumber.multiply(usd, dstRate).map { CalcQuantity(number: $0, unit: targetUnit) }
            }

        case (.linear(let g1, let k1), .linear(let g2, let k2)) where g1 == g2:
            guard let f1 = unitGroups[g1][k1], let f2 = unitGroups[g2][k2] else {
                return .failure(.incompatibleUnits)
            }
            switch CalcNumber.multiply(qty.number, .decimal(f1)) {
            case .failure(let err): return .failure(err)
            case .success(let base):
                return CalcNumber.divide(base, .decimal(f2)).map { CalcQuantity(number: $0, unit: targetUnit) }
            }

        case (.temperature(let t1), .temperature(let t2)):
            let v = qty.number.doubleValue
            let celsius: Double
            switch t1 {
            case "c": celsius = v
            case "f": celsius = (v - 32.0) * 5.0 / 9.0
            default: celsius = v - 273.15
            }
            let out: Double
            switch t2 {
            case "c": out = celsius
            case "f": out = celsius * 9.0 / 5.0 + 32.0
            default: out = celsius + 273.15
            }
            let num = CalcNumber.fromDouble(out) ?? .double(out)
            return .success(CalcQuantity(number: num, unit: targetUnit))

        default:
            return .failure(.incompatibleUnits)
        }
    }

    // MARK: - Unified Binary Operations

    /// Unified `+` / `-` rule:
    /// - Unitless + unitless -> unitless
    /// - Unitless + unit(U) or unit(U) + unitless -> adopts U (matches Soulver `+` behavior)
    /// - Same unit family (e.g. `km` + `m`, `USD` + `KRW`) -> converts RHS to LHS unit and keeps LHS unit
    /// - Different unit families (e.g. `KRW` + `m2`, `km` + `kg`) -> `.failure(.incompatibleUnits)`
    public static func combineAddSub(
        _ lhs: CalcQuantity,
        _ rhs: CalcQuantity,
        isAdd: Bool,
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        let lDim = classifyUnit(lhs.unit, rates: rates)
        let rDim = classifyUnit(rhs.unit, rates: rates)

        switch (lDim, rDim) {
        case (.unitless, .unitless):
            let res = isAdd ? CalcNumber.add(lhs.number, rhs.number) : CalcNumber.subtract(lhs.number, rhs.number)
            return res.map { CalcQuantity(number: $0, unit: nil) }

        case (.unitless, _):
            let res = isAdd ? CalcNumber.add(lhs.number, rhs.number) : CalcNumber.subtract(lhs.number, rhs.number)
            return res.map { CalcQuantity(number: $0, unit: rhs.unit) }

        case (_, .unitless):
            let res = isAdd ? CalcNumber.add(lhs.number, rhs.number) : CalcNumber.subtract(lhs.number, rhs.number)
            return res.map { CalcQuantity(number: $0, unit: lhs.unit) }

        default:
            guard let targetUnit = lhs.unit else { return .failure(.incompatibleUnits) }
            switch convert(rhs, toUnit: targetUnit, targetDim: lDim, rates: rates) {
            case .failure(let err): return .failure(err)
            case .success(let convertedRhs):
                let res = isAdd
                    ? CalcNumber.add(lhs.number, convertedRhs.number)
                    : CalcNumber.subtract(lhs.number, convertedRhs.number)
                return res.map { CalcQuantity(number: $0, unit: targetUnit) }
            }
        }
    }

    public static func combineMulDiv(
        _ lhs: CalcQuantity,
        _ rhs: CalcQuantity,
        isMul: Bool,
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        let lDim = classifyUnit(lhs.unit, rates: rates)
        let rDim = classifyUnit(rhs.unit, rates: rates)

        if isMul {
            let unit: String?
            if lDim == .unitless { unit = rhs.unit }
            else if rDim == .unitless { unit = lhs.unit }
            else { unit = nil }
            return CalcNumber.multiply(lhs.number, rhs.number).map { CalcQuantity(number: $0, unit: unit) }
        } else {
            if rDim == .unitless {
                return CalcNumber.divide(lhs.number, rhs.number).map { CalcQuantity(number: $0, unit: lhs.unit) }
            }
            if lDim == .unitless {
                return CalcNumber.divide(lhs.number, rhs.number).map { CalcQuantity(number: $0, unit: nil) }
            }
            // Same-family division cancels units into a dimensionless ratio (e.g. 1 km / 500 m = 2)
            guard let targetUnit = lhs.unit else { return .failure(.incompatibleUnits) }
            switch convert(rhs, toUnit: targetUnit, targetDim: lDim, rates: rates) {
            case .failure(let err): return .failure(err)
            case .success(let convertedRhs):
                return CalcNumber.divide(lhs.number, convertedRhs.number).map { CalcQuantity(number: $0, unit: nil) }
            }
        }
    }

    // MARK: - Unified Aggregation (`subtotal`, `total`, `avg`, `grandTotal`, `sum`/`avg`/`min`/`max`)

    public static func aggregate(
        _ items: [CalcQuantity],
        op: CalcAggregateOp,
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        guard !items.isEmpty else {
            return .success(.zero)
        }

        // Determine target unit from the first unit-bearing item (if any)
        var targetUnit: String? = nil
        var targetDim: UnitDimension = .unitless
        for item in items {
            let dim = classifyUnit(item.unit, rates: rates)
            if dim != .unitless {
                targetUnit = item.unit
                targetDim = dim
                break
            }
        }

        // Convert every item into targetUnit (unitless adopts targetUnit consistently with `+`)
        var aligned: [CalcNumber] = []
        aligned.reserveCapacity(items.count)
        for item in items {
            let dim = classifyUnit(item.unit, rates: rates)
            if dim == .unitless || targetDim == .unitless {
                aligned.append(item.number)
            } else if let targetUnit {
                switch convert(item, toUnit: targetUnit, targetDim: targetDim, rates: rates) {
                case .failure(let err): return .failure(err)
                case .success(let converted): aligned.append(converted.number)
                }
            }
        }

        switch op {
        case .sum:
            var total = CalcNumber.zero
            for n in aligned {
                switch CalcNumber.add(total, n) {
                case .success(let s): total = s
                case .failure(let err): return .failure(err)
                }
            }
            return .success(CalcQuantity(number: total, unit: targetUnit))

        case .avg:
            var total = CalcNumber.zero
            for n in aligned {
                switch CalcNumber.add(total, n) {
                case .success(let s): total = s
                case .failure(let err): return .failure(err)
                }
            }
            return CalcNumber.divide(total, .decimal(Decimal(aligned.count)))
                .map { CalcQuantity(number: $0, unit: targetUnit) }

        case .min:
            let m = aligned.min(by: { $0.doubleValue < $1.doubleValue }) ?? .zero
            return .success(CalcQuantity(number: m, unit: targetUnit))

        case .max:
            let m = aligned.max(by: { $0.doubleValue < $1.doubleValue }) ?? .zero
            return .success(CalcQuantity(number: m, unit: targetUnit))
        }
    }

    // MARK: - Unified Formatting

    public static func format(
        _ qty: CalcQuantity,
        rates: [String: Double],
        maxFractionDigits: Int = 6
    ) -> (number: CalcNumber, formatted: String, unit: String?, kind: CalcLineKind) {
        let dim = classifyUnit(qty.unit, rates: rates)
        switch dim {
        case .currency(let code):
            let rounded = qty.number.roundedForCurrency(code)
            let digits = CalcNumber.currencyFractionDigits(for: code)
            let fmt = "\(rounded.formatted(maxFractionDigits: digits, fixedFractionDigits: digits)) \(code)"
            return (rounded, fmt, code, .currency)
        case .percent:
            return (qty.number, "\(qty.number.formatted(maxFractionDigits: 2))%", "%", .expression)
        case .linear, .temperature, .other:
            let label = qty.unit ?? ""
            return (qty.number, "\(qty.number.formatted(maxFractionDigits: 4)) \(label)", label, .unit)
        case .unitless:
            return (qty.number, qty.number.formatted(maxFractionDigits: maxFractionDigits), nil, .expression)
        }
    }
}
