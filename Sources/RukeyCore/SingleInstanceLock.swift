import Darwin
import Foundation

public enum SingleInstanceLockError: LocalizedError, Equatable {
    case alreadyRunning
    case systemFailed(operation: String, path: String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning:
            return "Rukey is already running."
        case .systemFailed(let operation, let path, let code):
            return "Could not \(operation) \(path): \(String(cString: strerror(code)))."
        }
    }
}

/// A process-lifetime advisory lock shared by the GUI and CLI.
///
/// The lock lives in a persistent sidecar file; releasing it closes the
/// descriptor but never removes the file. Process termination, including a
/// crash, also releases the kernel's `flock` automatically.
public final class SingleInstanceLock {
    public static let defaultFileURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.roman.rukey/rukey.lock")

    private var descriptor: Int32?

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// Acquires the lock without waiting. Keep the returned owner alive for as
    /// long as this process may create an engine or event tap.
    public static func acquire(
        fileURL: URL = SingleInstanceLock.defaultFileURL
    ) throws -> SingleInstanceLock {
        let path = fileURL.path
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let descriptor = path.withCString { open($0, O_RDWR | O_CREAT, 0o600) }
        guard descriptor >= 0 else {
            throw SingleInstanceLockError.systemFailed(
                operation: "open", path: path, code: errno)
        }

        do {
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                let code = errno
                if code == EWOULDBLOCK || code == EAGAIN {
                    throw SingleInstanceLockError.alreadyRunning
                }
                throw SingleInstanceLockError.systemFailed(
                    operation: "lock", path: path, code: code)
            }
            guard ftruncate(descriptor, 0) == 0 else {
                throw SingleInstanceLockError.systemFailed(
                    operation: "truncate", path: path, code: errno)
            }
            let pid = Data("\(getpid())\n".utf8)
            let written = pid.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            guard written == pid.count else {
                let code = written < 0 ? errno : EIO
                throw SingleInstanceLockError.systemFailed(
                    operation: "write PID to", path: path, code: code)
            }
            return SingleInstanceLock(descriptor: descriptor)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    /// Releases the lock. Repeated calls are harmless; the sidecar stays on disk.
    public func close() {
        guard let descriptor else { return }
        self.descriptor = nil
        Darwin.close(descriptor)
    }

    deinit {
        close()
    }
}
