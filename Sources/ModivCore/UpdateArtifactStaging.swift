import Foundation

public enum UpdateArtifactStaging {
    /// The archive digest is checked again immediately before extraction.
    /// The caller must supply an artifact returned by the release downloader.
    public static func stage(_ artifact: VerifiedUpdateArtifact, for live: URL, expectedVersion: String) throws -> URL {
        guard ModivAppSelfUpdater.signedAcceptanceComplete else { throw ModivSelfUpdateError.installationUnavailable }
        return try UpdateProcessLock.withLock(live: live) {
            try stageLocked(artifact, for: live, expectedVersion: expectedVersion)
        }
    }

    private static func stageLocked(_ artifact: VerifiedUpdateArtifact, for live: URL, expectedVersion: String) throws -> URL {
        let fm = FileManager.default
        guard let team = ModivAppSelfUpdater.configuredTeamID(in: live),
              artifact.localURL.isFileURL, artifact.localURL.lastPathComponent == artifact.assetName,
              ["Modiv-\(expectedVersion)-\(ModivCommunityClient.updateArchitecture).dmg",
               "Modiv-\(expectedVersion)-\(ModivCommunityClient.updateArchitecture).zip"].contains(artifact.assetName) else {
            throw ModivSelfUpdateError.invalidTrustConfiguration
        }
        let attributes = try artifact.localURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink == false else {
            throw ModivSelfUpdateError.invalidArchive("Downloaded artifact is not a regular file.")
        }
        let old = try ModivAppSelfUpdater.inspectTrustedDistribution(at: live, expectedTeamID: team)
        let staged = ModivUpdateOrchestrator.stagedURL(for: live)
        guard !fm.fileExists(atPath: staged.path) else { throw ModivSelfUpdateError.atomicReplacementFailed("A staged bundle already exists; recovery is required.") }
        let parent = live.deletingLastPathComponent()
        let working = parent.appendingPathComponent(".modiv-update-work-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: working, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: working) }
        // Extract only the private snapshot that was checked, not the mutable download.
        let snapshot = working.appendingPathComponent(artifact.assetName)
        try fm.copyItem(at: artifact.localURL, to: snapshot)
        guard MarketplaceClient.sha256Hex(of: try Data(contentsOf: snapshot)).lowercased() == artifact.sha256.lowercased() else {
            throw ModivSelfUpdateError.invalidArchive("Downloaded artifact changed after verification.")
        }
        var mount: URL?
        defer { if let mount { _ = runTool("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"]) } }
        let source: URL
        if snapshot.pathExtension.lowercased() == "zip" {
            let extracted = working.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extracted, withIntermediateDirectories: false)
            // bsdtar's default extraction rejects parent traversal and symlink escapes.
            // Do not pass -P or -U, which weaken those protections.
            let result = runTool("/usr/bin/tar", ["-xf", snapshot.path, "-C", extracted.path])
            guard result.status == 0 else { throw ModivSelfUpdateError.invalidArchive("Cannot extract ZIP.") }
            source = try uniqueApp(in: extracted)
        } else {
            let result = runTool("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", snapshot.path])
            guard result.status == 0, let plist = try? PropertyListSerialization.propertyList(from: result.output, format: nil) as? [String: Any],
                  let entities = plist["system-entities"] as? [[String: Any]],
                  let path = entities.compactMap({ $0["mount-point"] as? String }).first else {
                throw ModivSelfUpdateError.invalidArchive("Cannot mount DMG.")
            }
            let volume = URL(fileURLWithPath: path, isDirectory: true)
            mount = volume
            source = try uniqueApp(in: volume)
        }
        let candidate = working.appendingPathComponent("candidate.app", isDirectory: true)
        let copy = runTool("/usr/bin/ditto", [source.path, candidate.path])
        guard copy.status == 0 else { throw ModivSelfUpdateError.invalidArchive("Cannot stage application bundle.") }
        let incoming = try ModivAppSelfUpdater.inspectTrustedDistribution(at: candidate, expectedTeamID: team)
        try ModivAppSelfUpdater.validateUpdateIdentities(current: old, candidate: incoming, expectedVersion: expectedVersion, expectedTeamID: team)
        try fm.moveItem(at: candidate, to: staged)
        return staged
    }

    private static func uniqueApp(in root: URL) throws -> URL {
        let candidates = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "app" }
        guard candidates.count == 1, let app = candidates.first else { throw ModivSelfUpdateError.appNotFoundInArchive }
        let values = try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw ModivSelfUpdateError.invalidArchive("Invalid app bundle.") }
        return app
    }

    private static func runTool(_ path: String, _ args: [String]) -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, Data()) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}
