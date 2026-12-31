import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// GitHub 저장소 홍보용 최신 UI 스크린샷(10종)과 1280x640 OpenGraph 소셜 프리뷰를 결정론적으로 생성한다.
/// 사용자 실제 클립보드/볼트를 절대 건드리지 않고 격리된 임시 볼트와 정제된 데모 데이터만 사용한다.
@MainActor enum GitHubShowcaseExporter {
    static func export(to outDirPath: String) throws {
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivGitHubShowcase-\(UUID().uuidString)", isDirectory: true)
        defer {
            FlagshipStudioRouter.shared.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            ClipboardProBroker.shared.stopMonitoring()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try PluginHost(vaultRootURL: tempVault)
        FlagshipStudioRouter.shared.wireHost(host)
        for id in FlagshipCatalog.ids {
            _ = try host.installFromMarketplace(pluginID: id)
        }

        seedSanitizedShowcase(host: host, tempVault: tempVault)

        // 공지사항 24건(catalog/announcements.json) 로드
        let announcements = loadLocalAnnouncements()

        let lightState = ModivAppState()
        lightState.appearanceMode = .light
        lightState.setLanguage(.ko, host: host)
        lightState.announcements = announcements

        let darkState = ModivAppState()
        darkState.appearanceMode = .dark
        darkState.language = .ko
        darkState.announcements = announcements

        func renderWindow<V: View>(
            _ view: V,
            name: String,
            size: CGSize,
            light: Bool,
            borderless: Bool = false,
            toolbarState: ModivAppState? = nil,
            settleSeconds: TimeInterval = 0.55
        ) throws {
            let path = outDir.appendingPathComponent(name).path
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            let hosting = NSHostingView(rootView: view.environment(\.colorScheme, light ? .light : .dark))
            hosting.sizingOptions = []
            hosting.safeAreaRegions = []
            let style: NSWindow.StyleMask = borderless
                ? [.borderless]
                : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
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
                try capture(view, path: path, size: size, scale: 2, light: light)
            }
        }

        // 1. 홈 Bento 대시보드 (Dark / Light)
        darkState.selectedTab = .home
        try renderWindow(
            HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "hero-home-dark.png",
            size: CGSize(width: 1280, height: 800),
            light: false,
            toolbarState: darkState
        )
        lightState.selectedTab = .home
        try renderWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "hero-home-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )

        // 2. 공식 26종 스토어 (Dark / Light)
        darkState.selectedTab = .marketplace
        try renderWindow(
            HubView(host: host, appState: darkState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "store-26-dark.png",
            size: CGSize(width: 1280, height: 800),
            light: false,
            toolbarState: darkState
        )
        lightState.selectedTab = .marketplace
        try renderWindow(
            HubView(host: host, appState: lightState, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
            name: "store-26-light.png",
            size: CGSize(width: 1280, height: 800),
            light: true,
            toolbarState: lightState
        )

        // 3. 핵심 플래그십 5종 스튜디오 (Dark Liquid Glass 통일 톤, 개인 앱명 노출 차단)
        StatsViewModel.shared.privacyBannerDismissed = true
        StatsViewModel.shared.selectedTab = .coresPower
        seedCleanerSunburstShowcase(tempVault: tempVault)

        darkState.selectedTab = .modules
        let spotlights: [(id: String, file: String, light: Bool, settle: TimeInterval)] = [
            (FlagshipCatalog.mxMouseID, "studio-mxmouse.png", false, 0.70),
            (FlagshipCatalog.displayID, "studio-display.png", false, 2.80),
            (FlagshipCatalog.clipboardID, "studio-clipboard.png", false, 0.70),
            (FlagshipCatalog.statsID, "studio-stats.png", false, 1.50),
            (FlagshipCatalog.cleanerID, "studio-cleaner.png", false, 0.75)
        ]
        for item in spotlights {
            let st = item.light ? lightState : darkState
            st.selectedTab = .modules
            st.activePluginID = item.id
            try renderWindow(
                HubView(host: host, appState: st, embedTopBar: false).frame(maxWidth: .infinity, maxHeight: .infinity),
                name: item.file,
                size: CGSize(width: 1280, height: 800),
                light: item.light,
                toolbarState: st,
                settleSeconds: item.settle
            )
        }

        // 4. 공지사항 · 체인지로그 게시판 (2패널 대형 시트)
        try capture(
            ModivAnnouncementsSheet(appState: darkState, onDismiss: {})
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)),
            path: outDir.appendingPathComponent("announcements-board.png").path,
            size: CGSize(width: 960, height: 660),
            scale: 2,
            light: false
        )

        // 5. 앱 아이콘 512px PNG 최신 갱신
        let iconRenderer = ImageRenderer(content: ModivAppIcon())
        iconRenderer.scale = 512.0 / 1024.0
        if let cg = iconRenderer.cgImage,
           let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            try data.write(to: outDir.appendingPathComponent("modiv-icon.png"), options: .atomic)
        }

        // 6. GitHub OpenGraph 소셜 프리뷰 (정확히 1280x640 px)
        if let heroImage = NSImage(contentsOf: outDir.appendingPathComponent("hero-home-dark.png")) {
            let socialView = ModivSocialPreviewCard(heroScreenshot: heroImage)
            try capture(
                socialView,
                path: outDir.appendingPathComponent("social-preview.png").path,
                size: CGSize(width: 1280, height: 640),
                scale: 1,
                light: false
            )
        }

