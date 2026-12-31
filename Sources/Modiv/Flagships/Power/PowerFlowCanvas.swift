import ModivBrokers
import ModivCore
import SwiftUI

/// AlDente Pro급 실시간 어댑터 -> 시스템 / 배터리 Power Flow 60fps 애니메이션 캔버스.
/// 보더리스·무녹색 고대비(FlagshipPalette) 규율 및 메모리 절약 모드(savingMemory) 프레임 조절을 준수한다.
struct PowerFlowCanvas: View {
    let snapshot: PowerSnapshot
    let lang: ResolvedLanguage
    @Environment(\.savingMemory) private var savingMemory

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        let flow = snapshot.powerFlow
        let interval: TimeInterval = savingMemory ? 0.5 : (1.0 / 60.0)

        TimelineView(.animation(minimumInterval: interval)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate

            GeometryReader { geo in
                let w = max(280, geo.size.width)
                let h = max(176, geo.size.height)

                ZStack {
                    Canvas { ctx, size in
                        let leftAnchor = CGPoint(x: size.width * 0.23, y: size.height * 0.50)
                        let topRightAnchor = CGPoint(x: size.width * 0.77, y: size.height * 0.27)
                        let bottomRightAnchor = CGPoint(x: size.width * 0.77, y: size.height * 0.73)

                        // Conduit 1: Adapter -> System
                        drawFlowConduit(
                            ctx: &ctx,
                            from: leftAnchor,
                            to: topRightAnchor,
                            active: flow.isAdapterPoweringSystem,
                            watts: flow.systemLoadWatts,
                            color: FlagshipPalette.primary,
                            time: t,
                            bendSign: -1
                        )

                        // Conduit 2: Adapter -> Battery (Charging) or Sailing Standby
                        let isGuardHolding = snapshot.chargeGuard.isHardwareLimitingActive
                            && snapshot.chargeGuard.shouldInhibitCharging
                            && snapshot.isPluggedIn
                        drawFlowConduit(
                            ctx: &ctx,
                            from: leftAnchor,
                            to: bottomRightAnchor,
                            active: flow.isBatteryCharging && !isGuardHolding,
                            watts: max(0, flow.batteryNetWatts),
                            color: isGuardHolding ? FlagshipPalette.indigo : FlagshipPalette.secondary,
                            time: t,
                            bendSign: 1
                        )

                        // Conduit 3: Battery -> System (Discharging)
                        drawFlowConduit(
                            ctx: &ctx,
                            from: bottomRightAnchor,
                            to: topRightAnchor,
                            active: flow.isBatteryDischarging,
                            watts: abs(min(0, flow.batteryNetWatts)),
                            color: FlagshipPalette.amber,
                            time: t,
                            bendSign: 0
                        )
                    }

                    // 3 Borderless Hardware Node Cards Positioned Over Canvas Endpoints
                    adapterNode
                        .position(x: w * 0.17, y: h * 0.50)

                    systemNode
                        .position(x: w * 0.83, y: h * 0.27)

                    batteryNode
                        .position(x: w * 0.83, y: h * 0.73)

                    // Center Flow Summary Badge
                    centerFlowPill
                        .position(x: w * 0.50, y: h * 0.50)
                }
            }
        }
        .frame(height: 196)
    }

    // MARK: - Animated Conduit & Particle Renderer

    private func drawFlowConduit(
        ctx: inout GraphicsContext,
        from: CGPoint,
        to: CGPoint,
        active: Bool,
        watts: Double,
        color: Color,
        time: TimeInterval,
        bendSign: CGFloat
    ) {
        let ctrl: CGPoint
        if bendSign == 0 {
            ctrl = CGPoint(x: from.x - 28, y: (from.y + to.y) * 0.5)
        } else {
            let midX = (from.x + to.x) * 0.5
            let midY = (from.y + to.y) * 0.5 + bendSign * 16
            ctrl = CGPoint(x: midX, y: midY)
        }

        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: ctrl)

        ctx.stroke(
            path,
            with: .color(active ? color.opacity(0.28) : Color.primary.opacity(0.08)),
            style: StrokeStyle(lineWidth: active ? 4.5 : 2.2, lineCap: .round)
        )

        guard active else { return }

        // Velocity scales smoothly with real wattage
        let speed = min(1.35, max(0.28, 0.25 + watts / 35.0))
        let particleCount = 4
        for idx in 0..<particleCount {
            let rawPhase = (time * speed + Double(idx) / Double(particleCount))
            let p = rawPhase - floor(rawPhase)
            let pt = quadBezierPoint(p0: from, p1: ctrl, p2: to, t: CGFloat(p))

            let glowRect = CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)
            ctx.fill(Path(ellipseIn: glowRect), with: .color(color.opacity(0.26)))

            let coreRect = CGRect(x: pt.x - 3.2, y: pt.y - 3.2, width: 6.4, height: 6.4)
            ctx.fill(Path(ellipseIn: coreRect), with: .color(color))
        }
    }

    private func quadBezierPoint(p0: CGPoint, p1: CGPoint, p2: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1.0 - t
        let x = (u * u * p0.x) + (2.0 * u * t * p1.x) + (t * t * p2.x)
        let y = (u * u * p0.y) + (2.0 * u * t * p1.y) + (t * t * p2.y)
        return CGPoint(x: x, y: y)
    }

    // MARK: - Hardware Nodes

    private var adapterNode: some View {
        let active = snapshot.isPluggedIn
        return VStack(spacing: 4) {
            Glyph(active ? "powerplug.fill" : "powerplug", 16)
                .foregroundStyle(active ? FlagshipPalette.primary : M.quiet)
                .frame(width: 34, height: 34)
                .background((active ? FlagshipPalette.primary : M.quiet).opacity(0.14), in: M.shape(10))

            Text(t("power.flow.adapter"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)

            Text(active ? String(format: "%.1f W", snapshot.powerFlow.adapterInputWatts) : t("power.flow.unplugged"))
                .font(M.Fonts.small.monospacedDigit())
                .fontWeight(.bold)
                .foregroundStyle(active ? M.ink : M.quiet)

            if active && snapshot.adapterWatts > 0 {
                Text("\(snapshot.adapterWatts)W Max")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(M.quiet)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 112)
        .background(M.over, in: M.shape(14))
    }

    private var systemNode: some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Glyph("laptopcomputer", 13).foregroundStyle(FlagshipPalette.primary)
                Text(t("power.flow.system_load"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }
            Text(String(format: "%.1f W", snapshot.powerFlow.systemLoadWatts))
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(M.ink)
            Text(snapshot.isLowPowerModeEnabled ? t("power.flow.low_power") : t("power.flow.normal_perf"))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(snapshot.isLowPowerModeEnabled ? FlagshipPalette.amber : M.quiet)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 122)
        .background(M.over, in: M.shape(14))
    }

    private var batteryNode: some View {
        let netW = snapshot.powerFlow.batteryNetWatts
        let tint: Color = {
            if snapshot.chargeGuard.shouldInhibitCharging && !snapshot.chargeGuard.isHardwareLimitingActive {
                return snapshot.chargeGuard.controlStatus == .failed ? M.danger : FlagshipPalette.amber
            }
            switch snapshot.chargeGuard.mode {
            case .heatPaused: return M.danger
            case .sailing, .limiting: return FlagshipPalette.indigo
            case .topUp: return FlagshipPalette.primary
            case .discharging: return FlagshipPalette.amber
            case .normal: return FlagshipPalette.secondary
            }
        }()

        let tempLabel = snapshot.chargeGuard.temperatureSensorAvailable
            ? String(format: "%.1f°C", snapshot.temperatureC)
            : "--"

        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                Glyph(snapshot.isCharging ? "battery.100percent.bolt" : "battery.75percent", 13)
                    .foregroundStyle(tint)
                Text("\(snapshot.percentage)%")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(M.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(M.card)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(5, geo.size.width * min(1, Double(snapshot.percentage) / 100.0)))
                }
            }
            .frame(height: 5)

            Text(String(format: "%+.1f W · %@", netW, tempLabel))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 122)
        .background(M.over, in: M.shape(14))
    }

    private var centerFlowPill: some View {
        let guardEval = snapshot.chargeGuard
        let label: String
        let tone: StatusPill.Tone
        if !guardEval.isHardwareLimitingActive && guardEval.controlStatus != .ready && snapshot.isPluggedIn {
            switch guardEval.controlStatus {
            case .unsupported:
                label = t("power.flow.monitor_only")
                tone = .neutral
            case .privilegeRequired:
                label = t("power.guard.status.privilege_required")
                tone = .warn
            case .failed:
                label = t("power.guard.status.failed")
                tone = .danger
            case .ready, .applied:
                label = snapshot.isCharging ? t("power.flow.charging") : t("power.flow.ac_direct")
                tone = .ok
            }
        } else {
            switch guardEval.mode {
            case .heatPaused:
                label = t("power.flow.heat_pause")
                tone = .danger
            case .sailing:
                label = t("power.flow.sailing")
                tone = .accent
            case .limiting:
                label = t("power.flow.limit_hold")
                tone = .accent
            case .topUp:
                label = t("power.flow.top_up")
                tone = .ok
            case .discharging:
                label = t("power.flow.on_battery")
                tone = .warn
            case .normal:
                label = snapshot.isCharging ? t("power.flow.charging") : t("power.flow.ac_direct")
                tone = .ok
            }
        }
        return StatusPill(label: label, tone: tone)
    }
}

