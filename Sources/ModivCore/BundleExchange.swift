import Darwin
import Foundation

/// Same-volume transaction for a future independently signed installer.
/// The caller must quiesce both writers and authenticate both versions.
struct BundleExchange {
    enum Failure: Error {
        case invalidIdentity, pendingRecovery, invalidLocation, unhealthy
        case swap(Int32)
        case rollbackRequired(URL)
    }

    struct Journal: Codable {
        let old: String
        let new: String
        var healthy: Bool
    }

    let live: URL
    let staged: URL
    let inspect: (URL) throws -> String
    var exchange: (URL, URL) throws -> Void = { a, b in
        guard renameatx_np(AT_FDCWD, a.path, AT_FDCWD, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw Failure.swap(errno)
        }
    }

    private var journal: URL { live.appendingPathExtension("update-journal") }

    private func syncParent() throws {
        let fd = open(live.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw Failure.swap(errno) }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw Failure.swap(errno) }
    }

    private func persist(_ record: Journal, initial: Bool) throws {
        let data = try JSONEncoder().encode(record)
        try data.write(to: journal, options: initial ? .withoutOverwriting : .atomic)
        let fd = open(journal.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.swap(errno) }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw Failure.swap(errno) }
        try syncParent()
    }

    private func validateLocations() throws {
        guard live.isFileURL, staged.isFileURL, live.pathExtension == "app", staged.pathExtension == "app",
              live.standardizedFileURL != staged.standardizedFileURL,
              live.deletingLastPathComponent().standardizedFileURL == staged.deletingLastPathComponent().standardizedFileURL
        else { throw Failure.invalidLocation }
        for url in [live, staged] {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink == false else { throw Failure.invalidLocation }
        }
    }

    func stage(expected: String) throws {
        try validateLocations()
        let previous = try inspect(live)
        guard !previous.isEmpty, try inspect(staged) == expected,
              ModivCommunityClient.isNewerVersion(expected, than: previous) else { throw Failure.invalidIdentity }
        let record = Journal(old: previous, new: expected, healthy: false)
        try persist(record, initial: true)
    }

    func activate(launchAndAwaitHealth: (URL) throws -> Bool) throws {
        try validateLocations()
        var record = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: journal))
        guard !record.healthy, try inspect(live) == record.old,
              try inspect(staged) == record.new else { throw Failure.pendingRecovery }
        try exchange(live, staged)
        do {
            try syncParent()
            guard try inspect(live) == record.new, try inspect(staged) == record.old,
                  try launchAndAwaitHealth(live), try inspect(live) == record.new else { throw Failure.unhealthy }
            record.healthy = true
            try persist(record, initial: false)
        } catch {
            do { try recover() }
            catch { throw Failure.rollbackRequired(staged) }
            throw error
        }
        try FileManager.default.removeItem(at: journal)
        try syncParent()
    }

    /// Keep both bundles even on success. Replaying recovery never swaps a healthy app back.
    func recover() throws {
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        try validateLocations()
        let record = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: journal))
        let desired = record.healthy ? record.new : record.old
        if (try? inspect(live)) != desired {
            guard try inspect(staged) == desired else { throw Failure.rollbackRequired(staged) }
            try exchange(live, staged)
            try syncParent()
        }
        guard try inspect(live) == desired else { throw Failure.rollbackRequired(staged) }
        try FileManager.default.removeItem(at: journal)
        try syncParent()
    }
}