        print("GitHub 쇼케이스 에셋 11종 생성 완료: \(outDir.path)")
    }

    private static func seedSanitizedShowcase(host: PluginHost, tempVault: URL) {
        // 사용자 실제 macOS 클립보드가 캡처에 유출되지 않도록 감시 중단 및 초기화 후 정제 데이터만 주입
        ClipboardProBroker.shared.stopMonitoring()
        _ = ClipboardProBroker.shared.clearUnpinnedHistory()

        _ = try? host.deliverClipboardEvent(
            text: "Modiv Zero-Residue Architecture — 26 Native Studios, Single Opaque Vault, 0-Byte Uninstall",
            sourceApp: "Notes"
        )
        _ = try? host.deliverClipboardEvent(text: "#2563EB", sourceApp: "Figma")
        _ = try? host.deliverClipboardEvent(
            text: "https://github.com/ezBuilder/modiv?utm_source=showcase&fbclid=demo123",
            sourceApp: "Safari"
        )
        _ = try? host.deliverClipboardEvent(
            text: "struct NativeFlagshipStudio: View {\n    var body: some View { Text(\"Modiv v1.0.0\") }\n}",
            sourceApp: "Xcode"
        )
        _ = try? host.deliverClipboardEvent(
            text: "blocked-credential-sample",
            sourceApp: "1Password",
            pasteboardTypes: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]
        )

        _ = NativeBrokerHub.shared.telemetry.snapshot()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        _ = NativeBrokerHub.shared.telemetry.snapshot()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        _ = NativeBrokerHub.shared.telemetry.snapshot()
        _ = NativeBrokerHub.shared.power.snapshot()

        host.toggleFavorite(pluginID: FlagshipCatalog.mxMouseID)
        host.toggleFavorite(pluginID: FlagshipCatalog.displayID)
        host.toggleFavorite(pluginID: FlagshipCatalog.statsID)
        host.toggleFavorite(pluginID: FlagshipCatalog.clipboardID)
        host.toggleFavorite(pluginID: FlagshipCatalog.windowID)
        host.refreshVaultAudit()
    }

    private static func seedCleanerSunburstShowcase(tempVault: URL) {
        let fm = FileManager.default
        let demoRoot = tempVault.appendingPathComponent("MacintoshHD-Showcase", isDirectory: true)
        let samples: [(dir: String, file: String, bytes: Int)] = [
            ("XcodeDerived", "BuildCache.bin", 260_000),
            ("XcodeDerived/Products", "ModivApp.dSYM", 140_000),
            ("HomebrewCaches", "bottles-arm64.tar", 180_000),
            ("MediaExports", "StudioRender.mov", 210_000),
            ("SwiftPackages", "artifacts-cache.zip", 125_000),
            ("DiagnosticLogs", "system-archive.log", 75_000)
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

    private static func loadLocalAnnouncements() -> [ModivAnnouncement] {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let candidate = cwd.appendingPathComponent("catalog/announcements.json")
        guard let data = try? Data(contentsOf: candidate) else { return [] }
        if let feed = try? JSONDecoder().decode(ModivAnnouncementFeed.self, from: data) {
            return feed.items
        }
        return []
    }
}

/// GitHub 저장소 Social Preview(OpenGraph 1280x640) 전용 마스터 카드.
private struct ModivSocialPreviewCard: View {
    let heroScreenshot: NSImage

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [
                    Color(red: 0.045, green: 0.062, blue: 0.115),
                    Color(red: 0.065, green: 0.092, blue: 0.165),
                    Color(red: 0.038, green: 0.052, blue: 0.098)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // 은은한 스튜디오 앰비언트 글로우
            RadialGradient(
                colors: [Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.32), .clear],
                center: UnitPoint(x: 0.78, y: 0.25),
                startRadius: 20,
                endRadius: 520
            )
            RadialGradient(
                colors: [Color(red: 0.055, green: 0.647, blue: 0.914).opacity(0.20), .clear],
                center: UnitPoint(x: 0.18, y: 0.85),
                startRadius: 10,
                endRadius: 420
            )

            // 우측 실제 Modiv 다크 벤토 대시보드 프레이밍
            Image(nsImage: heroScreenshot)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 710, height: 444)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.55), radius: 36, x: -8, y: 18)
                .offset(x: 625, y: 28)

            // 좌측 브랜드 & 핵심 가치
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    ModivAppIcon(size: 56)
                        .shadow(color: Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.45), radius: 14, y: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ezBuilder / modiv")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.576, green: 0.773, blue: 0.992))
                        Text("GPL-3.0 Open Source · macOS 14+")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.58))
                    }
                }
                .padding(.bottom, 26)

                Text("Modiv")
                    .font(.system(size: 66, weight: .bold))
                    .tracking(-1.8)
                    .foregroundStyle(.white)
                    .padding(.bottom, 10)

                Text("26 Native macOS Flagships\nin One Ultra-Light App.")
                    .font(.system(size: 27, weight: .semibold))
                    .lineSpacing(4)
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.bottom, 16)

                Text("Replaces $1,227/yr of paid & OSS utilities — MX Master HID++,\nDisplay DDC Pro, Clipboard OCR, Window Snap, Audio Mixer & more.")
                    .font(.system(size: 14.5, weight: .regular))
                    .lineSpacing(4)
                    .foregroundStyle(Color.white.opacity(0.62))
                    .frame(maxWidth: 530, alignment: .leading)
                    .padding(.bottom, 28)

                HStack(spacing: 10) {
                    metricChip(title: "~47 MB", subtitle: "RAM Footprint")
                    metricChip(title: "0 Bytes", subtitle: "Uninstall Residue")
                    metricChip(title: "Swift + Rust", subtitle: "100% Native")
                }
            }
            .padding(.leading, 62)
            .frame(maxWidth: 580, alignment: .leading)
        }
        .frame(width: 1280, height: 640)
        .clipped()
    }

    private func metricChip(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.56))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
    }
}
