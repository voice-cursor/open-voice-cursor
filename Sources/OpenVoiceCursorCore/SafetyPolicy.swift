import Foundation

public enum SafetyPolicy {
    private static let blockedApps: Set<String> = [
        "com.apple.scripteditor2", "com.apple.automator", "com.apple.keychainaccess", "com.apple.passwords",
        "com.1password.1password", "com.bitwarden.desktop", "com.apple.securityagent", "com.apple.loginwindow",
        "com.apple.localauthentication.uiagent", "com.agilebits.onepassword7", "com.1password.1password-launcher",
        "com.apple.shortcuts", "com.apple.security.authorizationhost", "com.lastpass.lastpassmacdesktop",
    ]

    /// Log out and lock screen end the session and leave the user unable to take over.
    private static let blockedChords: Set<String> = ["cmd+shift+q", "cmd+shift+opt+q", "cmd+ctrl+q"]

    public static func isBlocked(app: String) -> Bool {
        blockedApps.contains(app.lowercased())
    }

    public static func isBlocked(_ chord: KeyChord) -> Bool {
        blockedChords.contains(chord.description)
    }
}
