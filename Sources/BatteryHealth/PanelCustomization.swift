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

/// A − button that appears while the pointer is over the item, like the close
/// button on a macOS notification. The item stays fully usable underneath.
struct HoverRemovable: ViewModifier {
    let item: PanelItem
    var alignment: Alignment = .topTrailing
    var badgeSize: CGFloat = 18
    /// Pull the badge half outside the item's corner (for big modules).
    var outside = true
    let remove: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: alignment) {
                if hovering {
                    Button(action: remove) {
                        Image(systemName: "minus")
                            .font(.system(size: badgeSize * 0.5, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: badgeSize, height: badgeSize)
                            // Solid, not a material: on macOS 27 a material inside the
                            // panel's glass turns the whole panel see-through.
                            .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                            .contentShape(Circle().inset(by: -4))
                    }
                    .buttonStyle(PressStyle())
                    .offset(x: outside ? (alignment == .topTrailing ? 1 : -1) * badgeSize * 0.35 : 0,
                            y: outside ? -badgeSize * 0.35 : 0)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                    .help(L("Hide \(item.title)"))
                    .accessibilityLabel(L("Hide \(item.title)"))
                }
            }
            .onHover { inside in
                withAnimation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.25, dampingFraction: 1)) {
                    hovering = inside
                }
            }
            // Keyboard / VoiceOver path to the same action.
            .accessibilityAction(named: L("Hide \(item.title)"), remove)
    }
}

extension View {
    func hoverRemovable(_ item: PanelItem, alignment: Alignment = .topTrailing, badgeSize: CGFloat = 18,
                        outside: Bool = true, remove: @escaping () -> Void) -> some View {
        modifier(HoverRemovable(item: item, alignment: alignment, badgeSize: badgeSize,
                                outside: outside, remove: remove))
    }
}
