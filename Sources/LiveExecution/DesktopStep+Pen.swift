import Foundation

/// The fields of a pen on the wire.
private enum PenField: String, CodingKey { case color, fill, width }

extension DesktopStep {
    /// How a drawing is drawn: a color name or #RRGGBB(AA) for the stroke and the fill, and a stroke width
    /// in picture pixels. Absent values keep the host's pen.
    public struct Pen: Decodable, Sendable, Equatable {
        /// Stroke color.
        public let color: String?
        /// Fill color.
        public let fill: String?
        /// Stroke width in picture pixels.
        public let width: Double?

        /// The host's pen.
        public init(color: String? = nil, fill: String? = nil, width: Double? = nil) {
            (self.color, self.fill, self.width) = (color, fill, width)
        }

        /// Reject unknown fields, malformed colors and widths that are not positive.
        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PenField.self)
            color = try values.decodeIfPresent(String.self, forKey: .color)
            fill = try values.decodeIfPresent(String.self, forKey: .fill)
            width = try values.decodeIfPresent(Double.self, forKey: .width)
            for value in [color, fill].compactMap({ $0 }) where !Self.isColor(value) {
                throw DesktopReply.Failure.invalid
            }
            if let width, !(width.isFinite && width > 0 && width <= 100) { throw DesktopReply.Failure.invalid }
        }

        /// The color names a pen accepts.
        public static let names: Set<String> = [
            "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink",
            "brown", "gray", "black", "white"
        ]

        private static func isColor(_ value: String) -> Bool {
            if names.contains(value.lowercased()) { return true }
            guard value.first == "#", [7, 9].contains(value.count) else { return false }
            return value.dropFirst().allSatisfy(\.isHexDigit)
        }
    }
}
