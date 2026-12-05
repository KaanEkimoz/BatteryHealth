import SwiftUI
import BatteryKit

// Control Center–style panel: grouped modules on the menu bar material,
// one hero number, direct-manipulation limit slider, round quick toggles.

enum Metrics {
    static let width: CGFloat = 316
    static let module: CGFloat = 14     // module corner radius
    static let gap: CGFloat = 10
}

/// Critically damped by default: nothing here was flicked, so nothing bounces.
let calm = Animation.spring(response: 0.35, dampingFraction: 1)

struct PanelView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PanelLayout.hiddenKey) private var hiddenRaw = ""
    @AppStorage(PanelLayout.orderKey) private var orderRaw = ""
    @State var page: Page = .main
    @AppStorage(PanelLayout.legacyOrderKey) private var legacyOrderRaw = ""
    @AppStorage(PanelLayout.wideKey) private var wideRaw = ""
    @State private var hoveredCard: PanelItem?
    @GestureState private var drag: CardDrag? = nil
    @State private var measuredHeights: [PanelItem: CGFloat] = [:]

    enum Page { case main, settings }

    private var layout: PanelLayout { PanelLayout(hiddenRaw: hiddenRaw, orderRaw: orderRaw, legacyOrderRaw: legacyOrderRaw, wideRaw: wideRaw) }
    private var motion: Animation { reduceMotion ? .easeInOut(duration: 0.15) : calm }

    private func shows(_ item: PanelItem) -> Bool { !layout.isHidden(item) }

    private func setHidden(_ item: PanelItem, _ hide: Bool) {
        var l = layout
        l.setHidden(item, hide)
        withAnimation(motion) { hiddenRaw = l.hiddenRaw }
    }

    private func toggleCardWidth(_ item: PanelItem) {
        var updated = layout
        updated.setWide(item, !updated.isWide(item))
        withAnimation(motion) { wideRaw = updated.wideRaw }
    }

    private func move(_ item: PanelItem, to target: PanelItem) {
        var l = layout
        l.move(item, to: target)
        withAnimation(motion) { orderRaw = l.orderRaw }
    }

    private func showPendingSettings() {
        guard model.pendingSettings else { return }
        model.pendingSettings = false
        page = .settings
    }

    var body: some View {
        ZStack(alignment: .top) {
            switch page {
            case .main:
                PanelScroll { mainPage }
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            case .settings:
                PanelScroll {
                    SettingsView(model: model, onBack: { withAnimation(motion) { page = .main } })
                }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(width: Metrics.width)
        .clipped()
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : calm, value: model.config)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : calm, value: model.battery?.percent)
        .onAppear {
            model.panelVisible = true
            showPendingSettings()
        }
        .onChange(of: model.pendingSettings) { _ in showPendingSettings() }
        .onDisappear { model.panelVisible = false }
    }

    private var mainPage: some View {
        VStack(spacing: Metrics.gap) {
            hero
            if !model.installed {
                InstallModule(busy: model.busy, title: L("Set up charge limiting"),
                              detail: L("Battery Health adds a small background service that writes your limit to the battery firmware, so it keeps working while the Mac sleeps or this app is closed. You’ll be asked for your password once."),
                              button: L("Set Up…")) { model.installDaemon() }
            } else if model.daemon == nil {
                InstallModule(busy: model.busy, title: L("Charge control isn’t responding"),
                              detail: model.daemonError ?? L("The background service didn’t answer."),
                              button: L("Repair…")) { model.installDaemon() }
            } else {
                if model.needsDaemonUpdate {
                    InstallModule(busy: model.busy, title: L("Update charge control"),
                                  detail: L("This version of Battery Health comes with a new background service. Update it so charging works as described. You’ll be asked for your password once."),
                                  button: L("Update…")) { model.installDaemon() }
                }
                if let l = model.macOSLimit, model.config.limitEnabled, !model.macOSManaged { macOSLimitWarning(l) }
                if model.macOSManaged { managedLimitModule } else { limitModule }
            }
            if model.battery != nil || (model.installed && model.daemon != nil) {
                cards
            } else if PanelItem.stats.contains(where: shows) {
                Module { Text(L("No battery found")).foregroundStyle(.secondary) }
            }
            if let msg = model.message { messageRow(msg) }
            footer
        }
    }

    // MARK: Hero

    private var hero: some View {
        let b = model.battery
        return HStack(spacing: 14) {
            BatteryGlyph(level: b?.percent ?? 0,
                         limit: model.daemon != nil ? model.effectiveLimit : nil,
                         tint: tint)
                .frame(width: 58, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(pct(b?.percent ?? 0))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .tracking(-0.6)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(headline)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                Text(powerLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }

    private var tint: Color {
        guard let b = model.battery else { return .secondary }
        if model.daemon?.heatHold == true { return .orange }
        if b.percent <= 20 && !b.externalConnected { return .red }
        return b.externalConnected ? .green : Color.primary.opacity(0.55)
    }

    /// Built here rather than taken from the daemon's English state text, so
    /// it follows the app's language.
    private var headline: String {
        guard let d = model.daemon else {
            return model.installed ? L("Charge control not responding") : L("Charge limit not set up")
        }
        guard let b = model.battery else { return L("No battery") }
        let c = d.config
        let limit = pct(c.upperLimit)
        if d.backend == .unsupported { return L("Not supported on this Mac") }
        if d.backend == .macOSManaged {
            guard let l = d.managedLimit else { return L("No limit – macOS charges normally") }
            if c.dischargeToLimit { return L("Discharging to \(pct(l))") }
            if !b.externalConnected { return L("Limit \(pct(l)) armed") }
            if b.isCharging { return L("Charging to \(pct(l))") }
            if b.percent > l { return L("Settling to \(pct(l))") }
            if b.percent >= l - 1 { return L("Holding at \(pct(l))") }
            return L("Waiting to charge")
        }
        if !c.limitEnabled || c.upperLimit >= 100 { return L("No limit – macOS charges normally") }
        if c.topUpToFull { return b.percent >= 100 ? L("Topped up to \(pct(100))") : L("Topping up to \(pct(100))") }
        if c.dischargeToLimit { return L("Discharging to \(limit)") }
        if d.heatHold { return L("Paused: battery is \(String(format: "%.0f°", b.temperatureC))") }
        if !b.externalConnected { return L("Limit \(limit) armed") }
        if b.isCharging { return L("Charging to \(limit)") }
        if b.percent > c.upperLimit { return L("Settling to \(limit)") }
        if b.percent >= (c.holdsAtLimit ? c.upperLimit - 1 : c.lowerLimit) { return L("Holding at \(limit)") }
        return L("Waiting to charge")
    }

    private var powerLine: String {
        guard let b = model.battery else { return L("No battery") }
        var parts = [b.externalConnected ? (b.isCharging ? L("Charging") : L("Power adapter")) : L("Battery")]
        if abs(b.powerW) >= 0.5 { parts.append(String(format: "%.1f W", abs(b.powerW))) }
        if let w = b.adapterWatts, b.externalConnected { parts.append(L("\(w) W charger")) }
        if !b.externalConnected, let m = b.timeRemainingMinutes { parts.append(L("\(shortDuration(minutes: m)) left")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Limit

    private var limitModule: some View {
        Module {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Charge Limit")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if model.config.limitEnabled {
                        Text(pct(model.config.upperLimit))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    Toggle("", isOn: binding(\.limitEnabled))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                LimitSlider(value: Binding(get: { model.config.upperLimit },
                                           set: { v in model.update { $0.upperLimit = v } }),
                            current: model.battery?.percent ?? 0,
                            enabled: model.config.limitEnabled)
                    .frame(height: 30)
                HStack(spacing: 4) {
                    Text(!model.config.limitEnabled ? L("macOS charges normally")
                         : model.config.holdsAtLimit ? L("Holds at \(pct(model.config.upperLimit)) on the charger")
                         : L("Stops at \(pct(model.config.upperLimit)), resumes below \(pct(model.config.lowerLimit))"))
                        .contentTransition(.numericText())
                    Spacer()
                    if model.config.limitEnabled {
                        Menu {
                            Picker(L("Resume charging"), selection: binding(\.restartGap)) {
                                Text(L("Hold at limit")).tag(1)
                                Text(L("\(pct(3)) below limit")).tag(3)
                                Text(L("\(pct(5)) below limit")).tag(5)
                                Text(L("\(pct(10)) below limit")).tag(10)
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Text(model.config.holdsAtLimit ? L("Hold") : "−" + pct(model.config.restartGap))
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                if let e = model.daemon?.lastError {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(3)
                }
            }
        }
    }

    /// macOS 27 locks the firmware keys, so the limit is macOS's own setting.
    private var managedLimitModule: some View {
        Module {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("Charge Limit")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(model.daemon?.managedLimit.map(pct) ?? L("Off"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(model.daemon?.managedLimit == nil
                     ? L("Turn on Charge Limit in System Settings so charging stops before the battery is full.")
                     : L("Set in System Settings. On this macOS version, only macOS can change the limit."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Open Battery Settings")) { model.openBatterySettings() }
                    .controlSize(.small)
                if let e = model.daemon?.lastError {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(3)
                }
            }
        }
    }

    // MARK: Quick actions

    @ViewBuilder
    private func quickAction(_ item: PanelItem) -> some View {
        let b = model.battery
        let onAC = b?.externalConnected == true
        let limit = model.effectiveLimit
        Module {
            switch item {
            case .topUp:
                QuickToggle(symbol: "bolt.fill", title: L("Top Up"), subtitle: onAC ? L("to \(pct(100)) once") : L("plug in first"),
                            isOn: model.config.topUpToFull, tint: .green,
                            enabled: onAC && limit != nil) {
                    model.update { $0.topUpToFull.toggle(); if $0.topUpToFull { $0.dischargeToLimit = false } }
                }
            case .discharge:
                QuickToggle(symbol: "arrow.down.right", title: L("Discharge"),
                            subtitle: !onAC ? L("plug in first") : limit.map { L("to \(pct($0))") } ?? L("no limit set"),
                            isOn: model.config.dischargeToLimit, tint: .blue,
                            enabled: onAC && limit != nil && (b?.percent ?? 0) > (limit ?? 100) && model.daemon?.adapterKey != nil) {
                    model.update { $0.dischargeToLimit.toggle(); if $0.dischargeToLimit { $0.topUpToFull = false } }
                }
            case .heatGuard:
                QuickToggle(symbol: "thermometer.medium", title: L("Heat Guard"),
                            subtitle: model.daemon?.heatHold == true ? L("pausing now") : L("above \(Int(model.config.heatLimitC))°C"),
                            isOn: model.config.heatProtection, tint: .orange, enabled: true) {
                    model.update { $0.heatProtection.toggle() }
                }
            default:
                EmptyView()
            }
        }
    }

    // MARK: Health

    private func uptimeDetail(_ up: Uptime) -> String {
        if up.hours >= RestartReminder.thresholdHours { return L("Restart recommended") }
        let f = DateFormatter()
        f.locale = appLocale
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(up.bootDate) ? "jmm" : "EEEjmm")
        return L("since \(f.string(from: up.bootDate))")
    }

    private static func duration(_ minutes: Int) -> String {
        shortDuration(minutes: minutes)
    }

    /// On battery: macOS's estimate. Charging: time to the limit (or 100%),
    /// from the charge still missing and the current flowing in.
    private func timeLeft(_ b: BatterySnapshot) -> (value: String, detail: String) {
        if !b.externalConnected {
            guard let m = b.timeRemainingMinutes else { return ("—", L("Calculating…")) }
            return (Self.duration(m), L("on battery"))
        }
        let target = model.config.limitEnabled && !model.config.topUpToFull ? model.config.upperLimit : 100
        if b.isCharging, b.amperageA > 0.05, b.percent < target {
            let missingmAh = Double(target - b.percent) / 100 * Double(max(b.nominalCapacity, b.rawMaxCapacity))
            let minutes = Int((missingmAh / (b.amperageA * 1000) * 60).rounded(.up))
            return (Self.duration(max(1, minutes)), L("to \(pct(target))"))
        }
        if b.isCharging { return ("—", L("Calculating…")) }
        return b.percent >= target - 1 ? (L("Held"), L("at \(pct(target)) on power")) : ("—", L("on power adapter"))
    }

    private struct StatItem: Identifiable {
        let item: PanelItem
        let value: String
        let detail: String
        var id: PanelItem { item }
    }

    private func statItems(_ b: BatterySnapshot) -> [StatItem] {
        let macOS = model.macOSHealth
        var all = [
            StatItem(item: .health, value: macOS?.maximumCapacityPercent.map(pct) ?? "—",
                     detail: macOS?.condition.map { $0 == "Good" ? L("Good") : $0 } ?? L("System Settings")),
            StatItem(item: .capacity, value: "\(b.rawMaxCapacity) mAh",
                     detail: L("\(pct1(b.healthPercent)) of \(String(b.designCapacity))")),
            StatItem(item: .cycles, value: "\(b.cycleCount)", detail: L("of 1000 rated")),
            StatItem(item: .temperature, value: String(format: "%.1f°", b.temperatureC),
                     detail: b.temperatureC >= 35 ? L("Warm") : L("Normal")),
        ]
        if let up = model.uptime {
            all.append(StatItem(item: .uptime, value: up.shortText, detail: uptimeDetail(up)))
        }
        let t = timeLeft(b)
        all.append(StatItem(item: .timeLeft, value: t.value, detail: t.detail))
        return all
    }

    private struct CardDrag {
        let item: PanelItem
        let translation: CGSize
        let location: CGPoint
    }

    private struct CardSlot {
        let item: PanelItem
        let frame: CGRect
    }

    private func cardSlots(_ items: [PanelItem]) -> [CardSlot] {
        let width = Metrics.width - 24
        let half = (width - Metrics.gap) / 2
        var slots: [CardSlot] = []
        var y: CGFloat = 0
        var leftHeight: CGFloat?
        for item in items {
            let wide = layout.isWide(item)
            let height = measuredHeights[item] ?? (item == .powerFlow ? 120 : PanelItem.actions.contains(item) ? 96 : 74)
            if wide, let left = leftHeight {
                y += left + Metrics.gap
                leftHeight = nil
            }
            let x = leftHeight == nil ? 0 : half + Metrics.gap
            slots.append(CardSlot(item: item, frame: CGRect(x: x, y: y, width: wide ? width : half, height: height)))
            if wide {
                y += height + Metrics.gap
            } else if let left = leftHeight {
                y += max(left, height) + Metrics.gap
                leftHeight = nil
            } else {
                leftHeight = height
            }
        }
        return slots
    }

    @ViewBuilder
    private var cards: some View {
        let battery = model.battery
        let stats = battery.map(statItems) ?? []
        let availableStats = Set(stats.map(\.item))
        let availableActions: [PanelItem] = model.installed && model.daemon != nil
            ? (model.macOSManaged ? [.discharge] : PanelItem.actions) : []
        let items = layout.order.filter { item in
            shows(item) && (availableStats.contains(item) || availableActions.contains(item)
                || (item == .powerFlow && battery != nil && model.installed && model.daemon != nil))
        }
        let slots = cardSlots(items)
        if !slots.isEmpty {
            ZStack(alignment: .topLeading) {
                ForEach(slots, id: \.item) { slot in
                    card(slot, slots: slots, stats: stats, battery: battery)
                }
            }
            .frame(width: Metrics.width - 24, height: slots.map(\.frame.maxY).max() ?? 0, alignment: .topLeading)
            .coordinateSpace(name: "panelCards")
            .onPreferenceChange(CardHeightKey.self) { measuredHeights = $0 }
        }
    }

    @ViewBuilder
    private func cardContent(_ item: PanelItem, stats: [StatItem], battery: BatterySnapshot?) -> some View {
        if item == .powerFlow, let battery {
            PowerFlowModule(battery: battery)
        } else if let stat = stats.first(where: { $0.item == item }) {
            Module { Stat(label: item.title, value: stat.value, detail: stat.detail) }
        } else {
            quickAction(item)
        }
    }

    private func card(_ slot: CardSlot, slots: [CardSlot], stats: [StatItem], battery: BatterySnapshot?) -> some View {
        let item = slot.item
        let translation = drag?.item == item ? drag?.translation ?? .zero : .zero
        let isDragged = drag?.item == item
        let index = slots.firstIndex { $0.item == item } ?? 0
        let isDropTarget = drag.map { $0.item != item && slot.frame.contains($0.location) } ?? false
        return cardContent(item, stats: stats, battery: battery)
            .frame(width: slot.frame.width)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: CardHeightKey.self, value: [item: geometry.size.height])
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.module))
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: Metrics.module)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .modifier(CardControls(item: item, isWide: layout.isWide(item), isDragging: drag != nil,
                                   hoveredCard: $hoveredCard, resize: { toggleCardWidth(item) },
                                   remove: {
                                       hoveredCard = nil
                                       setHidden(item, true)
                                   }))
            .shadow(color: .black.opacity(isDragged ? 0.22 : 0), radius: isDragged ? 10 : 0, y: 4)
            .offset(x: slot.frame.minX + translation.width, y: slot.frame.minY + translation.height)
            .zIndex(isDragged ? 2 : hoveredCard == item ? 1 : 0)
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named("panelCards"))
                    .updating($drag) { value, state, transaction in
                        transaction.animation = nil
                        state = CardDrag(item: item, translation: value.translation, location: value.location)
                    }
                    .onEnded { value in
                        guard let target = slots.first(where: { $0.frame.contains(value.location) }),
                              item != target.item else { return }
                        move(item, to: target.item)
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
            )
            .accessibilityAction(named: L("Move Earlier")) {
                if index > 0 { move(item, to: slots[index - 1].item) }
            }
            .accessibilityAction(named: L("Move Later")) {
                if index + 1 < slots.count { move(item, to: slots[index + 1].item) }
            }
    }

    private func macOSLimitWarning(_ limit: Int) -> some View {
        Module {
            VStack(alignment: .leading, spacing: 6) {
                Label(L("macOS’s own \(pct(limit)) limit is also on"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(L("It waits for a bigger drop before charging again, so the battery can sit below your limit on the charger. Set it to \(pct(100)) in Battery → Charging and let Battery Health hold the limit."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Open Battery Settings")) { model.openBatterySettings() }
                    .controlSize(.small)
            }
        }
    }

    private func messageRow(_ msg: String) -> some View {
        Text(msg)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .transition(.opacity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            addMenu
            Spacer()
            Button { withAnimation(motion) { page = .settings } } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .help(L("Settings"))
            .accessibilityLabel(L("Settings"))
            .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .frame(minHeight: 24)
    }

    /// + lists what's been hidden; picking one brings it back.
    private var addMenu: some View {
        let hidden = PanelItem.allCases.filter(layout.isHidden)
        return Menu {
            if hidden.isEmpty {
                Text(L("Everything is on the panel"))
            } else {
                Section(L("Add to Panel")) {
                    ForEach(hidden, id: \.self) { item in
                        Button { setHidden(item, false) } label: {
                            Label(item.title, systemImage: item.symbol)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(hidden.isEmpty ? L("Everything is on the panel") : L("Add to Panel"))
        .accessibilityLabel(L("Add to Panel"))
    }

    private func binding<T>(_ kp: WritableKeyPath<ChargeConfig, T>) -> Binding<T> {
        Binding(get: { model.config[keyPath: kp] }, set: { v in model.update { $0[keyPath: kp] = v } })
    }
}

// MenuBarExtra proposes an unconstrained height when sizing its window. Set
// the viewport from the content height so ScrollView reports a usable size.
private struct PanelScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 524

    var body: some View {
        let maxHeight = max(200, (NSScreen.main?.visibleFrame.height ?? 800) - 44)
        ScrollView {
            content
                // Keep room inside the scroll viewport for the card controls
                // that extend past the right edge of the grid.
                .padding(12)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height.rounded(.up) }) { height in
                    if height > 0 { contentHeight = height }
                }
        }
        .frame(height: min(contentHeight, maxHeight))
    }
}

// MARK: - Components

/// A Control Center module: a soft, slightly raised tile on the panel material.
struct Module<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Metrics.module, style: .continuous)
                    .fill(.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.module, style: .continuous)
                    .strokeBorder(.primary.opacity(0.05), lineWidth: 0.5)
            )
    }
}

private struct Stat: View {
    let label: String
    let value: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased(with: appLocale))
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .tracking(-0.2)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Battery outline filled to the current level, with a notch at the limit.
private struct BatteryGlyph: View {
    let level: Int
    let limit: Int?
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let nub: CGFloat = 4
            let body = CGSize(width: geo.size.width - nub - 1.5, height: geo.size.height)
            let inset: CGFloat = 3
            let inner = body.width - inset * 2
            HStack(spacing: 1.5) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.35), lineWidth: 1.5)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(tint.gradient)
                        .frame(width: max(4, inner * CGFloat(min(level, 100)) / 100))
                        .padding(inset)
                    if let limit, limit < 100 {
                        Capsule()
                            .fill(level > limit ? AnyShapeStyle(.background) : AnyShapeStyle(.primary.opacity(0.55)))
                            .frame(width: 2, height: body.height - inset * 2 - 4)
                            .offset(x: inset + inner * CGFloat(limit) / 100 - 0.75)
                    }
                }
                .frame(width: body.width, height: body.height)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(.primary.opacity(0.35))
                    .frame(width: nub, height: body.height * 0.36)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(limit.map { L("Battery \(pct(level)), limit \(pct($0))") } ?? L("Battery \(pct(level))"))
    }
}

/// Control Center–style fat slider: the fill tracks the pointer 1:1 from the
/// first touch, snaps to 5% steps with a light haptic tick, and shows the
/// current charge as a faint marker so the limit reads against reality.
private struct LimitSlider: View {
    @Binding var value: Int
    let current: Int
    let enabled: Bool

    private let range = ChargeConfig.limitRange
    private let step = 5
    @State private var dragValue: Double?

    private func fraction(_ v: Double) -> CGFloat {
        CGFloat((v - Double(range.lowerBound)) / Double(range.upperBound - range.lowerBound))
    }

    var body: some View {
        GeometryReader { geo in
            let shown = dragValue ?? Double(value)
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08))
                Capsule()
                    .fill(enabled ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)))
                    .frame(width: max(geo.size.height, w * fraction(shown)))
                if current >= range.lowerBound {
                    Capsule()
                        .fill(.primary.opacity(0.35))
                        .frame(width: 2, height: geo.size.height * 0.45)
                        .offset(x: min(w - 6, max(4, w * fraction(Double(current)) - 1)))
                        .accessibilityHidden(true)
                }
                Image(systemName: "battery.75percent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(enabled ? .white : .secondary)
                .shadow(color: .black.opacity(enabled ? 0.15 : 0), radius: 1, y: 0.5)
                .padding(.horizontal, 10)
                .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard enabled else { return }
                        let raw = Double(range.lowerBound) + Double(g.location.x / w) * Double(range.upperBound - range.lowerBound)
                        let clamped = min(Double(range.upperBound), max(Double(range.lowerBound), raw))
                        dragValue = clamped
                        let snapped = Int((clamped / Double(step)).rounded()) * step
                        if snapped != value {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            value = snapped
                        }
                    }
                    .onEnded { _ in
                        withAnimation(calm) { dragValue = nil }
                    }
            )
        }
        .opacity(enabled ? 1 : 0.6)
        .accessibilityElement()
        .accessibilityLabel(L("Charge Limit"))
        .accessibilityValue(pct(value))
        .accessibilityAdjustableAction { dir in
            guard enabled else { return }
            switch dir {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }
}

/// Round Control Center toggle with a caption.
private struct QuickToggle: View {
    let symbol: String
    let title: String
    let subtitle: String
    let isOn: Bool
    let tint: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(isOn ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)))
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isOn ? .white : .primary)
                }
                .frame(width: 38, height: 38)
                VStack(spacing: 0) {
                    Text(title).font(.system(size: 11, weight: .medium))
                    Text(subtitle).font(.system(size: 9.5)).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(subtitle)
    }
}

/// Feedback on press, not release.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 1), value: configuration.isPressed)
    }
}

private struct InstallModule: View {
    let busy: Bool
    let title: String
    let detail: String
    let button: String
    let action: () -> Void

    var body: some View {
        Module {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: action) {
                    Text(busy ? L("Waiting…") : button).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)
            }
        }
    }
}


private struct CardHeightKey: PreferenceKey {
    static let defaultValue: [PanelItem: CGFloat] = [:]

    static func reduce(value: inout [PanelItem: CGFloat], nextValue: () -> [PanelItem: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}
