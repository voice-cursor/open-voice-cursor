/// When the picture after a reply is due while Chrome is in front and its extension answers. Instead of a
/// fixed second, the picture waits for the page the input started to load, and comes early when nothing
/// started. Times are seconds since the reply's last input.
nonisolated struct PageSettle {
    /// Nothing started loading and the address stayed: the input changed the page in place, or not at all.
    static let unchanged = 0.4
    /// After a page finished loading, or its address changed without a load, for it to draw.
    static let drawn = 0.3
    /// A page that keeps loading is shown as it is.
    static let longest = 10.0

    private var firstURL: String?
    private var loaded: Double?
    private var started = false

    /// Whether the picture should be taken now, given the front tab as it is at `elapsed`.
    mutating func isDue(elapsed: Double, url: String, loading: Bool) -> Bool {
        if elapsed >= Self.longest { return true }
        if firstURL == nil { firstURL = url }
        if loading {
            started = true
            loaded = nil
            return false
        }
        if loaded == nil, started || url != firstURL { loaded = elapsed }
        if let loaded { return elapsed - loaded >= Self.drawn }
        return elapsed >= Self.unchanged
    }
}
