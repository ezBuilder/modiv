import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class StatsExternalVolumesTests: XCTestCase {
    func testExcludesInternalBootSystemNonLocalAndNonBrowsableVolumes() {
        let samples: [VolumeResourceSnapshot] = [
            .init(path: "/", name: "Macintosh HD", isInternal: true, isRemovable: false, isEjectable: false, isRootFileSystem: true, isBrowsable: true, isLocal: true, availableBytes: 120_000_000_000),
            .init(path: "/System/Volumes/Data", name: "Data", isInternal: true, isRemovable: false, isEjectable: false, isRootFileSystem: false, isBrowsable: true, isLocal: true),
            .init(path: "/Volumes/InternalExtra", name: "InternalExtra", isInternal: true, isRemovable: false, isEjectable: true, isRootFileSystem: false, isBrowsable: true, isLocal: true),
            .init(path: "/Volumes/Hidden", name: "Hidden", isInternal: false, isRemovable: true, isEjectable: true, isRootFileSystem: false, isBrowsable: false, isLocal: true),
            .init(path: "/Volumes/SMB", name: "SMB", isInternal: false, isRemovable: false, isEjectable: true, isRootFileSystem: false, isBrowsable: true, isLocal: false),
            .init(path: "/Volumes/RootFlag", name: "RootFlag", isInternal: false, isRemovable: true, isEjectable: true, isRootFileSystem: true, isBrowsable: true, isLocal: true)
        ]
        XCTAssertTrue(ExternalVolumeClassifier.filterAndSort(samples).isEmpty)
    }

    func testIncludesExternalRemovableAndDiskImageAndSortsDeterministically() {
        let samples: [VolumeResourceSnapshot] = [
            .init(path: "/Volumes/ZDrive", name: "ZDrive", isInternal: false, isRemovable: false, isEjectable: false, isRootFileSystem: false, isBrowsable: true, isLocal: true, availableBytes: 42_500_000_000),
            .init(path: "/Volumes/AppInstaller", name: "AppInstaller", isInternal: nil, isRemovable: false, isEjectable: true, isRootFileSystem: false, isBrowsable: true, isLocal: true, availableBytes: 0),
            .init(path: "/Volumes/alpha-usb", name: "alpha-usb", isInternal: false, isRemovable: true, isEjectable: true, isRootFileSystem: false, isBrowsable: true, isLocal: true, availableBytes: 15_200_000_000),
            .init(path: "/Volumes/alpha-usb", name: "alpha-dup", isInternal: false, isRemovable: true, isEjectable: true, isRootFileSystem: false, isBrowsable: true, isLocal: true)
        ]
        let list = ExternalVolumeClassifier.filterAndSort(samples)
        XCTAssertEqual(list.map(\.path), ["/Volumes/alpha-usb", "/Volumes/AppInstaller", "/Volumes/ZDrive"])
        XCTAssertEqual(list.map(\.kind), [.removable, .diskImage, .external])
        XCTAssertEqual(list.compactMap(\.formattedAvailable), ["15.2 GB", "0 B", "42.5 GB"])
    }

    func testFormatBytesDecimalUnits() {
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(-5), "0 B")
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(512), "512 B")
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(4_500), "4 KB")
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(12_340_000), "12.3 MB")
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(250_000_000_000), "250.0 GB")
        XCTAssertEqual(ExternalVolumeFormatter.formatBytes(2_500_000_000_000), "2.50 TB")
    }

    func testClassifyEjectErrorMappings() {
        XCTAssertEqual(ExternalVolumeClassifier.classifyEjectError(domain: NSOSStatusErrorDomain, code: -47, localizedDescription: "File is busy").0, .inUse)
        XCTAssertEqual(ExternalVolumeClassifier.classifyEjectError(domain: NSPOSIXErrorDomain, code: 16, localizedDescription: "Device busy").0, .inUse)
        XCTAssertEqual(ExternalVolumeClassifier.classifyEjectError(domain: NSPOSIXErrorDomain, code: 13, localizedDescription: "Permission denied").0, .permissionDenied)
        XCTAssertEqual(ExternalVolumeClassifier.classifyEjectError(domain: NSPOSIXErrorDomain, code: 2, localizedDescription: "No such file").0, .notFound)
        let other = ExternalVolumeClassifier.classifyEjectError(domain: "Custom", code: 999, localizedDescription: "Timeout")
        XCTAssertEqual(other.0, .failed)
        XCTAssertEqual(other.1, "Timeout")
    }

    func testEjectBatchContinuesOnFailureAndReportsPerVolumeReasons() {
        let v1 = ExternalVolumeInfo(path: "/Volumes/USB1", name: "USB1", kind: .removable)
        let v2 = ExternalVolumeInfo(path: "/Volumes/WorkSSD", name: "WorkSSD", kind: .external)
        let v3 = ExternalVolumeInfo(path: "/Volumes/Setup", name: "Setup", kind: .diskImage)
        let outcome = ExternalVolumeClassifier.ejectBatch(volumes: [v1, v2, v3]) { vol in
            vol.path == "/Volumes/WorkSSD"
                ? .failure(path: vol.path, name: vol.name, reason: .inUse, detail: "In use")
                : .success(path: vol.path, name: vol.name)
        }
        XCTAssertEqual(outcome.succeededCount, 2)
        XCTAssertEqual(outcome.failedCount, 1)
        XCTAssertEqual(outcome.succeededPaths, Set(["/Volumes/USB1", "/Volumes/Setup"]))
        XCTAssertEqual(outcome.failures.first?.failureReason, .inUse)
    }

    func testBrokerRefusesProtectedVolumePaths() {
        let broker = ExternalVolumeBroker(snapshotProvider: { [] }, ejectHandler: { vol in
            XCTFail("Must not eject protected \(vol.path)")
            return .success(path: vol.path, name: vol.name)
        })
        XCTAssertEqual(broker.eject(volume: .init(path: "/", name: "Macintosh HD", kind: .external)).failureReason, .protectedVolume)
        XCTAssertEqual(broker.eject(volume: .init(path: "/System/Volumes/Data", name: "Data", kind: .external)).failureReason, .protectedVolume)
    }

    func testAllTenLanguagesContainExternalVolumeKeys() {
        let keys = [
            "stats.volumes.title", "stats.volumes.subtitle", "stats.volumes.empty", "stats.volumes.refresh",
            "stats.volumes.eject", "stats.volumes.ejecting", "stats.volumes.eject_all",
            "stats.volumes.kind.removable", "stats.volumes.kind.disk_image", "stats.volumes.kind.external",
            "stats.volumes.free_fmt", "stats.volumes.free_unknown",
            "stats.volumes.ejected_one_fmt", "stats.volumes.ejected_all_fmt", "stats.volumes.ejected_partial_fmt", "stats.volumes.eject_failed_fmt",
            "stats.volumes.err.in_use", "stats.volumes.err.permission", "stats.volumes.err.not_found", "stats.volumes.err.protected", "stats.volumes.err.failed"
        ]
        for lang in [ResolvedLanguage.en, .ko, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it] {
            for key in keys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.isEmpty, "Missing \(key) in \(lang)")
                XCTAssertNotEqual(value, key, "Fallback \(key) in \(lang)")
            }
        }
    }
}
