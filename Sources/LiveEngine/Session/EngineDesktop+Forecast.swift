import Foundation
import os
import LiveExecution

extension EngineDesktop {
    /// Plans requested while the user speaks need the socket before a turn exists to reopen it.
    internal func reconnectPlans() {
        guard live.listening, !running, live.reconnect == nil else { return }
        let token = revision
        live.reconnect = Task { [weak self] in
            defer { self?.live.reconnect = nil }
            guard let self, self.revision == token else { return }
            do {
                try self.checkAccess(self.provider)
                try await self.connect()
                guard self.revision == token, !Task.isCancelled else { return }
                EngineLog.log.notice("Desktop planning reconnected")
                self.plans.update()
            } catch {
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    internal func recordRefresh() { if receipts.last != "refreshed" { receipts.append("refreshed") } }
}
