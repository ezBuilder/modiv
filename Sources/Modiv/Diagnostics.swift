import AppKit
import Darwin.Mach
import ModivBrokers
import ModivCore
import SwiftUI

/// Screen Recording 권한 없이 NSHostingView.cacheDisplay로 결정론적 PNG를 캡처한다.
@MainActor func capture<V: View>(
    _ view: V,
    path: String,
    size: CGSize? = nil,
    scale: CGFloat = 1,
    light: Bool = true
) throws {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: view.environment(\.colorScheme, light ? .light : .dark))
    host.sizingOptions = []
    host.safeAreaRegions = []
    let bounds = CGRect(origin: .zero, size: size ?? host.fittingSize)
    let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.frame = bounds
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.20))
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(bounds.width * scale),
        pixelsHigh: Int(bounds.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = bounds.size
    host.cacheDisplay(in: bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    window.close()
}

@MainActor enum Diagnostics {
    enum Failure: Error {
        case invalidPath
        case invalidImage
        case smokeFailed(String)
    }

    static func run(_ args: [String]) throws {
        switch args[1] {
        case "--icon":
            guard args.count == 3 else { throw Failure.invalidPath }
            try renderAppIcons(to: args[2])
        case "--smoke":
            try runSmoke()
        case "--ram-check":
            try requireDisposableAccount()
            try runRAMCheck()
        case "--screens":
            try requireDisposableAccount()
            let outDir = args.count >= 3 ? args[2] : ".ai/tmp/modiv-screens"
            try renderAllScreens(to: outDir)
        case "--studio-screens":
            try requireDisposableAccount()
            guard args.count >= 4 else { throw Failure.invalidPath }
            try DiagnosticsStudioScreens.render(to: args[2], pluginIDs: Array(args.dropFirst(3)))
        case "--shell-screens":
            try requireDisposableAccount()
            guard args.count == 3 else { throw Failure.invalidPath }
            try DiagnosticsShellScreens.render(to: args[2])
        case "--live-capture":
            try requireDisposableAccount()
            let outDir = args.count >= 3 ? args[2] : ".ai/tmp/modiv-live"
            try renderLiveCapture(to: outDir)
        case "--github-showcase":
            try requireDisposableAccount()
            let outDir = args.count >= 3 ? args[2] : "docs/assets"
            try GitHubShowcaseExporter.export(to: outDir)
        case "--cli":
            try runCLI(Array(args.dropFirst(2)))
        default:
            break
        }
    }

    /// Showcase commands use shared brokers that can access account state.
    /// Require an explicit acknowledgement until these paths have injected adapters.
    private static func requireDisposableAccount() throws {
        guard ProcessInfo.processInfo.environment["MODIV_DISPOSABLE_ACCOUNT"] == "1" else {
            throw Failure.smokeFailed("Showcase requires a disposable macOS account. Set MODIV_DISPOSABLE_ACCOUNT=1 only in that account.")
        }
    }

    private static func renderAppIcons(to directory: String) throws {
        for side in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let renderer = ImageRenderer(content: ModivAppIcon())
                renderer.scale = CGFloat(side * scale) / 1024.0
                guard let image = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw Failure.invalidImage
                }
                let suffix = scale == 1 ? "" : "@2x"
                let url = URL(fileURLWithPath: directory).appendingPathComponent("icon_\(side)x\(side)\(suffix).png")
                try data.write(to: url, options: .atomic)
            }
        }
    }

    private static func makeShowcaseHost(tempVault: URL, installAll12: Bool = false) throws -> PluginHost {
        let host = try PluginHost(vaultRootURL: tempVault)
        FlagshipStudioRouter.shared.wireHost(host)
        let targets = installAll12 ? FlagshipCatalog.ids : FlagshipCatalog.defaultBootstrapIDs
        for id in targets {
            _ = try host.installFromMarketplace(pluginID: id)
        }
        return host
    }

    /// 실창 캡처 시 빈 화면을 방지하기 위해 격리된 임시 볼트에 대표 실측/샘플 데이터를 예열한다.
    private static func seedLiveShowcaseData(host: PluginHost, tempVault: URL) {
        // #1 Clipboard: 멀티 UTI 항목 4종 + Concealed 차단 1건
        _ = try? host.deliverClipboardEvent(
            text: "Modiv Zero-Residue 아키텍처 — 단일 불투명 볼트 · 12종 네이티브 플래그십",
            sourceApp: "Notes"
        )
        _ = try? host.deliverClipboardEvent(text: "#2563EB", sourceApp: "Figma")
        _ = try? host.deliverClipboardEvent(
            text: "https://modiv.ezbuilder.app/flagships?utm_source=demo&fbclid=xyz123",
            sourceApp: "Safari"
        )
        _ = try? host.deliverClipboardEvent(
            text: "struct FlagshipStudio: View {\n    var body: some View { Text(\"Modiv\") }\n}",
            sourceApp: "Xcode"
        )
        _ = try? host.deliverClipboardEvent(
            text: "super-secret-password-blocked",
            sourceApp: "1Password",
            pasteboardTypes: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]
        )

        // #2 Stats & #8 Power: 스파크라인 및 전력 계측 2회 예열
        _ = NativeBrokerHub.shared.telemetry.snapshot()
        _ = NativeBrokerHub.shared.telemetry.snapshot()
        _ = NativeBrokerHub.shared.power.snapshot()

        // #3 Cleaner: 즉시 완료되는 시드 디렉터리 트리로 Sunburst 디스크 맵 예열(장시간 스캔 스피너 방지)
        seedCleanerSunburstShowcase(tempVault: tempVault)

        // #4 Capture: 볼트에 경량 샘플 PNG + captures_index_json 1건 시드
        seedCaptureGalleryShowcase(host: host)

        // #5 Shelf: 선반 참조 아이템 2건
        _ = NativeBrokerHub.shared.shelf.addText(
            "Phase 2 Release Checklist — 12 Flagships Zero-Residue Verified",
            title: "Release Checklist"
        )
        _ = NativeBrokerHub.shared.shelf.addWebURL(
            "https://modiv.ezbuilder.app",
            title: "Modiv Docs"
        )

        // #10 Meeting: 집중 세션 히트맵 샘플 2건 기록
        NativeBrokerHub.shared.calendar.recordFocusSession(
            startedAt: Date().addingTimeInterval(-3600),
            durationMinutes: 50,
            category: "Deep Work",
            reflection: "12종 플래그십 통합 및 0-Byte 검증"
        )
        NativeBrokerHub.shared.calendar.recordFocusSession(
            startedAt: Date().addingTimeInterval(-1800),
            durationMinutes: 25,
            category: "QA",
            reflection: "Liquid Glass 1px 시각 QA"
        )

        // #19 TimeTrack: 24시간 타임라인 샘플 시드
        NativeBrokerHub.shared.timeTrack.recordSample(bundleID: "com.apple.dt.Xcode", appName: "Xcode", durationSeconds: 2400)
        NativeBrokerHub.shared.timeTrack.recordSample(bundleID: "com.figma.Desktop", appName: "Figma", durationSeconds: 1200)

        // #25 VoiceNote: 타임스탬프 자막 샘플 시드
        if NativeBrokerHub.shared.voiceNote.records().isEmpty {
            NativeBrokerHub.shared.voiceNote.addRecord(
                VoiceTranscriptRecord(
                    title: "Modiv 26종 출시 브리핑",
                    localeID: "ko-KR",
                    sourceKind: "live",
                    durationSeconds: 14.5,
                    segments: [
                        TranscriptSegment(startSeconds: 0.0, endSeconds: 4.8, text: "모디브 26종 네이티브 플래그십이 100% 온디바이스로 구동됩니다."),
                        TranscriptSegment(startSeconds: 4.8, endSeconds: 10.2, text: "SRT와 WebVTT 자막을 원클릭으로 복사하거나 저장할 수 있습니다.")
                    ],
                    fullText: "모디브 26종 네이티브 플래그십이 100% 온디바이스로 구동됩니다. SRT와 WebVTT 자막을 원클릭으로 복사하거나 저장할 수 있습니다."
                )
            )
        }

        host.toggleFavorite(pluginID: FlagshipCatalog.clipboardID)
        host.toggleFavorite(pluginID: FlagshipCatalog.statsID)
        host.refreshVaultAudit()
    }

    private static func seedCleanerSunburstShowcase(tempVault: URL) {
        let fm = FileManager.default
        let demoRoot = tempVault.appendingPathComponent("ShowcaseDiskMap", isDirectory: true)
        let samples: [(dir: String, file: String, bytes: Int)] = [
            ("XcodeDerived", "BuildCache.bin", 180_000),
            ("XcodeDerived/Products", "ModivApp.dSYM", 110_000),
            ("HomebrewCaches", "bottles-arm64.tar", 130_000),
            ("MediaExports", "StudioRender.mov", 150_000),
            ("NodePackages", "vite-bundle.js", 85_000),
            ("DiagnosticLogs", "telemetry-archive.log", 55_000)
        ]
        for item in samples {
            let folder = demoRoot.appendingPathComponent(item.dir, isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(repeating: 0x33, count: item.bytes).write(to: folder.appendingPathComponent(item.file))
        }
        let scanResult = DiskMapScanner.shared.scan(rootURL: demoRoot, maxDepth: 4, maxChildrenPerNode: 24)
        CleanerViewModel.shared.scanRootURL = demoRoot
        CleanerViewModel.shared.isScanningDisk = false
        CleanerViewModel.shared.diskScanResult = scanResult
        CleanerViewModel.shared.breadcrumbStack = [scanResult.root]
    }

    private static func seedCaptureGalleryShowcase(host: PluginHost) {
        let width = 640
        let height = 400
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        let bgColors = [
            CGColor(srgbRed: 0.08, green: 0.14, blue: 0.28, alpha: 1.0),
            CGColor(srgbRed: 0.02, green: 0.41, blue: 0.63, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 1]) {
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: CGFloat(width), y: CGFloat(height)),
                options: []
            )
        }
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
        cg.fill(CGRect(x: 44, y: 48, width: 552, height: 304))
        cg.setFillColor(CGColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.92))
        cg.fill(CGRect(x: 72, y: 244, width: 210, height: 22))
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78))
        cg.fill(CGRect(x: 72, y: 204, width: 390, height: 14))
        cg.fill(CGRect(x: 72, y: 176, width: 320, height: 14))
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
        let relPath = "captures/showcase_capture.png"
        guard (try? host.vault.writeVaultData(pngData, pluginID: FlagshipCatalog.captureID, bucket: "data", relativePath: relPath)) != nil else { return }

        let record = CaptureRecord(
            mode: .area,
            width: width,
            height: height,
            relativePath: relPath,
            byteSize: pngData.count,
            ocrText: "Modiv Capture Studio — Vision OCR & Media Optimizer",
            barcodes: []
        )
        if let json = try? JSONEncoder().encode([record]),
           let jsonStr = String(data: json, encoding: .utf8) {
            try? host.vault.setKV(pluginID: FlagshipCatalog.captureID, key: "captures_index_json", value: jsonStr)
        }
    }

    /// Package-only smoke. This intentionally does not instantiate the host or
    /// shared brokers, whose defaults can touch the signed-in user's state.
    private static func runSmoke() throws {
        let ids = FlagshipCatalog.ids
        guard ids.count == 26, Set(ids).count == ids.count else {
            throw Failure.smokeFailed("Expected 26 distinct native modules")
        }
        guard let resources = Bundle.main.resourceURL else {
            throw Failure.smokeFailed("Bundle resources unavailable")
        }
        let plugin = resources.appendingPathComponent("BundledPlugins/modiv.clipboard", isDirectory: true)
        let data = try Data(contentsOf: plugin.appendingPathComponent("modiv_clipboard.wasm"))
        let manifestData = try Data(contentsOf: plugin.appendingPathComponent("modiv.manifest.json"))
        guard let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let pin = manifest["sha256_pin"] as? String,
              pin == MarketplaceClient.sha256Hex(of: data) else {
            throw Failure.smokeFailed("Bundled WASM digest mismatch")
        }
        print("Packaged smoke passed: catalog and bundled WASM digest")
        var peers = Set<Int32>()
        for domain in ServiceDomain.allCases {
            let channel = try ServiceChannel(domain)
            let response = try channel.request(Data("probe".utf8))
            let fields = String(decoding: response, as: UTF8.self).split(separator: ":")
            guard fields.count == 2, fields[0] == domain.rawValue,
                  let pid = Int32(fields[1]), pid != getpid(), peers.insert(pid).inserted else {
                throw Failure.smokeFailed("Invalid XPC identity")
            }
            channel.close()
            if (try? channel.request(Data("probe".utf8), timeout: 1)) != nil {
                throw Failure.smokeFailed("Closed service accepted a request")
            }
            print("Verified nested service: \(domain.rawValue)")
        }
        let sandbox = ScriptSandbox(brokerDispatch: { command, _ in
            ["ok": command == "devports.list", "marker": "fixture-reply"]
        })
        guard let fixture = FlagshipCatalog.all.first(where: { $0.id == FlagshipCatalog.devportsID }) else {
            throw Failure.smokeFailed("Missing broker fixture")
        }
        let callback = try sandbox.initialState(
            script: "function initialState() { return modivBroker('devports.list', {}); }", manifest: fixture)
        guard callback.contains("fixture-reply") else { throw Failure.smokeFailed("Runtime callback") }
        let denied = try sandbox.initialState(
            script: "function initialState() { return modivBroker('audio.set_volume', {volume: 1}); }", manifest: fixture)
        guard denied.contains("broker_capability_denied") else { throw Failure.smokeFailed("Runtime denial") }
        let state = try sandbox.initialState(script: "function initialState() { return {probe: 734}; }")
        guard state.contains("734") else { throw Failure.smokeFailed("Script isolation") }
        let runtime = try WasmBridge()
        let loaded = try runtime.loadPlugin(manifest: FlagshipCatalog.clipboardManifest, wasmBytes: data, expectedSHA256: pin)
        guard loaded == pin else { throw Failure.smokeFailed("Runtime digest mismatch") }
        _ = try runtime.render(pluginID: FlagshipCatalog.clipboardID, surface: .commandBar)
        try runtime.unloadPlugin(pluginID: FlagshipCatalog.clipboardID)
        print("Verified sandboxed script and WASM execution")
    }

    // Retained for a future integration harness with injected system adapters.
    // It is deliberately not called by the package smoke command.
    private static func runLegacyIntegrationSmoke() throws {
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivSmoke-\(UUID().uuidString)", isDirectory: true)
        defer {
            FlagshipStudioRouter.shared.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        // 1. 공식 네이티브 플래그십 라우터 전수 등록 확인
        let expectedCount = FlagshipCatalog.all.count
        let registered = FlagshipStudioRouter.shared.registeredIDs
        guard registered.count == expectedCount else {
            throw Failure.smokeFailed("등록된 플래그십 모듈 수가 \(expectedCount)가 아님: \(registered.count)")
        }

        let host = try makeShowcaseHost(tempVault: tempVault, installAll12: true)
        guard host.installedPlugins.count == expectedCount else {
            throw Failure.smokeFailed("플래그십 설치 수 불일치: \(host.installedPlugins.count) / \(expectedCount)")
        }
        seedLiveShowcaseData(host: host, tempVault: tempVault)

        // 2. AI 생성 -> 마켓플레이스 게시 -> 설치 -> 0-Byte 삭제 E2E
        let group = DispatchGroup()
        var aiDraft: GeneratedPluginDraft?
        group.enter()
        Task {
            aiDraft = try? await host.aiGenerator.generatePlugin(
                prompt: "글자수 카운터 만들어줘",
                provider: .instantBuilder
            )
            group.leave()
        }
        while group.wait(timeout: .now()) == .timedOut {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        guard let draft = aiDraft else {
            throw Failure.smokeFailed("AI 플러그인 생성 실패")
        }
        _ = try host.publishToMarketplace(draft.package)
        _ = try host.installFromMarketplace(pluginID: draft.package.id)
        let aiPurge = try host.purgePlugin(pluginID: draft.package.id, backupBeforeDelete: false)
        guard aiPurge.isZeroResidueVerified else {
            throw Failure.smokeFailed("AI 모듈 0-Byte 삭제 실패")
        }

        // 3. UI 렌더 검증 (팝오버 PNG)
        let pngURL = tempVault.appendingPathComponent("smoke.png")
        let appState = ModivAppState()
        appState.appearanceMode = .light
        appState.activePluginID = FlagshipCatalog.clipboardID
        let popView = MenuBarPopoverView(host: host, appState: appState).frame(width: 376, height: 590)
        try capture(popView, path: pngURL.path, size: CGSize(width: 376, height: 590), light: true)
        guard let rep = NSBitmapImageRep(data: try Data(contentsOf: pngURL)),
              rep.pixelsWide == 376 && rep.pixelsHigh == 590 else {
            throw Failure.invalidImage
        }

        // 3.5. 대시보드 Bento 실창 리사이즈·편집 완료 실제 AppKit 이벤트 E2E 검증
        try runBentoUIInteractionE2E(host: host)

        // 4. 12종 전수 6단계 0-Byte 삭제 검증
        for id in FlagshipCatalog.ids {
            let report = try host.purgePlugin(pluginID: id, backupBeforeDelete: false)
            guard report.isZeroResidueVerified else {
                throw Failure.smokeFailed("0-Byte 삭제 검증 실패 (\(id)): 잔여 \(report.totalRemainingBytes) Bytes")
            }
        }
        _ = try host.installFromMarketplace(pluginID: FlagshipCatalog.clipboardID)
        print("Modiv Flagship \(expectedCount) 스모크 통과: \(expectedCount)종 라우터 등록·설치·UI 렌더·Bento 리사이즈/편집완료 E2E·AI 생태계·전수 0-Byte 삭제 완료")
    }

    /// 실제 AppKit NSWindow + NSHostingView에서 Bento 리사이즈 드래그·클릭 순환·편집 완료 버튼 클릭을 NSEvent로 직접 검증한다.
    private static func runBentoUIInteractionE2E(host: PluginHost) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()

        let state = ModivAppState()
        state.appearanceMode = .dark
        state.language = .ko
        let store = HomeBentoStore()
        store.bind(vault: host.vault)
        store.resetDefault()

        let winSize = CGSize(width: 1120, height: 960)
        var seededLive = HomeLiveSnapshot()
        seededLive.diskFreeGB = 145
        seededLive.diskTotalGB = 926
        seededLive.openWindowCount = 6
        seededLive.audioOutputName = "GainMesh"
        seededLive.audioVolume = 0.01
        seededLive.totalPortCount = 31
        seededLive.topPorts = [
            ListeningPortEntry(port: 3283, pid: 1001, processName: "ARDAgent", address: "127.0.0.1", gitRoot: "", ownedByCurrentUser: true),
            ListeningPortEntry(port: 4870, pid: 1002, processName: "node", address: "127.0.0.1", gitRoot: "", ownedByCurrentUser: true),
            ListeningPortEntry(port: 8080, pid: 1003, processName: "swift", address: "127.0.0.1", gitRoot: "", ownedByCurrentUser: true)
        ]
        seededLive.recentClips = [
            ClipboardEntry(id: "clip-1", kind: .image, text: "544 x 1584 px", previewTitle: "544 x 1584 px", sourceAppName: "Modiv", contentHash: "h1", byteSize: 128),
            ClipboardEntry(id: "clip-2", kind: .image, text: "1976 x 1444 px", previewTitle: "1976 x 1444 px", sourceAppName: "Modiv", contentHash: "h2", byteSize: 256),
            ClipboardEntry(id: "clip-3", kind: .link, text: "https://example.com", previewTitle: "https://example.com", sourceAppName: "Safari", contentHash: "h3", byteSize: 64)
        ]
        let view = HomeView(host: host, appState: state, availableWidth: winSize.width, initialStore: store, initialLive: seededLive)
            .frame(width: winSize.width, height: winSize.height)
            .environment(\.colorScheme, .dark)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.frame = CGRect(origin: .zero, size: winSize)

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: 80, y: 80), size: winSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.close() }

        func pump(_ sec: TimeInterval = 0.08) {
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(sec))
            hosting.layoutSubtreeIfNeeded()
        }

        func findResizeGrips(in root: NSView) -> [BentoResizeGripNSView] {
            var found: [BentoResizeGripNSView] = []
            if let grip = root as? BentoResizeGripNSView {
                found.append(grip)
            }
            for sub in root.subviews {
                found.append(contentsOf: findResizeGrips(in: sub))
            }
            return found
        }

        func findTapControl(id targetID: String, in root: NSView) -> BentoNativeTapNSView? {
            if let v = root as? BentoNativeTapNSView, v.controlID == targetID {
                return v
            }
            for sub in root.subviews {
                if let match = findTapControl(id: targetID, in: sub) {
                    return match
                }
            }
            return nil
        }

        func buttonCenterInWindow(_ id: String) -> CGPoint? {
            if let tapView = findTapControl(id: id, in: hosting) {
                return tapView.convert(CGPoint(x: tapView.bounds.midX, y: tapView.bounds.midY), to: nil)
            }
            guard let rect = store.buttonFramesInWindowTopLeft[id], rect.width > 10, rect.height > 10 else {
                return nil
            }
            return CGPoint(x: rect.midX, y: hosting.bounds.height - rect.midY)
        }

        func sendMouseDrag(from startWin: CGPoint, to endWin: CGPoint, steps: Int = 5) {
            let t0 = ProcessInfo.processInfo.systemUptime
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: startWin,
                modifierFlags: [],
                timestamp: t0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            ) {
                window.sendEvent(down)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            if steps > 0 {
                for i in 1...steps {
                    let frac = CGFloat(i) / CGFloat(steps)
                    let pt = CGPoint(
                        x: startWin.x + (endWin.x - startWin.x) * frac,
                        y: startWin.y + (endWin.y - startWin.y) * frac
                    )
                    if let drag = NSEvent.mouseEvent(
                        with: .leftMouseDragged,
                        location: pt,
                        modifierFlags: [],
                        timestamp: t0 + Double(i) * 0.015,
                        windowNumber: window.windowNumber,
                        context: nil,
                        eventNumber: 1,
                        clickCount: 1,
                        pressure: 1.0
                    ) {
                        window.sendEvent(drag)
                    }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
            }
            if let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: endWin,
                modifierFlags: [],
                timestamp: t0 + 0.12,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 0.0
            ) {
                window.sendEvent(up)
            }
        }

        pump(0.12)
        guard !store.isEditing else {
            throw Failure.smokeFailed("Bento E2E: 초기 상태는 편집 모드가 아니어야 함")
        }

        // 1) 편집 모드 진입 검증 (Dock의 '레이아웃 편집' 버튼 실클릭)
        guard let dockRectBefore = store.buttonFramesInWindowTopLeft["bento.dock.editToggle"],
              let dockCenterBefore = buttonCenterInWindow("bento.dock.editToggle") else {
            throw Failure.smokeFailed("Bento E2E: studioDock의 '레이아웃 편집' 버튼 프레임을 찾지 못함")
        }
        let hitBefore = hosting.hitTest(dockCenterBefore)
        sendMouseDrag(from: dockCenterBefore, to: dockCenterBefore, steps: 0)
        pump(0.20)
        guard store.isEditing else {
            throw Failure.smokeFailed("Bento E2E: '레이아웃 편집' 실클릭 후 store.isEditing이 true로 전환되지 않음 (rect=\(dockRectBefore), winPt=\(dockCenterBefore), hit=\(String(describing: hitBefore)), isKey=\(window.isKeyWindow), bounds=\(hosting.bounds))")
        }

        // 2) 리사이즈 그립 실제 마운트 + hitTest 검증 (.draggable에 가로채이지 않아야 함)
        let grips = findResizeGrips(in: hosting)
        guard let powerGrip = grips.first(where: { $0.itemID == DashboardWidgetKind.powerArc.rawValue }),
              grips.contains(where: { $0.itemID == DashboardWidgetKind.controlPad.rawValue }),
              grips.contains(where: { $0.itemID == DashboardWidgetKind.storageDonut.rawValue }) else {
            throw Failure.smokeFailed("Bento E2E: 편집 모드 리사이즈 그립 마운트 부족 (\(grips.count)개)")
        }

        let powerCenter = powerGrip.convert(CGPoint(x: powerGrip.bounds.midX, y: powerGrip.bounds.midY), to: nil)
        guard hosting.hitTest(powerCenter) === powerGrip else {
            throw Failure.smokeFailed("Bento E2E: powerArc 리사이즈 그립 hitTest 실패 (상위 뷰가 이벤트를 가로챔)")
        }

        // 3) 실제 NSEvent 드래그 리사이즈: powerArc(2x1) 아래로 60pt 드래그 -> 2x2(large)
        // AppKit 윈도우 좌표는 Y가 위로 증가하므로 아래로 드래그는 y - 60
        sendMouseDrag(from: powerCenter, to: CGPoint(x: powerCenter.x, y: powerCenter.y - 60))
        pump(0.35)
        let powerAfter = store.items.first(where: { $0.kind == .powerArc })?.size
        guard powerAfter == .large else {
            throw Failure.smokeFailed("Bento E2E: powerArc 아래 드래그 리사이즈 실패 (기대: large, 실제: \(String(describing: powerAfter)))")
        }

        // 4) 실제 NSEvent 드래그 리사이즈: controlPad(2x1) 우측 60pt 드래그 -> 4x1(strip)
        let refreshedGrips1 = findResizeGrips(in: hosting)
        guard let controlGripLive = refreshedGrips1.first(where: { $0.itemID == DashboardWidgetKind.controlPad.rawValue }) else {
            throw Failure.smokeFailed("Bento E2E: controlPad 리사이즈 그립 재탐색 실패")
        }
        let controlCenter = controlGripLive.convert(CGPoint(x: controlGripLive.bounds.midX, y: controlGripLive.bounds.midY), to: nil)
        sendMouseDrag(from: controlCenter, to: CGPoint(x: controlCenter.x + 60, y: controlCenter.y))
        pump(0.35)
        let controlAfter = store.items.first(where: { $0.kind == .controlPad })?.size
        guard controlAfter == .strip else {
            throw Failure.smokeFailed("Bento E2E: controlPad 우측 드래그 리사이즈 실패 (기대: strip, 실제: \(String(describing: controlAfter)))")
        }

        // 5) 실제 NSEvent 클릭 리사이즈 순환: storageDonut(1x1) 그립 클릭 -> 2x1(wide)
        let refreshedGrips2 = findResizeGrips(in: hosting)
        guard let storageGripLive = refreshedGrips2.first(where: { $0.itemID == DashboardWidgetKind.storageDonut.rawValue }) else {
            throw Failure.smokeFailed("Bento E2E: storageDonut 리사이즈 그립 재탐색 실패")
        }
        let storageCenter = storageGripLive.convert(CGPoint(x: storageGripLive.bounds.midX, y: storageGripLive.bounds.midY), to: nil)
        sendMouseDrag(from: storageCenter, to: storageCenter, steps: 0)
        pump(0.35)
        let storageAfter = store.items.first(where: { $0.kind == .storageDonut })?.size
        guard storageAfter == .wide else {
            throw Failure.smokeFailed("Bento E2E: storageDonut 그립 클릭 순환 실패 (기대: wide, 실제: \(String(describing: storageAfter)))")
        }

        // 5.5) 카드 상단 직접 크기 선택 칩 실클릭: macPulse(2x2) -> 2x1(wide)
        guard let macWideCenter = buttonCenterInWindow("bento.size.macPulse.wide") else {
            throw Failure.smokeFailed("Bento E2E: macPulse 직접 크기 칩(2x1) 탐색 실패")
        }
        sendMouseDrag(from: macWideCenter, to: macWideCenter, steps: 0)
        pump(0.35)
        let macAfter = store.items.first(where: { $0.kind == .macPulse })?.size
        guard macAfter == .wide else {
            throw Failure.smokeFailed("Bento E2E: macPulse 상단 2x1 칩 실클릭 실패 (기대: wide, 실제: \(String(describing: macAfter)))")
        }

        // 6) 상단 Sticky 툴바 '편집 완료' 존재 확인 + 하단 studioDock '편집 완료' 실클릭으로 편집 종료 검증
        guard buttonCenterInWindow("bento.toolbar.done") != nil else {
            throw Failure.smokeFailed("Bento E2E: 상단 고정 툴바의 '편집 완료' 버튼 프레임 누락")
        }
        guard let dockDoneCenter = buttonCenterInWindow("bento.dock.editToggle") else {
            throw Failure.smokeFailed("Bento E2E: 편집 모드 중 studioDock '편집 완료' 프레임 탐색 실패")
        }
        guard hosting.hitTest(dockDoneCenter) != nil else {
            throw Failure.smokeFailed("Bento E2E: studioDock '편집 완료' 버튼 hitTest nil")
        }
        sendMouseDrag(from: dockDoneCenter, to: dockDoneCenter, steps: 0)
        pump(0.20)
        guard !store.isEditing else {
            throw Failure.smokeFailed("Bento E2E: studioDock '편집 완료' 실클릭 후에도 store.isEditing이 false로 닫히지 않음")
        }

        // 7) 상단 Sticky '편집 완료' 버튼도 실클릭 검증
        store.isEditing = true
        pump(0.25)
        guard let topDoneCenter = buttonCenterInWindow("bento.toolbar.done") else {
            throw Failure.smokeFailed("Bento E2E: 재진입 후 상단 '편집 완료' 프레임 탐색 실패")
        }
        sendMouseDrag(from: topDoneCenter, to: topDoneCenter, steps: 0)
        pump(0.20)
        guard !store.isEditing else {
            throw Failure.smokeFailed("Bento E2E: 상단 고정 툴바 '편집 완료' 실클릭 후에도 편집 모드가 종료되지 않음")
        }

        // 8) 1px 오차 허용 0 검증: 클립보드(2x1)·로컬 포트(2x1) / 저장공간(1x1)·스냅(1x1)·오디오(2x1) 행 높이·여백 실측
        store.items = [
            DashboardWidgetItem(kind: .clipboardPeek, size: .wide),
            DashboardWidgetItem(kind: .livePorts, size: .wide),
            DashboardWidgetItem(kind: .storageDonut, size: .compact),
            DashboardWidgetItem(kind: .windowSnap, size: .compact),
            DashboardWidgetItem(kind: .audioMini, size: .wide),
            DashboardWidgetItem(kind: .studioDock, size: .strip)
        ]
        store.tileFramesInWindowTopLeft.removeAll()
        pump(0.95)

        let expectedRowH = BentoGridLayout.defaultRowUnitHeight
        let expectedGap = BentoGridLayout.defaultSpacing
        let row1IDs = [DashboardWidgetKind.clipboardPeek.rawValue, DashboardWidgetKind.livePorts.rawValue]
        let row2IDs = [DashboardWidgetKind.storageDonut.rawValue, DashboardWidgetKind.windowSnap.rawValue, DashboardWidgetKind.audioMini.rawValue]
        for id in row1IDs + row2IDs {
            guard let rect = store.tileFramesInWindowTopLeft[id] else {
                throw Failure.smokeFailed("Bento 1px E2E: 카드 프레임 미수집 (\(id))")
            }
            guard abs(rect.height - expectedRowH) <= 0.5 else {
                throw Failure.smokeFailed("Bento 1px E2E: \(id) 높이 불일치 (기대: \(expectedRowH), 실제: \(rect.height))")
            }
        }
        if let clipR = store.tileFramesInWindowTopLeft[DashboardWidgetKind.clipboardPeek.rawValue],
           let portR = store.tileFramesInWindowTopLeft[DashboardWidgetKind.livePorts.rawValue],
           let storR = store.tileFramesInWindowTopLeft[DashboardWidgetKind.storageDonut.rawValue],
           let snapR = store.tileFramesInWindowTopLeft[DashboardWidgetKind.windowSnap.rawValue],
           let audR = store.tileFramesInWindowTopLeft[DashboardWidgetKind.audioMini.rawValue] {
            guard abs(clipR.maxY - portR.maxY) <= 0.5 else {
                throw Failure.smokeFailed("Bento 1px E2E: 클립보드(\(clipR.maxY))와 로컬 포트(\(portR.maxY)) 하단 정렬 어긋남")
            }
            guard abs(storR.maxY - snapR.maxY) <= 0.5 && abs(snapR.maxY - audR.maxY) <= 0.5 else {
                throw Failure.smokeFailed("Bento 1px E2E: 2행 하단 정렬 어긋남 (storage=\(storR.maxY), snap=\(snapR.maxY), audio=\(audR.maxY))")
            }
            let gapLeft = storR.minY - clipR.maxY
            let gapRight = audR.minY - portR.maxY
            guard abs(gapLeft - expectedGap) <= 0.5 && abs(gapRight - expectedGap) <= 0.5 else {
                throw Failure.smokeFailed("Bento 1px E2E: 행간 여백 불일치 (좌=\(gapLeft), 우=\(gapRight), 기대=\(expectedGap))")
            }
            guard abs(clipR.maxX - snapR.maxX) <= 0.5 else {
                throw Failure.smokeFailed("Bento 1px E2E: 2열 우측 경계 어긋남 (클립보드=\(clipR.maxX), 스냅=\(snapR.maxX))")
            }
        }
    }

    private static func runRAMCheck() throws {
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivRAM-\(UUID().uuidString)", isDirectory: true)
        defer {
            FlagshipStudioRouter.shared.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try makeShowcaseHost(tempVault: tempVault, installAll12: false)
        let renderLatencyMs = host.installedPlugins[FlagshipCatalog.clipboardID]?.lastLatencyMs ?? 0
        let footprintMB = host.telemetrySummary.hostFootprintMB
        let report = try host.purgePlugin(pluginID: FlagshipCatalog.clipboardID, backupBeforeDelete: false)
        let plistCount = host.vaultAudit.userPreferencesPluginPlistCount
        let rssMB = residentMemoryMB()

        print(String(format: "PHYS_FOOTPRINT_MB=%.2f", footprintMB))
        print(String(format: "RAM_RSS_MB=%.2f", rssMB))
        print(String(format: "RENDER_LATENCY_MS=%.3f", renderLatencyMs))
        print("PURGE_REMAINING_BYTES=\(report.totalRemainingBytes)")
        print("PREFERENCES_PLUGIN_PLISTS=\(plistCount)")
    }

    private static func renderAllScreens(to outDirPath: String) throws {
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivScreens-\(UUID().uuidString)", isDirectory: true)
        defer {
            FlagshipStudioRouter.shared.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try makeShowcaseHost(tempVault: tempVault, installAll12: true)
        seedLiveShowcaseData(host: host, tempVault: tempVault)

        let lightState = ModivAppState()
        lightState.appearanceMode = .light
        lightState.activePluginID = FlagshipCatalog.clipboardID

        let darkState = ModivAppState()
        darkState.appearanceMode = .dark
        darkState.activePluginID = FlagshipCatalog.clipboardID

        try capture(
            MenuBarPopoverView(host: host, appState: lightState).frame(width: 376, height: 590),
            path: outDir.appendingPathComponent("popover-light.png").path,
            size: CGSize(width: 376, height: 590),
            light: true
        )
        try capture(
            MenuBarPopoverView(host: host, appState: darkState).frame(width: 376, height: 590),
            path: outDir.appendingPathComponent("popover-dark.png").path,
            size: CGSize(width: 376, height: 590),
            light: false
        )
        try capture(
            ModivDSShowcase(),
            path: outDir.appendingPathComponent("ds-showcase.png").path,
            size: CGSize(width: 680, height: 400),
            light: true
        )

        lightState.selectedTab = .modules
        try capture(
            HubView(host: host, appState: lightState).frame(width: 1280, height: 800),
            path: outDir.appendingPathComponent("hub-light.png").path,
            size: CGSize(width: 1280, height: 800),
            light: true
        )
        darkState.selectedTab = .modules
        try capture(
            HubView(host: host, appState: darkState).frame(width: 1280, height: 800),
            path: outDir.appendingPathComponent("hub-dark.png").path,
            size: CGSize(width: 1280, height: 800),
            light: false
        )

        let paletteBackdrop = ZStack {
            Refraction()
            CommandPaletteView(host: host, appState: lightState).frame(width: 620, height: 420)
        }.frame(width: 760, height: 520)
        try capture(
            paletteBackdrop,
            path: outDir.appendingPathComponent("palette-light.png").path,
            size: CGSize(width: 760, height: 520),
            light: true
        )

        lightState.selectedTab = .marketplace
        try capture(
            HubView(host: host, appState: lightState).frame(width: 1280, height: 800),
            path: outDir.appendingPathComponent("marketplace-light.png").path,
            size: CGSize(width: 1280, height: 800),
            light: true
        )

        lightState.selectedTab = .settings
        try capture(
            HubView(host: host, appState: lightState).frame(width: 1280, height: 800),
            path: outDir.appendingPathComponent("settings-light.png").path,
            size: CGSize(width: 1280, height: 800),
            light: true
        )

        _ = try host.purgePlugin(pluginID: FlagshipCatalog.clipboardID, backupBeforeDelete: false)
        _ = try host.installFromMarketplace(pluginID: FlagshipCatalog.clipboardID)
        lightState.selectedTab = .vault
        try capture(
            HubView(host: host, appState: lightState).frame(width: 1280, height: 800),
            path: outDir.appendingPathComponent("vault-audit.png").path,
            size: CGSize(width: 1280, height: 800),
            light: true
        )

        print("Modiv 스크린샷 9종 저장 완료: \(outDir.path)")
    }

    private static func generateSampleAIDraft(host: PluginHost) -> GeneratedPluginDraft? {
        let group = DispatchGroup()
        var aiDraft: GeneratedPluginDraft?
        group.enter()
        Task {
            aiDraft = try? await host.aiGenerator.generatePlugin(
                prompt: "글자수·단어수·바이트를 실시간 계산하는 카운터 만들어줘",
                provider: .instantBuilder
            )
            group.leave()
        }
        while group.wait(timeout: .now()) == .timedOut {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return aiDraft
    }

    private static func renderLiveCapture(to outDirPath: String) throws {
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivLive-\(UUID().uuidString)", isDirectory: true)
        defer {
            FlagshipStudioRouter.shared.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try makeShowcaseHost(tempVault: tempVault, installAll12: true)
        seedLiveShowcaseData(host: host, tempVault: tempVault)
        let aiDraft = generateSampleAIDraft(host: host)

        func captureLiveWindow<V: View>(
            _ view: V,
            name: String,
            size: CGSize,
            light: Bool,
            borderless: Bool = false,
            toolbarState: ModivAppState? = nil,
            settleSeconds: TimeInterval = 0.45
        ) throws {
            let path = outDir.appendingPathComponent(name).path
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            let hosting = NSHostingView(rootView: view.environment(\.colorScheme, light ? .light : .dark))
            hosting.sizingOptions = []
            hosting.safeAreaRegions = []
            let style: NSWindow.StyleMask = borderless ? [.borderless] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: style,
                backing: .buffered,
                defer: false
            )
            var titlebarCtrl: ModivTitlebarController?
            if borderless {
                window.isOpaque = false
                window.backgroundColor = .clear
            } else if let state = toolbarState {
                state.updateWindowSize(width: size.width, height: size.height)
                let ctrl = ModivTitlebarController(host: host, appState: state, onOpenPalette: {})
                ctrl.attach(to: window)
                titlebarCtrl = ctrl
            } else {
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.titlebarSeparatorStyle = .none
            }
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.center()
            window.makeKeyAndOrderFront(nil)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(settleSeconds))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", path]
            try? proc.run()
            proc.waitUntilExit()
            _ = titlebarCtrl
            window.close()

            if !FileManager.default.fileExists(atPath: path) {
                try capture(view, path: path, size: size, light: light)
            }
        }

        let lightState = ModivAppState()
        lightState.appearanceMode = .light
        lightState.setLanguage(.ko, host: host)

        let darkState = ModivAppState()
        darkState.appearanceMode = .dark
        darkState.language = .ko

        // 1. 홈 (라이트 / 다크)
        lightState.selectedTab = .home
        try captureLiveWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-home-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )
        darkState.selectedTab = .home
        try captureLiveWindow(
            HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-home-dark.png",
            size: CGSize(width: 1280, height: 800),
            light: false,
            toolbarState: darkState
        )

        // 1.5. 홈 대시보드 편집 모드 실창 캡처 (다크 / 라이트)
        let editStoreDark = HomeBentoStore()
        editStoreDark.bind(vault: host.vault)
        editStoreDark.isEditing = true
        try captureLiveWindow(
            HomeView(host: host, appState: darkState, availableWidth: 1040, initialStore: editStoreDark)
                .padding(.top, 52)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(M.canvas),
            name: "live-home-edit-dark.png",
            size: CGSize(width: 1080, height: 760),
            light: false,
            toolbarState: darkState
        )
        let editStoreLight = HomeBentoStore()
        editStoreLight.bind(vault: host.vault)
        editStoreLight.isEditing = true
        try captureLiveWindow(
            HomeView(host: host, appState: lightState, availableWidth: 1040, initialStore: editStoreLight)
                .padding(.top, 52)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(M.canvas),
            name: "live-home-edit-light.png",
            size: CGSize(width: 1080, height: 760),
            light: true,
            toolbarState: lightState
        )

        // 2. 스토어 (라이트 / 다크 / EN)
        lightState.selectedTab = .marketplace
        try captureLiveWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-marketplace-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )
        darkState.selectedTab = .marketplace
        try captureLiveWindow(
            HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-marketplace-dark.png",
            size: CGSize(width: 1280, height: 800),
            light: false,
            toolbarState: darkState
        )

        let enState = ModivAppState()
        enState.appearanceMode = .light
        enState.setLanguage(.en, host: host)
        enState.selectedTab = .marketplace
        try captureLiveWindow(
            HubView(host: host, appState: enState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-marketplace-en-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: enState
        )
        lightState.setLanguage(.ko, host: host)

        // 3. 설정 & 커뮤니티 센터
        lightState.selectedTab = .settings
        try captureLiveWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-settings-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )

        // 4. 메뉴바 팝오버 (클립보드 프로 컴팩트 뷰)
        lightState.activePluginID = FlagshipCatalog.clipboardID
        try captureLiveWindow(
            MenuBarPopoverView(host: host, appState: lightState).frame(width: 376, height: 590),
            name: "live-popover-light.png",
            size: CGSize(width: 376, height: 590),
            light: true,
            borderless: true
        )

        // 5. 성능·볼트 감사 (실제 0-Byte 삭제 영수증 포함)
        if let draft = aiDraft {
            _ = try? host.publishToMarketplace(draft.package)
            _ = try? host.installFromMarketplace(pluginID: draft.package.id)
            _ = try? host.purgePlugin(pluginID: draft.package.id, backupBeforeDelete: false)
        }
        lightState.selectedTab = .vault
        try captureLiveWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-monitor-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )

        // 6. 설정 (라이트 / 다크)
        lightState.selectedTab = .settings
        try captureLiveWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-settings-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )
        darkState.selectedTab = .settings
        try captureLiveWindow(
            HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-settings-dark.png",
            size: CGSize(width: 1280, height: 800),
            light: false,
            toolbarState: darkState
        )

        // 7. 공식 네이티브 플래그십 스튜디오 12종 전체 실창 캡처 (라이트 12종 + 다크 대표 2종)
        lightState.selectedTab = .modules
        for manifest in FlagshipCatalog.all {
            let short = manifest.id.replacingOccurrences(of: "modiv.", with: "")
            lightState.activePluginID = manifest.id
            try captureLiveWindow(
                HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
                name: "live-flagship-\(short)-light.png",
                size: CGSize(width: 1280, height: 800),
                light: true,
                toolbarState: lightState,
                settleSeconds: 0.50
            )
        }

        darkState.selectedTab = .modules
        for darkID in [
            FlagshipCatalog.statsID,
            FlagshipCatalog.clipboardID,
            FlagshipCatalog.mxMouseID,
            FlagshipCatalog.soulverID,
            FlagshipCatalog.netGuardID,
            FlagshipCatalog.presenterID,
            FlagshipCatalog.wellnessID,
            FlagshipCatalog.pdfStudioID,
            FlagshipCatalog.mediaConvID,
            FlagshipCatalog.popActionsID,
            FlagshipCatalog.voiceNoteID,
            FlagshipCatalog.dialogJumpID
        ] {
            let short = darkID.replacingOccurrences(of: "modiv.", with: "")
            darkState.activePluginID = darkID
            try captureLiveWindow(
                HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
                name: "live-flagship-\(short)-dark.png",
                size: CGSize(width: 1280, height: 800),
                light: false,
                toolbarState: darkState,
                settleSeconds: 0.50
            )
        }

        // 8. 반응형 소형 창 (680x540)
        let compactState = ModivAppState()
        compactState.appearanceMode = .light
        compactState.language = .ko
        compactState.selectedTab = .home
        try captureLiveWindow(
            HubView(host: host, appState: compactState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-compact-680-home.png",
            size: CGSize(width: 680, height: 540),
            light: true,
            toolbarState: compactState
        )
        compactState.selectedTab = .marketplace
        try captureLiveWindow(
            HubView(host: host, appState: compactState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-compact-680-marketplace.png",
            size: CGSize(width: 680, height: 540),
            light: true,
            toolbarState: compactState
        )
        compactState.selectedTab = .modules
        compactState.activePluginID = FlagshipCatalog.statsID
        try captureLiveWindow(
            HubView(host: host, appState: compactState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "live-compact-680-hub.png",
            size: CGSize(width: 680, height: 540),
            light: true,
            toolbarState: compactState
        )

        print("Modiv 플래그십 \(FlagshipCatalog.all.count)종 + 핵심 화면 실창 캡처 완료: \(outDir.path)")
    }

    private static func runCLI(_ args: [String]) throws {
        guard let sub = args.first else {
            print("사용법: Modiv --cli <list|install <id>|ai <prompt>|publish <path>>")
            return
        }
        let host = try PluginHost()
        switch sub {
        case "list":
            for entry in host.marketplaceEntries {
                print("\(entry.id)\t\(entry.manifest.runtimeKind.rawValue)\t\(entry.manifest.name)")
            }
        case "install":
            guard args.count >= 2 else { throw Failure.invalidPath }
            let rec = try host.installFromMarketplace(pluginID: args[1])
            print("설치 완료: \(rec.id) (\(rec.manifest.name))")
        case "publish":
            guard args.count >= 2 else { throw Failure.invalidPath }
            let pkg = try host.marketplace.importModivPkg(from: URL(fileURLWithPath: args[1]))
            let published = try host.publishToMarketplace(pkg)
            print("게시 완료: \(published.entry.id) (\(published.entry.manifest.name))")
        case "ai":
            let prompt = args.dropFirst().joined(separator: " ")
            let group = DispatchGroup()
            var result: GeneratedPluginDraft?
            group.enter()
            Task {
                result = try? await host.aiGenerator.generatePlugin(prompt: prompt, provider: .instantBuilder)
                group.leave()
            }
            while group.wait(timeout: .now()) == .timedOut {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            if let draft = result {
                print("AI 생성 완료: \(draft.package.id) (\(draft.package.manifest.name))")
            }
        case "display-restore":
            DisplayDDCAdapter.shared.refreshAVServices()
            let cfg = DisplayFlagshipModule.loadAutoRestoreConfig(from: host.vault)
            let force = args.contains("--force")
            let vaultRef = host.vault
            DisplayBrightnessRestoreEngine.shared.start(
                config: cfg,
                onPersist: { updated in
                    DisplayFlagshipModule.saveAutoRestoreConfig(updated, to: vaultRef)
                }
            )
            let outcomes = DisplayBrightnessRestoreEngine.shared.performRestorePassSync(
                reason: "cli_verify",
                forceWrite: force
            )
            DisplayBrightnessRestoreEngine.shared.stop()
            if outcomes.isEmpty {
                print("복원 대상 외장 모니터가 없거나 자동 복원이 꺼져 있습니다.")
            }
            for o in outcomes {
                print("\(o.displayName) [\(o.displayKey)]: before=\(o.observedBefore.map(String.init) ?? "nil")% target=\(o.targetBrightness)% verified=\(o.verifiedAfter.map(String.init) ?? "nil")% restored=\(o.restored) matched=\(o.skippedAlreadyMatched) reason=\(o.reason)")
            }
        default:
            print("알 수 없는 명령: \(sub)")
        }
    }

    private static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}
