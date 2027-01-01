import Foundation
import AppKit
import Darwin

/// SkyLight 네이티브 다크모드 전환 + 비파괴 UF_HIDDEN 바탕화면 숨김(클릭·드래그·Finder 100% 유지) + PowerBroker 단일 진실원 잠자기 방지 브로커.
public final class SystemToggleBroker: @unchecked Sendable {
    private let powerBroker: PowerBroker
    private let desktopURL: URL
    private let hiddenStateURL: URL
    private let stateLock = NSLock()

    private struct HiddenDesktopState: Codable {
        var active: Bool
        var names: [String]
        var restoreShowHiddenFiles: Bool
    }

    private typealias SLSGetAppearanceFn = @convention(c) () -> Bool
    private typealias SLSSetAppearanceFn = @convention(c) (Bool) -> Void

    private static let skyLightHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        RTLD_LAZY
    )

    private static var getAppearanceFn: SLSGetAppearanceFn? {
        guard let h = skyLightHandle, let sym = dlsym(h, "SLSGetAppearanceThemeLegacy") else { return nil }
        return unsafeBitCast(sym, to: SLSGetAppearanceFn.self)
    }

    private static var setAppearanceFn: SLSSetAppearanceFn? {
        guard let h = skyLightHandle, let sym = dlsym(h, "SLSSetAppearanceThemeLegacy") else { return nil }
        return unsafeBitCast(sym, to: SLSSetAppearanceFn.self)
    }

    public init(
        powerBroker: PowerBroker,
        desktopURL: URL? = nil,
        hiddenStateURL: URL? = nil
    ) {
        self.powerBroker = powerBroker
        self.desktopURL = desktopURL
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        if let customState = hiddenStateURL {
            self.hiddenStateURL = customState
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.hiddenStateURL = appSupport
                .appendingPathComponent(ModivIdentity.id, isDirectory: true)
                .appendingPathComponent("desktop_hidden_items.json")
        }
    }

    public func state() -> [String: Any] {
        [
            "dark_mode": isDarkModeEnabled(),
            "hidden_files": isHiddenFilesVisible(),
            "hide_desktop": isDesktopHidden(),
            "keep_awake": powerBroker.isKeepAwakeActive()
        ]
    }

    public func isDarkModeEnabled() -> Bool {
        if let getFn = Self.getAppearanceFn {
            return getFn()
        }
        let val = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication)
        if let style = val as? String {
            return style.lowercased() == "dark"
        }
        return false
    }

    public func isHiddenFilesVisible() -> Bool {
        let val = CFPreferencesCopyAppValue("AppleShowAllFiles" as CFString, "com.apple.finder" as CFString)
        if let boolVal = val as? Bool { return boolVal }
        if let strVal = val as? String { return strVal.lowercased() == "true" || strVal.lowercased() == "yes" }
        return false
    }

    public func isDesktopHidden() -> Bool {
        if loadHiddenState()?.active == true {
            return true
        }
        // 과거 CreateDesktop=false 상태가 남아 있으면 꺼짐 전환으로 자동 복구할 수 있도록 감지
        return isLegacyCreateDesktopDisabled()
    }

    private func isLegacyCreateDesktopDisabled() -> Bool {
        let val = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
        if let boolVal = val as? Bool { return !boolVal }
        return false
    }

    private func healLegacyCreateDesktopIfNeeded() {
        guard isLegacyCreateDesktopDisabled() else { return }
        CFPreferencesSetAppValue("CreateDesktop" as CFString, true as CFBoolean, "com.apple.finder" as CFString)
        CFPreferencesAppSynchronize("com.apple.finder" as CFString)
        restartFinderSafely()
    }

    private func hasUFHiddenFlag(_ path: String) -> Bool {
        var st = Darwin.stat()
        guard Darwin.lstat(path, &st) == 0 else { return false }
        return (st.st_flags & UInt32(UF_HIDDEN)) != 0
    }

    private func loadHiddenState() -> HiddenDesktopState? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let data = try? Data(contentsOf: hiddenStateURL) else { return nil }
        return try? JSONDecoder().decode(HiddenDesktopState.self, from: data)
    }

    private func saveHiddenState(_ state: HiddenDesktopState?) {
        stateLock.lock()
        defer { stateLock.unlock() }
        let fm = FileManager.default
        if let state {
            try? fm.createDirectory(at: hiddenStateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: hiddenStateURL, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: hiddenStateURL)
        }
    }

    /// 네이티브 UF_HIDDEN(URLResourceValues.isHidden) 기반 비파괴 바탕화면 아이콘 숨김/복구.
    /// CreateDesktop=false를 절대 쓰지 않으므로 바탕화면 클릭·드래그·우클릭·파일 드롭 및 열린 Finder 창이 100% 유지된다.
    private func setDesktopIconsHidden(_ hide: Bool) -> (ok: Bool, count: Int, error: String?) {
        healLegacyCreateDesktopIfNeeded()
        let fm = FileManager.default
        if hide {
            var existing = loadHiddenState()?.names ?? []
            var existingSet = Set(existing)
            let wasShowingHidden = loadHiddenState()?.restoreShowHiddenFiles ?? isHiddenFilesVisible()

            let urls: [URL]
            do {
                urls = try fm.contentsOfDirectory(
                    at: desktopURL,
                    includingPropertiesForKeys: [.isHiddenKey],
                    options: []
                )
            } catch {
                return (false, 0, "desktop_access_denied")
            }

            var hiddenNow = 0
            for var url in urls {
                let name = url.lastPathComponent
                if name.hasPrefix(".") { continue }
                if hasUFHiddenFlag(url.path) { continue }
                var rv = URLResourceValues()
                rv.isHidden = true
                if (try? url.setResourceValues(rv)) != nil {
                    if existingSet.insert(name).inserted {
                        existing.append(name)
                    }
                    hiddenNow += 1
                }
            }

            // Finder 숨김 파일 표시가 켜져 있으면 UF_HIDDEN 아이콘이 반투명으로 보이므로 일시 해제 후 복구 플래그 저장
            if wasShowingHidden && isHiddenFilesVisible() {
                CFPreferencesSetAppValue("AppleShowAllFiles" as CFString, false as CFBoolean, "com.apple.finder" as CFString)
                CFPreferencesAppSynchronize("com.apple.finder" as CFString)
                restartFinderSafely()
            }

            saveHiddenState(HiddenDesktopState(
                active: true,
                names: existing,
                restoreShowHiddenFiles: wasShowingHidden
            ))
            return (true, hiddenNow, nil)
        } else {
            let saved = loadHiddenState()
            let names = saved?.names ?? []
            var restored = 0
            for name in names {
                var url = desktopURL.appendingPathComponent(name)
                var rv = URLResourceValues()
                rv.isHidden = false
                if (try? url.setResourceValues(rv)) != nil {
                    restored += 1
                }
            }
            saveHiddenState(nil)
            if saved?.restoreShowHiddenFiles == true && !isHiddenFilesVisible() {
                CFPreferencesSetAppValue("AppleShowAllFiles" as CFString, true as CFBoolean, "com.apple.finder" as CFString)
                CFPreferencesAppSynchronize("com.apple.finder" as CFString)
                restartFinderSafely()
            }
            return (true, restored, nil)
        }
    }

    @discardableResult
    public func toggle(key: String, value: Bool? = nil) -> [String: Any] {
        switch key {
        case "dark_mode":
            let next = value ?? !isDarkModeEnabled()
            let ok = setDarkMode(next)
            return ["ok": ok, "key": "dark_mode", "value": isDarkModeEnabled(), "state": state()]
        case "hidden_files", "show_hidden_files":
            let next = value ?? !isHiddenFilesVisible()
            CFPreferencesSetAppValue("AppleShowAllFiles" as CFString, next as CFBoolean, "com.apple.finder" as CFString)
            CFPreferencesAppSynchronize("com.apple.finder" as CFString)
            restartFinderSafely()
            return ["ok": true, "key": "hidden_files", "value": next, "state": state()]
        case "hide_desktop", "hide_desktop_icons":
            let next = value ?? !isDesktopHidden()
            let res = setDesktopIconsHidden(next)
            var out: [String: Any] = [
                "ok": res.ok,
                "key": "hide_desktop",
                "value": isDesktopHidden(),
                "affected_count": res.count,
                "state": state()
            ]
            if let err = res.error { out["error"] = err }
            return out
        case "keep_awake":
            let next = value ?? !powerBroker.isKeepAwakeActive()
            let ok = powerBroker.setKeepAwake(enabled: next)
            return ["ok": ok, "key": "keep_awake", "value": powerBroker.isKeepAwakeActive(), "state": state()]
        default:
            return ["ok": false, "error": "unknown_toggle_key", "key": key]
        }
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "system.state":
            return state()
        case "system.toggle":
            guard let key = arguments["key"], !key.isEmpty else {
                return ["ok": false, "error": "missing_key"]
            }
            let explicit: Bool?
            if let v = arguments["value"]?.lowercased() {
                explicit = (v == "true" || v == "1" || v == "on")
            } else {
                explicit = nil
            }
            return toggle(key: key, value: explicit)
        default:
            return ["error": "unknown_system_command", "command": command]
        }
    }

    private func setDarkMode(_ enabled: Bool) -> Bool {
        // 1순위: macOS SkyLight 네이티브 API (AppleEvents 권한 팝업 없이 1ms 즉시 전환)
        if let setFn = Self.setAppearanceFn {
            setFn(enabled)
            return true
        }
        // 2순위 폴백: osascript System Events
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(enabled ? "true" : "false")"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Finder 안전 재시작 (NSRunningApplication.terminate + NSWorkspace.openApplication, killall/pkill 미사용)
    private func restartFinderSafely() {
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            finder.terminate()
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) {
            let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: finderURL, configuration: config, completionHandler: nil)
        }
    }
}
