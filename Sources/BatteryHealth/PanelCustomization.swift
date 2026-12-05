import SwiftUI

/// Parts of the panel people can hide. The charge limit itself always stays.
enum PanelItem: String, CaseIterable {
    case powerFlow, topUp, discharge, heatGuard
    case health, capacity, cycles, temperature, uptime, timeLeft

    static let actions: [PanelItem] = [.topUp, .discharge, .heatGuard]
    static let modules: [PanelItem] = [.powerFlow] + actions

    var canResize: Bool { self != .powerFlow }
    static let stats: [PanelItem] = [.health, .capacity, .cycles, .temperature, .uptime, .timeLeft]

    var title: String {
        switch self {
        case .powerFlow: L("Power Flow")
        case .topUp: L("Top Up")
        case .discharge: L("Discharge")
        case .heatGuard: L("Heat Guard")
        case .health: L("Health")
        case .capacity: L("Capacity")
        case .cycles: L("Cycles")
        case .temperature: L("Temperature")
        case .uptime: L("Uptime")
        case .timeLeft: L("Time Left")
        }
    }

    var symbol: String {
        switch self {
        case .powerFlow: "bolt.horizontal"
        case .topUp: "bolt.fill"
        case .discharge: "arrow.down.right"
        case .heatGuard: "thermometer.medium"
        case .health: "heart"
        case .capacity: "battery.100percent"
        case .cycles: "arrow.triangle.2.circlepath"
        case .temperature: "thermometer.medium"
        case .uptime: "clock"
        case .timeLeft: "hourglass"
        }
    }
}

/// The panel’s hidden cards, order, and widths, persisted in UserDefaults.
struct PanelLayout {
    static let hiddenKey = "hiddenPanelItems"
    static let orderKey = "panelOrder"
    static let legacyOrderKey = "statOrder"
    static let wideKey = "widePanelItems"

    var hiddenRaw: String
    var orderRaw: String
    var legacyOrderRaw = ""
    var wideRaw = ""

    var hidden: Set<PanelItem> {
        var items = Set(Self.parse(hiddenRaw))
        if hiddenRaw.split(separator: ",").contains("quickActions") {
            items.formUnion(PanelItem.actions)
        }
        return items
    }

    func isHidden(_ item: PanelItem) -> Bool { hidden.contains(item) }
    func isWide(_ item: PanelItem) -> Bool { !item.canResize || Self.parse(wideRaw).contains(item) }

    mutating func setWide(_ item: PanelItem, _ wide: Bool) {
        guard item.canResize else { return }
        var items = Set(Self.parse(wideRaw))
        if wide { items.insert(item) } else { items.remove(item) }
        wideRaw = Self.serialize(items.sorted { $0.rawValue < $1.rawValue })
    }

    var order: [PanelItem] {
        let defaults = PanelItem.modules + PanelItem.stats
        let saved = orderRaw.isEmpty ? PanelItem.modules + Self.parse(legacyOrderRaw).filter { PanelItem.stats.contains($0) } : Self.parse(orderRaw)
        var seen = Set<PanelItem>()
        return (saved + defaults).filter { seen.insert($0).inserted }
    }

    mutating func setHidden(_ item: PanelItem, _ hide: Bool) {
        var h = hidden
        if hide { h.insert(item) } else { h.remove(item) }
        hiddenRaw = h.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// Moves `item` to where `target` is, shifting the rest along.
    mutating func move(_ item: PanelItem, to target: PanelItem) {
        var order = self.order
        guard item != target, let from = order.firstIndex(of: item),
              let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(item, at: to)
        orderRaw = Self.serialize(order)
    }

    private static func serialize(_ items: [PanelItem]) -> String {
        items.map(\.rawValue).joined(separator: ",")
    }

    private static func parse(_ raw: String) -> [PanelItem] {
        raw.split(separator: ",").compactMap { PanelItem(rawValue: String($0)) }
    }
}

/// Puts card controls above the corner, with a continuous hover area from the
/// card to the buttons. The negative padding keeps the grid slots unchanged.
struct CardControls: ViewModifier {
    let item: PanelItem
    let isWide: Bool
    let isDragging: Bool
    @Binding var hoveredCard: PanelItem?
    let resize: () -> Void
    let remove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let overhang: CGFloat = 8

    private var resizeTitle: String {
        isWide ? L("Make Card Smaller") : L("Make Card Larger")
    }

    func body(content: Content) -> some View {
        content
            .padding([.top, .trailing], overhang)
            .overlay(alignment: .topTrailing) {
                if hoveredCard == item && !isDragging {
                    HStack(spacing: 4) {
                        if item.canResize {
                            badge(isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                  title: resizeTitle, action: resize)
                        }
                        badge("minus", title: L("Hide \(item.title)"), action: remove)
                    }
                    .transition(.opacity)
                }
            }
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                    if inside {
                        hoveredCard = item
                    } else if hoveredCard == item {
                        hoveredCard = nil
                    }
                }
            }
            .padding([.top, .trailing], -overhang)
            .accessibilityAction(named: L("Hide \(item.title)"), remove)
            .modifier(ResizeAccessibilityAction(title: resizeTitle, action: item.canResize ? resize : nil))
    }

    private func badge(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                // A solid background keeps the panel opaque on macOS 27.
                .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct ResizeAccessibilityAction: ViewModifier {
    let title: String
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.accessibilityAction(named: title, action)
        } else {
            content
        }
    }
}
