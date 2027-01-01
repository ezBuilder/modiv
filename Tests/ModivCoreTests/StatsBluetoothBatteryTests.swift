import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class StatsBluetoothBatteryTests: XCTestCase {

    func testParsesValidBluetoothAndBLEPeripheralsAndIgnoresUSB() {
        let raw: [[String: Any]] = [
            [
                "Product": "Magic Keyboard",
                "Transport": "Bluetooth",
                "DeviceAddress": "AA-BB-CC-DD-EE-01",
                "BatteryPercent": 82,
                "IsCharging": false
            ],
            [
                "Product": "MX Master 3S",
                "Transport": "Bluetooth Low Energy",
                "SerialNumber": "SN-MX-001",
                "BatteryPercent": 24,
                "IsCharging": true
            ],
            [
                "Product": "Wired Mouse",
                "Transport": "USB",
                "BatteryPercent": 100
            ]
        ]

        let parsed = BluetoothBatteryParser.parse(entries: raw)
        XCTAssertEqual(parsed.count, 2)
        // Sorted ascending by battery level so lowest battery appears first
        XCTAssertEqual(parsed[0].name, "MX Master 3S")
        XCTAssertEqual(parsed[0].kind, .mouse)
        XCTAssertEqual(parsed[0].batteryPercent, 24)
        XCTAssertEqual(parsed[0].isCharging, true)

        XCTAssertEqual(parsed[1].name, "Magic Keyboard")
        XCTAssertEqual(parsed[1].kind, .keyboard)
        XCTAssertEqual(parsed[1].batteryPercent, 82)
        XCTAssertEqual(parsed[1].isCharging, false)
    }

    func testUnreadableAndOutOfRangeBatteryValuesRemainNilNeverFabricated() {
        let raw: [[String: Any]] = [
            ["Product": "Headphones Missing", "Transport": "Bluetooth"],
            ["Product": "Headphones Negative", "Transport": "Bluetooth", "BatteryPercent": -10],
            ["Product": "Headphones Over", "Transport": "Bluetooth", "BatteryPercent": 150],
            ["Product": "Headphones NaN", "Transport": "Bluetooth", "BatteryPercent": Double.nan],
            ["Product": "Headphones StringBad", "Transport": "Bluetooth", "BatteryPercent": "unknown"],
            ["Product": "Headphones Bool", "Transport": "Bluetooth", "BatteryPercent": true],
            ["Product": "Trackpad Zero", "Transport": "Bluetooth", "BatteryPercent": 0],
            ["Product": "Trackpad Full", "Transport": "Bluetooth", "BatteryPercent": 100]
        ]

        let parsed = BluetoothBatteryParser.parse(entries: raw)
        XCTAssertEqual(parsed.count, 8)

        let byName = Dictionary(uniqueKeysWithValues: parsed.map { ($0.name, $0) })
        XCTAssertNil(byName["Headphones Missing"]?.batteryPercent)
        XCTAssertNil(byName["Headphones Negative"]?.batteryPercent)
        XCTAssertNil(byName["Headphones Over"]?.batteryPercent)
        XCTAssertNil(byName["Headphones NaN"]?.batteryPercent)
        XCTAssertNil(byName["Headphones StringBad"]?.batteryPercent)
        XCTAssertNil(byName["Headphones Bool"]?.batteryPercent)
        XCTAssertEqual(byName["Trackpad Zero"]?.batteryPercent, 0)
        XCTAssertEqual(byName["Trackpad Full"]?.batteryPercent, 100)

        // Readable entries come before unreadable entries
        XCTAssertEqual(parsed[0].name, "Trackpad Zero")
        XCTAssertEqual(parsed[1].name, "Trackpad Full")
        XCTAssertTrue(parsed.dropFirst(2).allSatisfy { $0.batteryPercent == nil && !$0.isReadable })
    }

    func testDeduplicatesDuplicateDeviceEntriesPreferringReadableBattery() {
        let raw: [[String: Any]] = [
            [
                "Product": "Magic Trackpad",
                "Transport": "Bluetooth",
                "DeviceAddress": "11-22-33-44-55-66"
            ],
            [
                "Product": "Magic Trackpad",
                "Transport": "Bluetooth",
                "DeviceAddress": "11-22-33-44-55-66",
                "BatteryPercent": 67,
                "IsCharging": false
            ]
        ]

        let parsed = BluetoothBatteryParser.parse(entries: raw)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].kind, .trackpad)
        XCTAssertEqual(parsed[0].batteryPercent, 67)
        XCTAssertEqual(parsed[0].isCharging, false)
    }

    func testBluetoothBatteryLocalizationKeysPresentAcrossTenLanguages() {
        let requiredKeys = [
            "stats.bluetooth.title",
            "stats.bluetooth.subtitle",
            "stats.bluetooth.empty",
            "stats.bluetooth.unavailable",
            "stats.bluetooth.charging"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nStatsTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                XCTAssertFalse(value.isEmpty, "Missing key \(key) for \(lang.rawValue)")
            }
        }
    }
}
