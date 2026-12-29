import Providers

/// Asks a service whether it takes a key before a session relies on it. A key that was taken is not asked about again until
/// something fails, so only the first start can wait for an answer. Keys stay in memory.
@MainActor final class KeyCheck {
    struct Subject: Hashable {
        let service: String, model: String, key: String

        /// The key itself. The model has a check of its own.
        init(_ service: ModelService, key: String) { (self.service, model, self.key) = (service.id, "", key) }
        init(_ hearing: Hearing) { (service, model, key) = ("voice " + hearing.service.id, hearing.model, hearing.key) }
    }

    private var taken: Set<Subject> = []
    private var asking: [Subject: Task<ProviderError?, Never>] = [:]

    func take(_ subject: Subject) { taken.insert(subject) }
    /// Something was refused since, so every key is asked about again.
    func forget() { taken = [] }

    /// Why the service cannot be used with it, or nil. Two who ask at the same time share one answer.
    func problem(with subject: Subject, _ ask: @escaping @MainActor () async throws -> Void) async -> ProviderError? {
        if taken.contains(subject) { return nil }
        let task = asking[subject] ?? Task {
            do { try await ask() } catch { return ProviderError.from(error) }
            return nil
        }
        asking[subject] = task
        let problem = await task.value
        asking[subject] = nil
        if problem == nil { taken.insert(subject) }
        return problem
    }
}
