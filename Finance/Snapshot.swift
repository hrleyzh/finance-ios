import Foundation

struct Account: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let institution: String
    let category: String
    let currency: String
    let amountMinor: Int64
    let note: String
    let asOf: String
    var valuation: EquityValuation? = nil
    var amount: Double { Double(amountMinor) / 100 }
}
struct HistoryValue: Codable, Equatable {
    let date: String
    let totalMinor: Int64
    let currency: String
    let source: String
}
struct HistoryChunkRef: Codable, Equatable { let month: String; let digest: String }
struct Snapshot: Codable, Equatable {
    let schemaVersion: Int
    let capturedAt: String
    let asOf: String
    let cadPerUSD: String
    let fxAsOf: String
    let accounts: [Account]
    let history: [HistoryValue]
    let notes: [String]
    /// Chunked heads carry history as sealed monthly chunks instead of inline.
    var historyChunks: [HistoryChunkRef]? = nil
    func with(history: [HistoryValue]) -> Snapshot {
        Snapshot(schemaVersion: schemaVersion, capturedAt: capturedAt, asOf: asOf, cadPerUSD: cadPerUSD, fxAsOf: fxAsOf,
                 accounts: accounts, history: history, notes: notes, historyChunks: nil)
    }
    var rate: Decimal { Decimal(string: cadPerUSD, locale: Locale(identifier: "en_US_POSIX")) ?? 1 }
    var totalUSD: Double { accounts.reduce(0) { $0 + usd($1) } }
    func usd(_ account: Account) -> Double { converted(minor: account.amountMinor, from: account.currency, to: "USD") }
    func converted(minor: Int64, from: String, to: String) -> Double {
        let native = Decimal(minor) / 100
        let value = from == to ? native : (from == "CAD" ? native / rate : native * rate)
        return NSDecimalNumber(decimal: value).doubleValue
    }
    /// Parses a strict `yyyy-MM-dd` UTC day. Done by hand because every history point goes through
    /// it on each range or currency change, and a `DateFormatter` round trip is far slower.
    static func date(_ value: String) -> Date? {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var result = 0
            for byte in bytes[range] {
                guard (48...57).contains(byte) else { return nil }
                result = result * 10 + Int(byte - 48)
            }
            return result
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              year > 0, (1...12).contains(month) else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...lengths[month - 1]).contains(day) else { return nil }
        // Days since 1970-01-01 in the proleptic Gregorian calendar (Hinnant's days_from_civil).
        let y = month <= 2 ? year - 1 : year
        let era = y / 400, yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return Date(timeIntervalSince1970: Double(era * 146_097 + dayOfEra - 719_468) * 86_400)
    }
    static func decode(_ data: Data) throws -> Snapshot {
        guard data.count <= 500_000 else { throw SnapshotError.invalid }
        let result = try JSONDecoder().decode(Snapshot.self, from: data)
        try result.validate()
        return result
    }
    func validate() throws {
        let currencies = ["CAD", "USD"]
        let categories = ["Cash", "Family investments", "Investments", "Business funds", "Credit cards", "RSUs"]
        guard schemaVersion == 2, Self.date(asOf) != nil, Self.date(fxAsOf) != nil, fxAsOf <= asOf, asOf <= String(capturedAt.prefix(10)),
              ISO8601DateFormatter.fractional.date(from: capturedAt) != nil,
              cadPerUSD.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil,
              let rate = Decimal(string: cadPerUSD), rate > 0, rate < 100,
              !accounts.isEmpty, accounts.count <= 100,
              Set(accounts.map(\.id)).count == accounts.count,
              accounts.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && currencies.contains($0.currency) && categories.contains($0.category) && ($0.category != "Credit cards" || $0.amountMinor <= 0) && $0.amountMinor > -1_000_000_000_000 && $0.amountMinor < 1_000_000_000_000 && Self.date($0.asOf) != nil && $0.asOf <= asOf }),
              history.count <= 10_000,
              history.allSatisfy({ Self.date($0.date) != nil && $0.date <= asOf && currencies.contains($0.currency) && !$0.source.isEmpty && $0.totalMinor > -1_000_000_000_000 && $0.totalMinor < 1_000_000_000_000 }),
              Set(history.map(\.date)).count == history.count,
              history.map(\.date) == history.map(\.date).sorted()
        else { throw SnapshotError.invalid }
        for account in accounts {
            if account.category == "RSUs" {
                guard let valuation = account.valuation, account.currency == "USD",
                      try valuation.amountMinor(asOf: account.asOf) == account.amountMinor else { throw SnapshotError.invalid }
            } else if account.valuation != nil { throw SnapshotError.invalid }
        }
    }
}
enum SnapshotError: Error { case invalid, noConnection, unauthorized, unavailable, invalidResponse, rollback }
extension ISO8601DateFormatter {
    static var fractional: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
