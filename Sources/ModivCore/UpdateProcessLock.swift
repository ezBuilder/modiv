import Darwin
import Foundation

/// Serializes staging, replacement and recovery across application processes.
enum UpdateProcessLock {
    static func withLock<T>(live: URL, _ body: () throws -> T) throws -> T {
        guard live.isFileURL, live.pathExtension == "app" else {
            throw ModivSelfUpdateError.installationUnavailable
        }
        let lockURL = live.appendingPathExtension("update-lock")
        let fd = open(lockURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw ModivSelfUpdateError.atomicReplacementFailed("Cannot open update lock (errno \(errno)).") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
              (info.st_mode & 0o077) == 0 else {
            throw ModivSelfUpdateError.atomicReplacementFailed("Unsafe update lock.")
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw ModivSelfUpdateError.atomicReplacementFailed("Another update or recovery is active.")
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
