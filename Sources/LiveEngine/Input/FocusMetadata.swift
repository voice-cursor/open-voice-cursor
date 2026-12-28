import AppKit

/// What a focused element calls itself.
@MainActor
struct FocusMetadata {
    let role: String
    let subrole: String?

    static func read(_ element: AXUIElement) -> FocusMetadata? {
        AXUIElementSetMessagingTimeout(element, 0.025)
        func text(_ name: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value as? String
        }
        guard let role = text(kAXRoleAttribute), !role.isEmpty else { return nil }
        return FocusMetadata(role: role, subrole: text(kAXSubroleAttribute))
    }
}
