import Foundation
import Providers

/// What requests to the model used, as its service counted it.
struct TaskSpending: Codable, Equatable {
    /// Requests sent, and how many of them came back with a count. One that was cut off has none.
    var requests = 0
    var counted = 0
    /// Tokens. `cached` is the part of `input` the service had kept.
    var input = 0
    var cached = 0
    var output = 0
    /// Estimated from list prices. Nil once a request had no known price.
    var dollars: Double? = 0

    mutating func add(_ usage: TokenUsage, dollars cost: Double?) {
        counted += 1
        input += usage.input
        cached += usage.cached
        output += usage.output
        dollars = dollars.flatMap { total in cost.map { total + $0 } }
    }

    mutating func add(_ other: TaskSpending) {
        requests += other.requests
        counted += other.counted
        input += other.input
        cached += other.cached
        output += other.output
        dollars = dollars.flatMap { total in other.dollars.map { total + $0 } }
    }

    // MARK: Words

    /// `$0.018`, or the tokens where there is no price. A plus sign says that it was at least that much. Empty before the first count.
    func amount(isOver: Bool = true) -> String {
        guard counted > 0 else { return "" }
        let more = isOver && counted < requests ? "+" : ""
        guard let dollars else { return Self.count(input + output) + more + " tokens" }
        return Self.money(dollars) + more
    }

    /// A task on a small model can cost far less than a cent.
    static func money(_ dollars: Double) -> String {
        dollars < 0.0001 ? "<$0.0001" : String(format: dollars < 0.01 ? "$%.4f" : dollars < 1 ? "$%.3f" : "$%.2f", dollars)
    }

    static func count(_ tokens: Int) -> String { tokens.formatted(.number.locale(Locale(identifier: "en_US"))) }
}
