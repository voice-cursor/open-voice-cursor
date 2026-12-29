import Foundation

/// Reads JSON whose shape belongs to someone else and can change: what is missing is nil.
struct JSON {
    let value: Any?

    init(_ value: Any?) { self.value = value }
    init(text: some StringProtocol) { value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) }
    init(data: Data) { value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }

    subscript(key: String) -> JSON { JSON((value as? [String: Any])?[key]) }
    var string: String? { value as? String }
    var number: Double? { (value as? NSNumber)?.doubleValue }
    var isTrue: Bool { (value as? NSNumber)?.boolValue == true }
    var array: [JSON] { (value as? [Any] ?? []).map(JSON.init) }
    var isMissing: Bool { value == nil || value is NSNull }
    var text: String {
        guard let value, !(value is NSNull), let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
