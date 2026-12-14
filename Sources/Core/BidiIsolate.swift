import Foundation

extension String {
    /// This string kept to itself when it holds characters that turn text around, as some
    /// users put in their names: wrapped in a first-strong isolate, which ends what they turn
    /// at the pop isolate, so the text after it reads as it was written. Text without them
    /// is returned as it is. Upstream's BidiIsolate, applied where names and post text are
    /// joined into a larger string.
    var bidiIsolated: String {
        // Embeddings and overrides, U+202A to U+202E, and isolates, U+2066 to U+2069.
        let turnsTextAround = unicodeScalars.contains {
            (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)
        }
        return turnsTextAround ? "\u{2068}" + self + "\u{2069}" : self
    }
}
