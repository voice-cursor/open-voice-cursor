import Darwin
import Foundation

/// A running program's input and output. The program quits when this goes.
final class ProcessPipe {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let patience: Int32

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

    func write(_ data: Data) throws {
        do { try input.fileHandleForWriting.write(contentsOf: data) } catch { throw AgentFailure.closed }
    }

    /// What has come, or the first of what comes in time.
    func read() throws -> Data {
        let descriptor = output.fileHandleForReading.fileDescriptor
        var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&waiting, 1, patience)
        guard ready > 0 else { throw ready == 0 ? AgentFailure.timedOut : .closed }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let count = Darwin.read(descriptor, &chunk, chunk.count)
        guard count > 0 else { throw AgentFailure.closed }
        return Data(chunk[..<count])
    }
}

/// One JSON message on each line.
final class LineWire: Wire {
    private let pipe: ProcessPipe
    private var held = Data()

    init(_ pipe: ProcessPipe) { self.pipe = pipe }

    var isRunning: Bool { pipe.isRunning }

    func send(_ text: String) throws { try pipe.write(Data((text + "\n").utf8)) }

    func receive() throws -> String {
        while true {
            if let end = held.firstIndex(of: 0x0A) {
                defer { held.removeSubrange(...end) }
                return String(decoding: held[..<end], as: UTF8.self)
            }
            held.append(try pipe.read())
        }
    }
}
