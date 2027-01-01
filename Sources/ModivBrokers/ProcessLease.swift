import Darwin
import Foundation

/// Kernel releases the lease on exit. Keep the inode in place across handoffs.
public final class ProcessLease {
    private let fd: Int32

    public init?(_ url: URL, wait: Bool = false) {
        let handle = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard handle >= 0 else { return nil }
        guard flock(handle, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            close(handle)
            return nil
        }
        fd = handle
    }

    deinit { close(fd) }
}
