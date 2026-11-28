import Foundation

/// Undo counts per typed word, persisted in `learned.json`.
///
/// Each key is the spelling the user typed (`ghb`), and the count is how many
/// times that correction has been taken back. The store only counts: the
/// threshold that turns a count into an exclusion rule lives in the caller
/// (`UndoLearningController`), so this type stays free of the settings it would
/// otherwise have to be rebuilt to change.
///
/// `registerUndo` is the writer that grows the table; `removeAll`,
/// `remove(key:)` and `remove(keys:)` only shrink it. Every mutation persists
/// immediately — a restart must not resurrect a count the user cleared, or the
/// word could never be learned again.
public final class StrikeStore: @unchecked Sendable {
    // `@unchecked Sendable` is sound because `lock` guards every access to the
    // strike table, so the only mutable state is reachable solely inside
    // `lock.withLock`.
    private let lock = NSLock()
    /// Where the counts live on disk. Immutable: swapping the counts must not
    /// move the file a running daemon is writing to.
    public let fileURL: URL
    private let logBuffer: LogBuffer
    /// The recorded undos by typed word.
    private var strikesByKey: [String: Int]

    /// `~/.config/rukey/learned.json`. Production call sites use this; tests pass
    /// a private temporary URL instead, so no test reads or writes the real config
    /// directory.
    public static let defaultFileURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent(".config/rukey/learned.json")

    /// On-disk shape: `{"strikes": {"ghb": 2}}`.
    private struct FileShape: Codable {
        var strikes: [String: Int]
    }

    /// Loads `learned.json` under the lock. A missing file starts empty and
    /// silent — a fresh install has no strikes yet — while a corrupt one logs a
    /// `.warn` and starts empty, because silently ignoring a damaged file is
    /// exactly what the log pane exists to prevent.
    public init(fileURL: URL = StrikeStore.defaultFileURL, logBuffer: LogBuffer = .shared) {
        self.fileURL = fileURL
        self.logBuffer = logBuffer
        self.strikesByKey = [:]
        lock.withLock {
            strikesByKey = Self.read(from: fileURL, into: logBuffer)
        }
    }

    /// The recorded number of undos for a word, zero when it has none.
    public func strikes(for key: String) -> Int {
        lock.withLock { strikesByKey[key] ?? 0 }
    }

    /// Records one undo for `key`, persists the new count, and returns it.
    /// Returns `nil` without changing memory when persistence fails.
    @discardableResult
    public func registerUndo(key: String) -> Int? {
        lock.withLock {
            let count = (strikesByKey[key] ?? 0) + 1
            var candidate = strikesByKey
            candidate[key] = count
            guard persist(candidate) else { return nil }
            strikesByKey = candidate
            return count
        }
    }

    /// Clears every count and persists the empty table. Returns `false` without
    /// changing memory when persistence fails.
    @discardableResult
    public func removeAll() -> Bool {
        lock.withLock {
            guard persist([:]) else { return false }
            strikesByKey = [:]
            return true
        }
    }

    /// Clears the count of exactly `key` and persists the result. Returns `false`
    /// without changing memory when persistence fails.
    ///
    /// Exact, not prefix: removing the excluded word `gh` must not reset the
    /// counts of `ghbdtn`/`ghbdt`, or those words can never be learned again.
    /// `removeAll()` is the way to clear everything.
    @discardableResult
    public func remove(key: String) -> Bool {
        remove(keys: [key])
    }

    /// Clears exactly the counts named by `keys` in one persisted operation.
    /// Returns `false` without changing memory when persistence fails.
    ///
    /// Exact, not prefix: removing the excluded word `gh` must not reset the
    /// counts of `ghbdtn`/`ghbdt`, or those words can never be learned again.
    @discardableResult
    public func remove(keys: Set<String>) -> Bool {
        lock.withLock {
            var candidate = strikesByKey
            for key in keys {
                candidate.removeValue(forKey: key)
            }
            guard persist(candidate) else { return false }
            strikesByKey = candidate
            return true
        }
    }

    /// Writes the candidate counts. Called under `lock` so two concurrent saves
    /// cannot interleave. A failed write is reported rather than swallowed: counts
    /// that silently do not survive a restart are worse than counts the user knows
    /// are missing.
    private func persist(_ strikes: [String: Int]) -> Bool {
        guard JSONPersistence.isReadable(FileShape.self, from: fileURL) else {
            logBuffer.log(
                "Не перезаписываю \(fileURL.path): существующий файл не читается. "
                    + "Счётчики в памяти сохранены не будут.",
                level: .error)
            return false
        }
        do {
            try JSONPersistence.write(FileShape(strikes: strikes), to: fileURL)
            return true
        } catch {
            logBuffer.log(
                "Could not save undo counts to \(fileURL.path): "
                    + "\(error.localizedDescription)",
                level: .warn
            )
            return false
        }
    }

    /// The only reader of `learned.json`. Runs before `self` is usable, so it is a
    /// static taking its collaborators as parameters.
    private static func read(from url: URL, into logBuffer: LogBuffer) -> [String: Int] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        do {
            return try JSONPersistence.read(FileShape.self, from: url).strikes
        } catch {
            logBuffer.log(
                "Could not read undo counts from \(url.path): "
                    + "\(error.localizedDescription). Starting with none.",
                level: .warn
            )
            return [:]
        }
    }
}
