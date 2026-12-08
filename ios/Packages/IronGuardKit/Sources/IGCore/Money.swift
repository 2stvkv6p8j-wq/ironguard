import Foundation

/// Money as integer minor units. EUR by default; any ISO 4217 code is accepted.
/// Arithmetic never uses floating point, so balances are exact.
public struct Money: Hashable, Codable, Sendable, Comparable {
    public static let maxMinorUnits = 10_000_000_000 // 100 million in major units: keeps all math within Int64

    public var minorUnits: Int
    public var currency: String

    public init(minorUnits: Int, currency: String = "EUR") {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public static func eur(_ cents: Int) -> Money { Money(minorUnits: cents, currency: "EUR") }

    /// Parse user input like "12,50" or "12.50" in the given locale. Returns nil for invalid,
    /// negative-looking or absurdly large amounts.
    public static func parse(_ text: String, currency: String = "EUR", locale: Locale = .current) -> Money? {
        let digits = Self.fractionDigits(currency)
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.generatesDecimalNumbers = true
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var number = f.number(from: trimmed) as? NSDecimalNumber
        if number == nil { // accept either separator regardless of locale
            let alt = trimmed.replacingOccurrences(of: ",", with: ".")
            number = NSDecimalNumber(string: alt, locale: Locale(identifier: "en_US_POSIX"))
            if number == .notANumber { number = nil }
        }
        guard let value = number, value.compare(NSDecimalNumber.zero) != .orderedAscending else { return nil }
        let scaled = value.multiplying(byPowerOf10: Int16(digits))
            .rounding(accordingToBehavior: NSDecimalNumberHandler(roundingMode: .plain, scale: 0,
                                                                  raiseOnExactness: false, raiseOnOverflow: false,
                                                                  raiseOnUnderflow: false, raiseOnDivideByZero: false))
        let minor = scaled.intValue
        guard minor <= maxMinorUnits else { return nil }
        return Money(minorUnits: minor, currency: currency)
    }

    public static func fractionDigits(_ currency: String) -> Int {
        switch currency.uppercased() {
        case "JPY", "KRW", "ISK", "HUF": return 0
        default: return 2
        }
    }

    public func formatted(locale: Locale = .current, showSign: Bool = false) -> String {
        let digits = Self.fractionDigits(currency)
        let value = Decimal(minorUnits) / pow(Decimal(10), digits)
        var style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
        if showSign { style = style.sign(strategy: .always()) }
        return value.formatted(style)
    }

    public static func < (lhs: Money, rhs: Money) -> Bool { lhs.minorUnits < rhs.minorUnits }
}
