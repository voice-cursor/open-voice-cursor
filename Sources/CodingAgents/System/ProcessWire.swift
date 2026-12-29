import Darwin
import Foundation

/// A program that reads and writes one JSON message on each line. It quits when this goes.
final class ProcessWire: Wire {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let patience: Int32
    private var held = Data()

    init(_ program: URL, _ arguments: [String], environment: [String: String], seconds: Int) throws {
        patience = Int32(seconds * 1_000)
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a program that has quit is an error here, not the end of this app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    var isRunning: Bool { process.isRunning }

    func send(_ text: String) throws {
        do { try input.fileHandleForWriting.write(contentsOf: Data((text + "\n").utf8)) } catch { throw AgentFailure.closed }
    }

    func receive() throws -> String {
        let descriptor = output.fileHandleForReading.fileDescriptor
        while true {
            if let end = held.firstIndex(of: 0x0A) {
                defer { held.removeSubrange(...end) }
                return String(decoding: held[..<end], as: UTF8.self)
            }
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, patience)
            guard ready > 0 else { throw ready == 0 ? AgentFailure.timedOut : .closed }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else { throw AgentFailure.closed }
            held.append(contentsOf: chunk[..<count])
        }
    }
}
