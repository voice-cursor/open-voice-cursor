import AppKit
import LiveExecution

extension EngineDesktop {
    internal func handleEvent(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws -> Bool {
        if let reason = heldRefusal(step) {
            refuse(step, reason, batch: &batch)
            return true
        }
        if let drag = held.drag {
            switch step {
            case .pointer(.move, let pixel):
                let site = try batch.view.dropPoint(pixel, on: window)
                await EngineOwnWindows.settle()
                try await drag.move(to: site)
                recordDragMotion()
                return true
            case .glide(let pixel, let speed):
                let site = try batch.view.dropPoint(pixel, on: window)
                await EngineOwnWindows.settle()
                try await drag.move(to: site, speed: speed)
                recordDragMotion()
                return true
            case .release:
                try held.completeDrag()
                held.releaseAll()
                recordDragEnd()
                return true
            case .lift(let name) where held.button == name:
                try held.completeDrag()
                recordDragEnd()
                return true
            default: break
            }
        }
        if case .drag(let first, let last) = step {
            try await lane.pace()
            try validate(token)
            try await awaitStillPointer(before: step, token: token)
            await EngineDesktopInput.settleHands()
            try validate(token)
            let site = try batch.view.dropPoint(last, on: window)
            _ = try batch.view.heldPoint(first, on: window)
            await EngineOwnWindows.settle()
            try beginHold(.anchor(first), batch: &batch)
            guard let drag = held.drag else { throw EngineInputFailure.inputUnavailable }
            try await drag.move(to: site)
            try validate(token)
            try held.completeDrag()
            recordDragEnd()
            return true
        }
        return try await handleStream(step, batch: &batch, token: token)
    }

    /// What cannot be done while keys or a mouse button are held, and why.
    private func heldRefusal(_ step: DesktopStep) -> String? {
        switch step {
        case .pointer(.click, _), .pointer(.double, _), .pointer(.context, _), .pointer(.select, _),
             .anchor, .button, .drag:
            return held.drag != nil ? "Mouse button is already held." : nil
        default:
            return keyRefusal(step)
        }
    }

    private func keyRefusal(_ step: DesktopStep) -> String? {
        switch step {
        case .write, .dictate, .begin:
            return held.keys.isEmpty ? nil : "Use release before text when any keys or modifiers are held."
        case .hotkey:
            return held.active ? "Use release before a symbolic hotkey when keys or mouse buttons are held." : nil
        case .confirm:
            return held.active ? "Use release before confirm." : nil
        case .key(let chord):
            guard let main = chord.components(separatedBy: "+").last, held.keys.contains(main) else { return nil }
            return "\(main) is already held. Use release before tapping it."
        default:
            return nil
        }
    }

    /// The command is not sent. The model reads why, and the rest of that reply is not carried out.
    internal func refuse(_ step: DesktopStep, _ reason: String, batch: inout Batch) {
        EngineTrace.record("input", ["step": step.line, "result": "refused " + reason])
        receipts.append("\(step.line) not sent: \(reason)")
        batch.refused = true
        batch.closed = true
    }

    private func recordDragMotion() {
        let stamp = mach_absolute_time()
        lastPost = stamp
        timeline.history.posted(stamp)
        lastProgress = .now
    }

    private func recordDragEnd() {
        if held.button == nil { receipts.append("mouse button released") }
        recordDragMotion()
    }

    private func handleStream(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws -> Bool {
        switch step {
        case .sleep(let milliseconds):
            guard !batch.typing.active else { throw DesktopReply.Failure.invalid }
            try await Task.sleep(for: .milliseconds(milliseconds))
            try validate(token)
            guard batch.view.isCurrent(on: window) else { throw EngineSubmission.Failure.changedScene }
        case .delta(let id, let value):
            let part = try batch.typing.append(value, id: id)
            try await stream(part, batch: &batch, token: token)
        case .ready(let id):
            let part = try batch.typing.finish(id)
            try await stream(part, batch: &batch, token: token)
            keyboard.wrote(batch.emitted)
            batch.lease = nil
            batch.emitted = ""
            if let receipt = try await refreshAfterInput(.write(""), batch: &batch, token: token) {
                receipts.append(receipt)
            }
        case .cancelled(let id):
            guard batch.typing.owns(id) else { throw DesktopReply.Failure.invalid }
            throw EngineInputFailure.inputUnavailable
        default:
            return try await beginStreamed(step, batch: &batch)
        }
        return true
    }

    private func beginStreamed(_ step: DesktopStep, batch: inout Batch) async throws -> Bool {
        guard !batch.typing.active else { throw DesktopReply.Failure.invalid }
        switch step {
        case .anchor, .button, .hold: await EngineDesktopInput.settleHands()
        default: break
        }
        switch step {
        case .anchor(let point), .button(_, let point):
            // The press must land on what the picture shows there, not on an Open Voice Cursor window above it.
            _ = try batch.view.heldPoint(point, on: window)
            await EngineOwnWindows.settle()
        default: break
        }
        return try beginEvent(step, batch: &batch)
    }

    private func beginHold(_ step: DesktopStep, batch: inout Batch) throws {
        guard batch.view.isCurrent(on: window) else { throw EngineInputFailure.staleScene }
        switch step {
        case .hold(let key):
            try held.press(key, view: batch.view, desktop: self)
        case .anchor(let point), .button(_, let point):
            let button: String
            if case .button(let name, _) = step { button = name } else { button = "primary" }
            let location = try batch.view.heldPoint(point, on: window)
            try held.start(button, at: location, in: window)
        default: throw DesktopReply.Failure.invalid
        }
        timeline.history.attempt()
        recovery.beginInput()
        recovery.resolve(.posted)
        live.issued(step)
        recordEarlyInput(step)
        let stamp = mach_absolute_time()
        lastPost = stamp
        timeline.history.posted(stamp)
        lastProgress = .now
        batch.posted = true
        batch.settled = false
        receipts.append("mouse button down")
    }

    private func beginEvent(_ step: DesktopStep, batch: inout Batch) throws -> Bool {
        switch step {
        case .begin(let id):
            guard modifiers.isEmpty, batch.view.isCurrent(on: window), let pid = EngineWindow.frontmost,
                  let field = batch.view.focus else { throw EngineInputFailure.focusChanged }
            try keyboard.beginWrite(field, pid: pid)
            try batch.typing.begin(id)
            batch.lease = batch.view
        case .anchor, .button, .hold: try beginHold(step, batch: &batch)
        case .lift(let name): try held.lift(name)
        case .release: held.releaseAll()
        default: return try overlayEvent(step, batch: &batch)
        }
        return true
    }

    private func overlayEvent(_ step: DesktopStep, batch: inout Batch) throws -> Bool {
        switch step {
        case .mark, .drawing:
            if let result = try annotations.show(step, view: batch.view, window: window) {
                receipts.append(result)
            }
        case .clearAnnotations: annotations.clear(display: window.screenID)
        default: return try sessionEvent(step, batch: &batch)
        }
        return true
    }

    private func sessionEvent(_ step: DesktopStep, batch: inout Batch) throws -> Bool {
        switch step {
        case .hangup:
            hangupRequested = true
            batch.finished = true
        default: return false
        }
        return true
    }

    private func stream(_ fragment: String, batch: inout Batch, token: UUID) async throws {
        guard !fragment.isEmpty else { return }
        guard let lease = batch.lease else {
            throw EngineInputFailure.focusChanged
        }
        try await lane.pace()
        try validate(token)
        timeline.history.attempt()
        recovery.beginInput()
        let result = try await lease.typeFragment(fragment, in: window)
        try validate(token)
        recovery.resolve(result)
        if result == .refused || result == .applicationUnavailable { timeline.history.refuse() }
        guard result == .posted else { throw EngineInputFailure.focusChanged }
        if batch.emitted.isEmpty {
            recordEarlyInput(.write(""))
            receipts.append("typing started")
            live.issued(.write(""))
        }
        batch.emitted += fragment
        timeline.history.written(totalBytes: batch.emitted.utf8.count)
        batch.posted = true
        batch.requiresNewCoordinates = true
        batch.settled = false
        let stamp = mach_absolute_time()
        lastPost = stamp
        lastProgress = .now
        timeline.history.posted(stamp)
    }
}
