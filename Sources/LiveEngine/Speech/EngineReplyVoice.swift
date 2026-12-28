import AVFoundation
import Foundation

/// Speaks the answer or question a task ends with. One at a time: a newer one replaces it.
final class EngineReplyVoice {
    typealias Fetch = (String) -> AsyncThrowingStream<Data, Error>

    /// What is being said, from the request for the sound until the room is quiet again. The microphone hears it too.
    private(set) var words: String? { didSet { if words != oldValue { onWords(words) } } }
    var onWords: (String?) -> Void = { _ in }

    private let fetch: Fetch
    private let makeSpeaker: () -> any EngineSpeaker
    private var speaker: (any EngineSpeaker)?
    private var reading: Task<Void, Never>?

    init(fetch: @escaping Fetch, makeSpeaker: @escaping () -> any EngineSpeaker = { SystemSpeaker() }) {
        (self.fetch, self.makeSpeaker) = (fetch, makeSpeaker)
    }

    nonisolated deinit {}

    func say(_ text: String) {
        stop()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        words = text
        let speaker = makeSpeaker(), sound = fetch(text)
        self.speaker = speaker
        reading = Task { [weak self] in
            do {
                for try await frame in sound { try await speaker.play(frame) }
                await speaker.drain()
                // The room and the recognizer still carry the last syllable for a moment.
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                // The answer is on the screen all the same.
                if !Task.isCancelled { EngineLog.log.notice("Reply voice failed") }
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        reading?.cancel()
        reading = nil
        if let speaker { Task { await speaker.stop() } }
        speaker = nil
        words = nil
    }
}

/// Plays one reply. After `stop` it stays silent.
nonisolated protocol EngineSpeaker: Sendable {
    /// Takes 24 kHz mono 16-bit samples and returns before they are heard.
    func play(_ samples: Data) async throws
    /// Returns when everything taken so far has been heard, or the output is gone.
    func drain() async
    func stop() async
}

/// The Mac's sound output, kept off the main thread, where the session posts its input.
private actor SystemSpeaker: EngineSpeaker {
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private var pending = 0
    private var isOver = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var change: (any NSObjectProtocol)?

    func play(_ samples: Data) throws {
        guard !isOver, samples.count >= 2, let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / 2)),
              let output = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBytes { bytes in
            for index in 0..<samples.count / 2 {
                output[index] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32_768
            }
        }
        if change == nil {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            // The engine stops when the output changes, such as headphones that connect. The rest of the reply is not said.
            change = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                Task { await self?.stop() }
            }
            try engine.start()
            player.play()
        }
        pending += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in Task { await self?.played() } }
    }

    private func played() {
        pending -= 1
        if pending == 0 { release() }
    }

    func drain() async {
        guard !isOver, pending > 0 else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func stop() {
        guard !isOver else { return }
        isOver = true
        if let change {
            NotificationCenter.default.removeObserver(change)
            player.stop()
            engine.stop()
        }
        release()
    }

    private func release() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
