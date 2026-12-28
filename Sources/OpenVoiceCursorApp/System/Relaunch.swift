import AppKit

/// After a change to Screen Recording, System Settings quits the app and then opens it again. Sometimes it leaves out the
/// second half, and the app seems to have crashed in the middle of the setup. So the app sees to it itself.
@MainActor enum Relaunch {
    /// System Settings, and the part of it that holds Privacy & Security, which is the one that sends the request.
    static let settings: Set<String> = ["com.apple.systempreferences", "com.apple.settings.PrivacySecurity.extension"]

    /// The bundle ID of the app whose request to quit is being answered; nil for Quit in the app's own menus.
    static func quitSender() -> String? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEQuitApplication),
              let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value else { return nil }
        return bundleID(of: sender)
    }

    /// Goes by the file the process runs, because a part of System Settings does not count as a running app.
    static func bundleID(of process: Int32) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(process, &path, UInt32(path.count)) > 0 else { return nil }
        // <bundle>/Contents/MacOS/<file>
        let file = URL(fileURLWithPath: String(cString: path))
        return Bundle(url: file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())?.bundleIdentifier
    }

    /// Leaves a helper behind that opens the app once this process is gone. If System Settings was faster, that only
    /// brings the app forward. It gives up after half a minute, when the app did not quit after all.
    static func afterQuit(of process: Int32 = ProcessInfo.processInfo.processIdentifier, app: String = Bundle.main.bundlePath,
                          with opener: String = "/usr/bin/open") {
        let wait = """
        n=0
        while kill -0 "$1" 2>/dev/null; do n=$((n + 1)); [ $n -gt 150 ] && exit 1; sleep 0.2; done
        sleep 1
        exec "$3" "$2"
        """
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", wait, "relaunch", String(process), app, opener]
        (helper.standardInput, helper.standardOutput, helper.standardError) =
            (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try? helper.run()
    }
}
