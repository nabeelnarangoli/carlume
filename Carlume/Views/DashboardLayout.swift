import SwiftUI

/// The cards on the Live tab. Their order and which are hidden are saved on the phone.
enum DashCard: String, CaseIterable, Identifiable {
    case gauges, service, coolant, engine, trip, health, battery, fuel, trims, temps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gauges: return "Engine speed and speed dials"
        case .service: return "Next service"
        case .trip: return "Trips and driving score"
        case .health: return "Battery health and learned normal"
        case .coolant: return "Coolant"
        case .engine: return "Engine"
        case .battery: return "Battery"
        case .fuel: return "Fuel"
        case .trims: return "Fuel mixture"
        case .temps: return "Other temperatures"
        }
    }

    var icon: String {
        switch self {
        case .gauges: return "gauge.with.needle"
        case .service: return "wrench.and.screwdriver"
        case .trip: return "road.lanes"
        case .health: return "heart.text.square"
        case .coolant: return "thermometer.medium"
        case .engine: return "engine.combustion"
        case .battery: return "minus.plus.batteryblock.fill"
        case .fuel: return "fuelpump.fill"
        case .trims: return "drop.triangle"
        case .temps: return "thermometer.sun"
        }
    }

    /// Wide cards take a whole row; the others sit two to a row.
    var wide: Bool { self == .gauges || self == .trims || self == .temps }
}

final class DashLayout: ObservableObject {
    static let shared = DashLayout()

    private static let orderKey = "dashOrder"
    private static let hiddenKey = "dashHidden"

    @Published var order: [DashCard] {
        didSet { UserDefaults.standard.set(order.map(\.rawValue), forKey: Self.orderKey) }
    }
    /// nil until the user turns a card on or off. Until then Battery and Fuel are hidden
    /// once a vehicle exists, because they show next to its name.
    @Published private var hidden: Set<DashCard>?

    init() {
        let saved = (UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []).compactMap(DashCard.init(rawValue:))
        var o = saved + DashCard.allCases.filter { !saved.contains($0) && $0 != .service }   // new cards go at the end
        if !saved.contains(.service) {                      // except Next service, which goes near the top
            o.insert(.service, at: min(1, o.count))
        }
        order = o
        if let h = UserDefaults.standard.stringArray(forKey: Self.hiddenKey) {
            hidden = Set(h.compactMap(DashCard.init(rawValue:)))
        }
    }

    func isHidden(_ card: DashCard, vehicleCreated: Bool) -> Bool {
        if let hidden = hidden { return hidden.contains(card) }
        return vehicleCreated && (card == .battery || card == .fuel)
    }

    func setHidden(_ card: DashCard, _ hide: Bool, vehicleCreated: Bool) {
        var set = hidden ?? Set(DashCard.allCases.filter { isHidden($0, vehicleCreated: vehicleCreated) })
        if hide { set.insert(card) } else { set.remove(card) }
        hidden = set
        UserDefaults.standard.set(set.map(\.rawValue), forKey: Self.hiddenKey)
    }

    /// Dropping one card on another puts it in that card's place.
    func move(_ card: DashCard, to target: DashCard) {
        guard card != target, let from = order.firstIndex(of: card), let to = order.firstIndex(of: target) else { return }
        var new = order
        new.remove(at: from)
        new.insert(card, at: to)
        order = new
    }

    func reset() {
        order = DashCard.allCases
        hidden = nil
        UserDefaults.standard.removeObject(forKey: Self.hiddenKey)
    }
}

/// Small battery / fuel readout shown next to the vehicle name.
struct HeaderChip: View {
    let icon: String
    let tint: Color
    let value: String
    let caption: String
    var fill: Double? = nil        // 0...1, draws a thin level bar
    var alert = false
    var stretch = false            // share a row equally with the other chips

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .pulsing(alert)
                Text(value)
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(caption)
                .font(.caption2)
                .foregroundStyle(alert ? tint : .secondary)
                .lineLimit(1)
            if let fill = fill {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.25))
                        Capsule().fill(tint).frame(width: geo.size.width * max(0, min(1, fill)))
                    }
                }
                .frame(height: 4)
                .animation(.easeInOut(duration: 0.6), value: fill)
            }
        }
        .frame(minWidth: 70, maxWidth: stretch ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(alert ? tint : Color.clear, lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Settings-style list to reorder cards and switch them on or off.
struct ArrangeCardsView: View {
    @ObservedObject private var layout = DashLayout.shared
    @ObservedObject private var vehicles = VehicleStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.order) { card in
                        Toggle(isOn: Binding(
                            get: { !layout.isHidden(card, vehicleCreated: vehicles.profile.created) },
                            set: { layout.setHidden(card, !$0, vehicleCreated: vehicles.profile.created) }
                        )) {
                            Label(card.title, systemImage: card.icon)
                        }
                    }
                    .onMove { layout.order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Drag the handles to change the order; the top card shows first. Switch a card off to hide it. On the Live tab you can also hold a card and drag it onto another. With a vehicle created, Battery and Fuel show next to its name, so their big cards start switched off.")
                }
                Section {
                    Button("Back to the original layout") { layout.reset() }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Arrange cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
