import ModivBrokers
import ModivCore
import SwiftUI

/// 메뉴바 정리 탭. 분석 결과만 받아 그리므로 진단 화면에서도 예시 값으로 그릴 수 있다.
struct ShelfMenuBarTabView: View {
    let analysis: MenuBarAnalysisSnapshot
    let lang: ResolvedLanguage
    let onRefresh: () -> Void

    @State private var showNativeSwitchConsentSheet = false

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        let geo = analysis.geometry
        let cfg = analysis.config
        let nativeStatus = MenuBarManagerBroker.shared.nativeSwitchStatus()

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("shelf.ice.geometry_title"),
                icon: "menubar.rectangle",
                tint: FlagshipPalette.cyan
            ) {
                Tool("arrow.clockwise", t("shelf.ice.rescan"), side: 28) {
                    onRefresh()
                }
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    // Functional Notch Geometry Visualization Bar
                    Canvas { ctx, size in
                        let totalW = max(1, geo.screenWidth)
                        let leftRatio = geo.leftSafeWidth / totalW
                        let notchRatio = geo.notchWidth / totalW
                        let rightRatio = geo.rightSafeWidth / totalW

                        let leftW = size.width * leftRatio
                        let notchW = size.width * notchRatio
                        let rightW = size.width * rightRatio

                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: 4, width: max(8, leftW - 3), height: size.height - 8), cornerRadius: 6), with: .color(M.over))
                        ctx.fill(Path(roundedRect: CGRect(x: leftW, y: 0, width: max(20, notchW), height: size.height), cornerRadius: 8), with: .color(M.ink.opacity(0.85)))
                        ctx.fill(Path(roundedRect: CGRect(x: leftW + notchW + 3, y: 4, width: max(8, rightW - 3), height: size.height - 8), cornerRadius: 6), with: .color(FlagshipPalette.cyan.opacity(0.24)))

                        // Occupied portion from right edge
                        let occFrac = min(1.0, analysis.rightOccupancyPercent / 100.0)
                        let occW = max(6, (rightW - 3) * occFrac)
                        let occColor = analysis.rightOccupancyPercent > 90 ? M.warn : FlagshipPalette.primary
                        ctx.fill(Path(roundedRect: CGRect(x: size.width - occW, y: 4, width: occW, height: size.height - 8), cornerRadius: 6), with: .color(occColor))
                    }
                    .frame(height: 26)

                    HStack(spacing: 12) {
                        FlagshipMetricRow(label: t("shelf.ice.display"), value: geo.displayName, monospaced: false)
                        FlagshipMetricRow(label: t("shelf.ice.notch_width"), value: "\(Int(geo.notchWidth)) pt")
                    }

                    FlagshipToggleRow(
                        icon: "line.3.horizontal.decrease.circle",
                        tint: FlagshipPalette.primary,
                        title: t("shelf.ice.divider_title"),
                        subtitle: t("shelf.ice.divider_sub"),
                        isOn: Binding(
                            get: { cfg.separatorEnabled },
                            set: { enabled in
                                MenuBarManagerBroker.shared.setSeparatorEnabled(enabled)
                                onRefresh()
                            }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "cursorarrow.motionlines",
                        tint: FlagshipPalette.cyan,
                        title: t("shelf.ice.hover_title"),
                        subtitle: t("shelf.ice.hover_sub"),
                        isOn: Binding(
                            get: { cfg.hoverToExpandEnabled },
                            set: { enabled in
                                MenuBarManagerBroker.shared.setHoverToExpandEnabled(enabled)
                                onRefresh()
                            }
                        )
                    )

                    if analysis.dividerOrder == .reversed || analysis.lastCollapseRefusedOrder == .reversed {
                        HStack(spacing: 8) {
                            Glyph("exclamationmark.triangle.fill", 13)
                                .foregroundStyle(M.warn)
                            Text(t("shelf.ice.order_reversed_warning"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Action("arrow.left.and.right", t("shelf.ice.force_expand"), kind: .soft) {
                                MenuBarManagerBroker.shared.forceExpand()
                                onRefresh()
                            }
                        }
                        .padding(10)
                        .background(M.warn.opacity(0.14), in: M.shape(10))
                    }

                    if cfg.separatorEnabled || cfg.isCollapsed {
                        HStack(spacing: 8) {
                            Action(
                                cfg.isCollapsed ? "chevron.right.circle.fill" : "chevron.left.circle.fill",
                                cfg.isCollapsed
                                    ? t("shelf.ice.expand_hidden")
                                    : t("shelf.ice.collapse_overflow"),
                                kind: .primary
                            ) {
                                if cfg.isCollapsed {
                                    MenuBarManagerBroker.shared.forceExpand()
                                } else {
                                    MenuBarManagerBroker.shared.toggleOverflowCollapsed()
                                }
                                onRefresh()
                            }

                            Action("rectangle.topthird.inset.filled", t("shelf.ice.open_secondary"), kind: .selected) {
                                NotchOverlayController.shared.showExpanded(lang: lang, mode: .iceBar)
                            }
                        }
                    }
                }
            }

            // macOS 27+ Native Menu Bar Hide Mode (Opt-In with Consent + Instant Recovery)
            FlagshipSectionCard(
                title: t("shelf.ice.native_title"),
                icon: "switch.2",
                tint: FlagshipPalette.primary
            ) {
                StatusPill(
                    label: L10n.tf("shelf.ice.native_ledger_count", lang: lang, nativeStatus.hiddenCount),
                    tone: nativeStatus.hiddenCount > 0 ? .warn : .neutral
                )
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    FlagshipToggleRow(
                        icon: "eye.slash.circle",
                        tint: FlagshipPalette.primary,
                        title: t("shelf.ice.native_title"),
                        subtitle: nativeStatus.isSupportedOS
                            ? t("shelf.ice.native_sub")
                            : t("shelf.ice.native_os_req"),
                        isOn: Binding(
                            get: { nativeStatus.isEnabled },
                            set: { enabled in
                                if enabled {
                                    showNativeSwitchConsentSheet = true
                                } else {
                                    MenuBarManagerBroker.shared.setNativeSwitchEnabled(false)
                                    onRefresh()
                                }
                            }
                        )
                    )
                    .disabled(!nativeStatus.isSupportedOS)
                    .opacity(nativeStatus.isSupportedOS ? 1.0 : 0.6)

                    HStack(spacing: 8) {
                        StatusPill(
                            label: t("shelf.ice.native_recovery_ready"),
                            tone: nativeStatus.isRecoveryReady ? .ok : .warn
                        )
                        Spacer(minLength: 6)
                        Action("arrow.uturn.backward.circle", t("shelf.ice.native_restore_now"), kind: .soft) {
                            _ = MenuBarManagerBroker.shared.restoreAllNativeSwitchesSync()
                            onRefresh()
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(10))
                }
            }

            // Layer 25 Menu Bar Items Section Editor
            FlagshipSectionCard(
                title: t("shelf.ice.editor_title"),
                icon: "square.stack.3d.down.right",
                tint: FlagshipPalette.primary
            ) {
                StatusPill(
                    label: L10n.tf("shelf.ice.overflow_count", lang: lang, analysis.overflowCount),
                    tone: analysis.overflowCount > 0 ? .warn : .ok
                )
            } content: {
                if analysis.items.isEmpty {
                    FlagshipEmptyState(
                        icon: "menubar.rectangle",
                        title: t("shelf.ice.empty_title"),
                        subtitle: t("shelf.ice.empty_sub")
                    )
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Glyph("hand.draw", 13)
                                .foregroundStyle(FlagshipPalette.cyan)
                            Text(t("shelf.ice.cmd_drag_hint"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(M.over, in: M.shape(10))

                        ForEach(analysis.items) { entry in
                            let labelText = entry.ownerName.isEmpty
                                ? t(entry.isSystemHost ? "shelf.ice.owner_system" : "shelf.ice.owner_unknown")
                                : entry.ownerName
                            let posLabel: String = {
                                switch entry.barrierPosition {
                                case .leftOfBarrier: return t("shelf.ice.pos_left")
                                case .rightOfBarrier: return t("shelf.ice.pos_right")
                                case .unknown: return t("shelf.ice.pos_unknown")
                                }
                            }()
                            HStack(spacing: 10) {
                                if entry.isOwnerKnown && !entry.isSystemHost && !entry.bundleID.isEmpty {
                                    AppGlyph(bundle: entry.bundleID, size: 20)
                                } else {
                                    Glyph(entry.isSystemHost ? "slider.horizontal.3" : "menubar.rectangle", 15)
                                        .foregroundStyle(M.sub)
                                        .frame(width: 20, height: 20)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(labelText)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        if entry.isSystemHost {
                                            StatusPill(label: t("shelf.ice.owner_system"), tone: .neutral)
                                        } else if !entry.isOwnerKnown {
                                            StatusPill(label: t("shelf.ice.owner_unknown"), tone: .neutral)
                                        }
                                        if entry.isHiddenBehindNotch {
                                            StatusPill(label: t("shelf.ice.behind_notch"), tone: .warn)
                                        }
                                    }
                                    Text(verbatim: "x:\(Int(entry.x)) · \(Int(entry.width))pt")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.sub)
                                }
                                Spacer(minLength: 6)
                                StatusPill(
                                    label: posLabel,
                                    tone: entry.barrierPosition == .leftOfBarrier ? .warn : (entry.barrierPosition == .rightOfBarrier ? .ok : .neutral)
                                )
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showNativeSwitchConsentSheet) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Glyph("switch.2", 18)
                        .foregroundStyle(FlagshipPalette.primary)
                    Text(t("shelf.ice.native_title"))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                }

                Text(t("shelf.ice.native_consent_body"))
                    .font(M.Fonts.body)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.over, in: M.shape(10))

                HStack(spacing: 10) {
                    Spacer()
                    Action("xmark", t("shelf.multi.cancel"), kind: .soft) {
                        showNativeSwitchConsentSheet = false
                    }
                    Action("checkmark.shield", t("shelf.ice.native_consent_confirm"), kind: .primary) {
                        showNativeSwitchConsentSheet = false
                        let granted = MenuBarManagerBroker.shared.requestNativeSwitchFolderAccess()
                        if granted {
                            MenuBarManagerBroker.shared.setNativeSwitchEnabled(true)
                        }
                        onRefresh()
                    }
                }
            }
            .padding(20)
            .frame(width: 440)
            .background(M.ground)
        }
    }
}
