import SwiftUI

struct PopoverView: View {
    @ObservedObject var engine: SyncEngine
    @State private var showTuning: Bool = true

    var body: some View {
        VStack(spacing: 12) {
            headerSection
            brightnessCard
            if engine.manualOverrideActive {
                manualOverrideBanner
            }
            tuningSection
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 344)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 32, height: 32)
                Image(systemName: headerIconName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("LumaSync")
                    .font(.system(size: 14, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Toggle("", isOn: $engine.syncEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help(engine.syncEnabled ? "Auto-sync is on" : "Auto-sync is paused")
        }
    }

    // MARK: - Live Brightness Card

    private var brightnessCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                // Built-in readout
                VStack(alignment: .leading, spacing: 2) {
                    Label("MacBook", systemImage: "laptopcomputer")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(engine.builtInPercent.map { "\($0)%" } ?? "Lid Closed")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: engine.syncEnabled && !engine.manualOverrideActive ? "arrow.right" : "pause")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)

                // External monitor readout
                VStack(alignment: .trailing, spacing: 2) {
                    Label(engine.monitorName, systemImage: "display")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(engine.connectionState.isConnected ? "\(engine.externalPercent)%" : "--")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(engine.connectionState.isConnected ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            // Direct external hardware brightness slider
            HStack(spacing: 8) {
                Image(systemName: "sun.min")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Slider(
                    value: Binding(
                        get: { Double(engine.externalBrightness) },
                        set: { newVal in
                            engine.setManualExternalBrightness(Int(newVal.rounded()), isDragging: true)
                        }
                    ),
                    in: 0...Double(max(engine.externalMax, 1)),
                    onEditingChanged: { editing in
                        if !editing {
                            engine.endManualSliderDrag()
                        }
                    }
                )
                .disabled(!engine.connectionState.isConnected)

                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if case .disconnected(let msg) = engine.connectionState {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 11))
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") {
                        engine.reconnect()
                    }
                    .controlSize(.mini)
                }
                .padding(.top, 2)
            } else if let note = engine.statusNote {
                HStack(spacing: 6) {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Manual Override Banner

    private var manualOverrideBanner: some View {
        HStack(spacing: 6) {
            Text("Manual override")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Save as Offset") {
                engine.matchCurrentBrightness()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button("Resume") {
                engine.resumeSync()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.10))
        )
    }

    // MARK: - Tunable Curve & Data Section

    private var tuningSection: some View {
        VStack(spacing: 9) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showTuning.toggle()
                }
            } label: {
                HStack {
                    Label("Tune Brightness Curve", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: showTuning ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showTuning {
                VStack(spacing: 9) {
                    BrightnessCurveGraph(
                        mapping: engine.mapping,
                        builtInBrightness: engine.builtInBrightness,
                        actualExternalPercent: Double(engine.externalPercent)
                    )
                    .frame(height: 86)

                    // Offset slider
                    tuningRow(
                        title: "Offset",
                        valueText: offsetString(engine.mapping.offset)
                    ) {
                        Slider(value: $engine.mapping.offset, in: -40...40, step: 1)
                    }

                    // Curve (Gamma) slider
                    tuningRow(
                        title: "Curve",
                        valueText: String(format: "%.2f", engine.mapping.gamma)
                    ) {
                        Slider(value: $engine.mapping.gamma, in: 0.5...2.0, step: 0.05)
                    }

                    // Min / Max bounds
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Min")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(engine.mapping.minBrightness))%")
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                            }
                            Slider(
                                value: Binding(
                                    get: { engine.mapping.minBrightness },
                                    set: { val in
                                        engine.mapping.minBrightness = min(val, engine.mapping.maxBrightness - 5)
                                    }
                                ),
                                in: 0...90,
                                step: 1
                            )
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Max")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(engine.mapping.maxBrightness))%")
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                            }
                            Slider(
                                value: Binding(
                                    get: { engine.mapping.maxBrightness },
                                    set: { val in
                                        engine.mapping.maxBrightness = max(val, engine.mapping.minBrightness + 5)
                                    }
                                ),
                                in: 10...100,
                                step: 1
                            )
                        }
                    }

                    // Presets & Match Current
                    HStack(spacing: 6) {
                        Button("Match Now") {
                            engine.matchCurrentBrightness()
                        }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                        .disabled(engine.builtInBrightness == nil || !engine.connectionState.isConnected)
                        .help("Shift curve offset so the external monitor keeps its current brightness at this Mac brightness")

                        Spacer()

                        Button("1:1") {
                            engine.applyPreset(.linear, name: "1:1 Linear")
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)

                        Button("Balanced") {
                            engine.applyPreset(.balanced, name: "Balanced")
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)

                        Button("Night") {
                            engine.applyPreset(.softNight, name: "Soft Night")
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 2)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )
            }
        }
    }

    private func tuningRow<Content: View>(
        title: String,
        valueText: String,
        @ViewBuilder slider: () -> Content
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)
            slider()
            Text(valueText)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .frame(width: 38, alignment: .trailing)
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Smooth", isOn: $engine.smoothTransitions)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Toggle("Menu %", isOn: $engine.showPercentInMenuBar)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Toggle("At Login", isOn: $engine.launchAtLogin)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer()
            }

            HStack {
                Button {
                    engine.reconnect()
                } label: {
                    Label("Reconnect", systemImage: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text("Quit LumaSync")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Helpers

    private var accentColor: Color {
        switch engine.connectionState {
        case .connected:
            return engine.syncEnabled && !engine.manualOverrideActive ? .accentColor : .secondary
        case .connecting:
            return .orange
        case .disconnected:
            return .orange
        }
    }

    private var headerIconName: String {
        switch engine.connectionState {
        case .connected:
            return engine.syncEnabled && !engine.manualOverrideActive ? "sun.max.fill" : "sun.max"
        case .connecting:
            return "sun.dust"
        case .disconnected:
            return "exclamationmark.triangle"
        }
    }

    private var statusDotColor: Color {
        switch engine.connectionState {
        case .connected:
            return engine.syncEnabled ? (engine.manualOverrideActive ? .yellow : .green) : .gray
        case .connecting:
            return .orange
        case .disconnected:
            return .red
        }
    }

    private var statusSubtitle: String {
        switch engine.connectionState {
        case .connecting:
            return "Detecting DDC/CI monitor..."
        case .disconnected:
            return "Monitor unavailable"
        case .connected:
            if !engine.syncEnabled {
                return "\(engine.monitorName) • Paused"
            }
            if engine.manualOverrideActive {
                return "\(engine.monitorName) • Manual"
            }
            return "\(engine.monitorName) • Auto-Sync"
        }
    }

    private func offsetString(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded > 0 ? "+\(rounded)%" : "\(rounded)%"
    }
}

// MARK: - Live Transfer Curve Preview Canvas

struct BrightnessCurveGraph: View {
    let mapping: BrightnessMapping
    let builtInBrightness: Double?
    let actualExternalPercent: Double

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Canvas { ctx, size in
                let padLeft: CGFloat = 24
                let padBottom: CGFloat = 14
                let padTop: CGFloat = 6
                let padRight: CGFloat = 8

                let plotRect = CGRect(
                    x: padLeft,
                    y: padTop,
                    width: max(1, size.width - padLeft - padRight),
                    height: max(1, size.height - padTop - padBottom)
                )

                func point(x: Double, yPercent: Double) -> CGPoint {
                    CGPoint(
                        x: plotRect.minX + CGFloat(x) * plotRect.width,
                        y: plotRect.maxY - CGFloat(yPercent / 100.0) * plotRect.height
                    )
                }

                // Grid lines (25%, 50%, 75%)
                for frac in [0.25, 0.5, 0.75] {
                    let y = plotRect.maxY - CGFloat(frac) * plotRect.height
                    var hLine = Path()
                    hLine.move(to: CGPoint(x: plotRect.minX, y: y))
                    hLine.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    ctx.stroke(hLine, with: .color(.primary.opacity(0.08)), lineWidth: 0.75)

                    let x = plotRect.minX + CGFloat(frac) * plotRect.width
                    var vLine = Path()
                    vLine.move(to: CGPoint(x: x, y: plotRect.minY))
                    vLine.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                    ctx.stroke(vLine, with: .color(.primary.opacity(0.08)), lineWidth: 0.75)
                }

                // Plot border
                ctx.stroke(
                    Path(roundedRect: plotRect, cornerRadius: 3),
                    with: .color(.primary.opacity(0.14)),
                    lineWidth: 0.8
                )

                // Shaded excluded regions outside [minBrightness, maxBrightness]
                let minY = point(x: 0, yPercent: mapping.minBrightness).y
                let maxY = point(x: 0, yPercent: mapping.maxBrightness).y
                if mapping.minBrightness > 0 {
                    let lowBand = CGRect(x: plotRect.minX, y: minY, width: plotRect.width, height: plotRect.maxY - minY)
                    ctx.fill(Path(lowBand), with: .color(.primary.opacity(0.05)))
                }
                if mapping.maxBrightness < 100 {
                    let highBand = CGRect(x: plotRect.minX, y: plotRect.minY, width: plotRect.width, height: maxY - plotRect.minY)
                    ctx.fill(Path(highBand), with: .color(.primary.opacity(0.05)))
                }

                // 1:1 diagonal reference
                var diag = Path()
                diag.move(to: point(x: 0, yPercent: 0))
                diag.addLine(to: point(x: 1, yPercent: 100))
                ctx.stroke(
                    diag,
                    with: .color(.secondary.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )

                // Active transfer curve
                var curve = Path()
                let steps = 50
                for i in 0...steps {
                    let x = Double(i) / Double(steps)
                    let y = mapping.evaluatePercent(forBuiltIn: x)
                    let pt = point(x: x, yPercent: y)
                    if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                }
                ctx.stroke(
                    curve,
                    with: .color(.accentColor),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )

                // Current operating point marker
                if let mac = builtInBrightness {
                    let mappedY = mapping.evaluatePercent(forBuiltIn: mac)
                    let mappedPt = point(x: mac, yPercent: mappedY)

                    // Crosshair lines
                    var cross = Path()
                    cross.move(to: CGPoint(x: mappedPt.x, y: plotRect.maxY))
                    cross.addLine(to: mappedPt)
                    cross.move(to: CGPoint(x: plotRect.minX, y: mappedPt.y))
                    cross.addLine(to: mappedPt)
                    ctx.stroke(
                        cross,
                        with: .color(.accentColor.opacity(0.35)),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                    )

                    // Outer glow & dot
                    let glowRect = CGRect(x: mappedPt.x - 6, y: mappedPt.y - 6, width: 12, height: 12)
                    ctx.fill(Path(ellipseIn: glowRect), with: .color(.accentColor.opacity(0.25)))
                    let dotRect = CGRect(x: mappedPt.x - 3.5, y: mappedPt.y - 3.5, width: 7, height: 7)
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(.accentColor))

                    // If actual external differs (manual override), show hollow ring
                    if abs(actualExternalPercent - mappedY) >= 2.0 {
                        let actualPt = point(x: mac, yPercent: actualExternalPercent)
                        let ringRect = CGRect(x: actualPt.x - 3.5, y: actualPt.y - 3.5, width: 7, height: 7)
                        ctx.stroke(Path(ellipseIn: ringRect), with: .color(.orange), lineWidth: 1.5)
                    }
                }

                // Axis labels
                let labelFont = Font.system(size: 8.5, weight: .medium)
                ctx.draw(Text("100").font(labelFont).foregroundStyle(.secondary), at: CGPoint(x: 11, y: plotRect.minY + 4))
                ctx.draw(Text("0").font(labelFont).foregroundStyle(.secondary), at: CGPoint(x: 15, y: plotRect.maxY - 3))
                ctx.draw(Text("Mac % →").font(labelFont).foregroundStyle(.secondary), at: CGPoint(x: plotRect.midX, y: size.height - 6))
            }
        }
    }
}
