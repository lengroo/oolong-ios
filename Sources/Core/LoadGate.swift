import Foundation

/// Coordinates a list's reloads with the page load already in flight.
///
/// A sort/tab/scope change asks for a reload; when a page is still loading
/// that reload used to be dropped by the `guard !isLoading` in reload(), so
/// the list kept showing the old parameters under the new selection. The
/// gate instead remembers the request and bumps a generation: the load in
/// flight sees its generation go stale and discards its result instead of
/// appending it to a list that no longer matches, and the remembered reload
/// runs as soon as that load finishes. Repeated changes while loading
/// collapse into the one pending reload, which reads the latest parameters.
struct LoadGate {
    /// Bumped by every reload request; a load captures it when it starts and
    /// only applies its result while it is still the current generation.
    private(set) var generation = 0
    /// A reload was asked for while a load was running and has not run yet.
    private(set) var reloadPending = false

    /// Registers a reload request. Returns true when the caller should run
    /// the reload now; false when a load is in flight and the reload has
    /// been remembered for when it finishes.
    mutating func requestReload(isLoading: Bool) -> Bool {
        generation += 1
        if isLoading {
            reloadPending = true
            return false
        }
        return true
    }

    /// Whether a load that captured `generation` may still apply its result.
    func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation
    }

    /// Takes the remembered reload, if any. The load that just finished
    /// calls this and runs the reload when it returns true.
    mutating func consumePendingReload() -> Bool {
        guard reloadPending else { return false }
        reloadPending = false
        return true
    }
}