/// 60샘플 전력(W) 및 배터리 온도(°C) 경량 캔버스 스파크라인.
struct PowerTrendMiniCanvas: View {
    let values: [Double]
    let color: Color
    let minFloor: Double
    let unit: String

    var body: some View {
        Canvas { ctx, size in
            let ptsRaw = values.count >= 2 ? values : [minFloor, minFloor]
            let ceiling = max(minFloor + 1.0, (ptsRaw.max() ?? minFloor) * 1.15)
            let floorVal = min(minFloor, ptsRaw.min() ?? 0)
            let span = max(0.5, ceiling - floorVal)
            let stepX = size.width / CGFloat(max(1, ptsRaw.count - 1))

            let pts: [CGPoint] = ptsRaw.enumerated().map { idx, val in
                let norm = min(1.0, max(0.0, (val - floorVal) / span))
                return CGPoint(x: CGFloat(idx) * stepX, y: 6 + (size.height - 12) * (1.0 - norm))
            }

            var line = Path()
            line.move(to: pts[0])
            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let cur = pts[i]
                let midX = (prev.x + cur.x) * 0.5
                line.addCurve(to: cur, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: cur.y))
            }

            var area = line
            area.addLine(to: CGPoint(x: pts.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: pts[0].x, y: size.height))
            area.closeSubpath()

            ctx.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.24), color.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
    }
}
