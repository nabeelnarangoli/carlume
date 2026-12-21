import SwiftUI

// MARK: - The card at the top of the Live screen (drivers only)

struct ShiftCard: View {
    @ObservedObject private var shift = ShiftStore.shared
    @State private var open: VehicleCheck.Kind?
    @State private var showHistory = false

    var body: some View {
        Button { open = shift.nextKind } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(tint.gradient).frame(width: 48, height: 48)
                    Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(.white)
                        .symbolEffect(.pulse, isActive: shift.state == .notStarted)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Text(action)
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(tint.opacity(0.15), in: Capsule())
                    .foregroundStyle(tint)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(tint.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { showHistory = true } label: { Label("Past checks", systemImage: "clock.arrow.circlepath") }
        }
        .sheet(item: $open) { kind in ChecklistView(kind: kind) }
        .sheet(isPresented: $showHistory) { NavigationStack { CheckHistoryView() } }
    }

    private var tint: Color {
        switch shift.state {
        case .notStarted: return .orange
        case .onShift: return .green
        case .finished: return .indigo
        }
    }
    private var icon: String {
        switch shift.state {
        case .notStarted: return "sun.max.fill"
        case .onShift: return "steeringwheel"
        case .finished: return "moon.stars.fill"
        }
    }
    private var title: String {
        switch shift.state {
        case .notStarted: return "Start your day"
        case .onShift(let since): return "On shift since \(since.formatted(date: .omitted, time: .shortened))"
        case .finished: return "Day finished"
        }
    }
    private var subtitle: String {
        switch shift.state {
        case .notStarted: return "A quick walk-round check before you drive."
        case .onShift: return "Do your check-out when you finish for the day."
        case .finished(let start, let end):
            if let start { return "Worked \(Self.duration(end.timeIntervalSince(start))). Hold for past checks." }
            return "Checked out at \(end.formatted(date: .omitted, time: .shortened))."
        }
    }
    private var action: String {
        switch shift.state {
        case .notStarted: return "Check in"
        case .onShift: return "Check out"
        case .finished: return "Check in again"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

extension VehicleCheck.Kind: Identifiable { var id: String { rawValue } }

// MARK: - The form

struct ChecklistView: View {
    let kind: VehicleCheck.Kind
    @ObservedObject private var engine = MonitorEngine.shared
    @ObservedObject private var shift = ShiftStore.shared
    @ObservedObject private var vehicles = VehicleStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var answers: [String: CheckResult] = [:]
    @State private var notes: [String: String] = [:]
    @State private var extraNotes = ""
    @State private var typedOdometer = ""
    @State private var done: VehicleCheck?
    @FocusState private var focused: String?

    private var items: [CheckItem] { shift.items(for: kind) }
    private var groups: [String] {
        var seen: [String] = []
        for i in items where !seen.contains(i.group) { seen.append(i.group) }
        return seen
    }
    private var answered: Int { items.filter { answers[$0.id] != nil }.count }
    private var remaining: Int { items.count - answered }
    private var issueCount: Int { items.filter { answers[$0.id] == .issue }.count }
    private var missingNotes: Bool { items.contains { answers[$0.id] == .issue && (notes[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        NavigationStack {
            Group {
                if let done { CheckDoneView(check: done) { dismiss() } } else { form }
            }
            .navigationTitle(done == nil ? kind.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if done == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            withAnimation(.spring(duration: 0.35)) {
                                for i in items where answers[i.id] == nil { answers[i.id] = .ok }
                            }
                        } label: { Label("Rest OK", systemImage: "checkmark.circle") }
                        .disabled(remaining == 0)
                    }
                }
            }
        }
    }

    private var form: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    readings
                    ForEach(groups, id: \.self) { g in
                        VStack(alignment: .leading, spacing: 10) {
                            Label(g, systemImage: CheckItem.groupIcons[g] ?? "checklist")
                                .font(.title3.bold())
                            ForEach(items.filter { $0.group == g }) { item in
                                CheckRow(item: item,
                                         result: Binding(get: { answers[item.id] },
                                                         set: { answers[item.id] = $0 }),
                                         note: Binding(get: { notes[item.id] ?? "" },
                                                       set: { notes[item.id] = $0 }),
                                         focused: $focused)
                                    .id(item.id)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Anything else?", systemImage: "text.bubble").font(.title3.bold())
                        TextField("Optional note for your manager", text: $extraNotes, axis: .vertical)
                            .lineLimit(2...5)
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Color.clear.frame(height: 80)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { submitBar(proxy) }
        }
    }

    // A colourful header with a ring that fills as items are answered.
    private var hero: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: items.isEmpty ? 0 : Double(answered) / Double(items.count))
                    .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.4), value: answered)
                Image(systemName: kind.icon).font(.title.weight(.semibold)).foregroundStyle(.white)
            }
            .frame(width: 70, height: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text(kind == .checkIn ? "Start of day check" : "End of day check")
                    .font(.title2.bold()).foregroundStyle(.white)
                Text(vehicleName).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9))
                Text("\(Date().formatted(date: .complete, time: .omitted)) · \(answered) of \(items.count) done")
                    .font(.caption).foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(LinearGradient(colors: kind == .checkIn ? [.orange, .pink] : [.indigo, .purple],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    // What the reader already knows, filled in for the driver.
    private var readings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("From the car", systemImage: "antenna.radiowaves.left.and.right").font(.title3.bold())
            HStack(spacing: 10) {
                ReadingTile(icon: "road.lanes", tint: .blue, value: odometerText, caption: "Odometer")
                ReadingTile(icon: "fuelpump.fill", tint: .orange, value: fuel.map { "\(Int($0))%" } ?? "–", caption: "Fuel")
                ReadingTile(icon: "minus.plus.batteryblock.fill", tint: .green,
                            value: battery.map { String(format: "%.1f V", $0) } ?? "–", caption: "Battery")
                ReadingTile(icon: "engine.combustion.fill", tint: engine.codes.isEmpty ? .teal : .red,
                            value: engine.codes.isEmpty ? "None" : "\(engine.codes.count)", caption: "Fault codes")
            }
            if vehicles.profile.odometerKm == nil {
                HStack {
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                    TextField("Type the odometer reading (\(Units.miles ? "miles" : "km"))", text: $typedOdometer)
                        .keyboardType(.numberPad)
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            if !engine.connected {
                Text("Connect the reader to fill these in by themselves.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func submitBar(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 6) {
            if missingNotes {
                Text("Add a short note to each problem so your manager knows what to fix.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let err = shift.lastError {
                Text(err).font(.caption).foregroundStyle(.secondary)
            }
            Button {
                if remaining > 0, let first = items.first(where: { answers[$0.id] == nil }) {
                    withAnimation { proxy.scrollTo(first.id, anchor: .center) }
                    return
                }
                Task { await submit() }
            } label: {
                HStack {
                    if shift.sending { ProgressView().tint(.white) }
                    Image(systemName: remaining > 0 ? "list.bullet" : kind.icon)
                    Text(remaining > 0 ? "\(remaining) left to check" :
                            (kind == .checkIn ? "Check in" : "Check out") + (issueCount > 0 ? " with \(issueCount) problem\(issueCount == 1 ? "" : "s")" : ""))
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .foregroundStyle(.white)
                .background((remaining > 0 ? Color.gray : (issueCount > 0 ? Color.orange : Color.green)).gradient,
                            in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(shift.sending || (remaining == 0 && missingNotes))
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .background(.bar)
    }

    // MARK: values

    private var vehicleName: String {
        Account.shared.myVehicle?.name ?? (vehicles.profile.created ? vehicles.profile.displayName : "Your vehicle")
    }
    private var odometerKm: Double? {
        if let o = vehicles.profile.odometerKm { return o }
        guard let typed = Double(typedOdometer.filter { $0.isNumber || $0 == "." }) else { return nil }
        return Units.miles ? typed * 1.609344 : typed
    }
    private var odometerText: String { odometerKm.map { Units.distText($0) } ?? "–" }
    private var fuel: Double? { engine.values["fuel_level"]?.value }
    private var battery: Double? { engine.values["battery_v"]?.value ?? engine.values["module_voltage"]?.value }

    @MainActor
    private func submit() async {
        let list = items.map { i in
            CheckAnswer(id: i.id, label: i.label, icon: i.icon, result: answers[i.id] ?? .na,
                        note: answers[i.id] == .issue ? (notes[i.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : "")
        }
        let check = VehicleCheck(kind: kind, vehicleName: vehicleName, odometerKm: odometerKm, fuelPct: fuel,
                                 batteryV: battery, codes: engine.codes.map(\.code), answers: list,
                                 notes: extraNotes.trimmingCharacters(in: .whitespacesAndNewlines))
        await shift.submit(check)
        withAnimation(.spring(duration: 0.5)) { done = shift.history.last }
    }
}

/// One item: icon, name, hint, and three big buttons.
private struct CheckRow: View {
    let item: CheckItem
    @Binding var result: CheckResult?
    @Binding var note: String
    var focused: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill((result?.color ?? .blue).opacity(0.16))
                    Image(systemName: item.icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(result?.color ?? .blue)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label).font(.headline)
                    Text(item.hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let result {
                    Image(systemName: result == .ok ? "checkmark.circle.fill" : (result == .issue ? "exclamationmark.circle.fill" : "minus.circle.fill"))
                        .font(.title2).foregroundStyle(result.color)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            HStack(spacing: 8) {
                ForEach(CheckResult.allCases, id: \.self) { r in
                    Button {
                        withAnimation(.spring(duration: 0.3)) { result = r }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if r == .issue { focused.wrappedValue = item.id }
                    } label: {
                        Label(r.title, systemImage: r.icon)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(result == r ? .white : r.color)
                            .background(result == r ? AnyShapeStyle(r.color.gradient) : AnyShapeStyle(r.color.opacity(0.12)),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.label): \(r.title)")
                }
            }
            if result == .issue {
                HStack(alignment: .top) {
                    Image(systemName: "square.and.pencil").foregroundStyle(.orange)
                    TextField("What's wrong? For example: front left tyre looks low", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .focused(focused, equals: item.id)
                }
                .padding(10)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke((result?.color ?? .clear).opacity(0.5), lineWidth: 1.5))
    }
}

private struct ReadingTile: View {
    let icon: String
    let tint: Color
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title3).foregroundStyle(tint)
            Text(value).font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - After submitting

private struct CheckDoneView: View {
    let check: VehicleCheck
    let close: () -> Void
    @State private var appear = false
    @ObservedObject private var shift = ShiftStore.shared

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                Circle().fill((check.issues.isEmpty ? Color.green : Color.orange).gradient)
                    .frame(width: 130, height: 130)
                    .scaleEffect(appear ? 1 : 0.4)
                Image(systemName: check.issues.isEmpty ? "checkmark" : "exclamationmark")
                    .font(.system(size: 60, weight: .bold)).foregroundStyle(.white)
                    .scaleEffect(appear ? 1 : 0.2)
            }
            Text(check.kind == .checkIn ? "You're checked in" : "You're checked out")
                .font(.largeTitle.bold())
            Text("\(check.vehicleName) · \(check.date.formatted(date: .omitted, time: .shortened))")
                .foregroundStyle(.secondary)
            Text(check.summary).font(.headline).foregroundStyle(check.issues.isEmpty ? .green : .orange)
                .multilineTextAlignment(.center)
            if let m = check.shiftMinutes {
                Label("Shift length \(ShiftCard.duration(Double(m) * 60))", systemImage: "clock").font(.subheadline)
            }
            if FleetSync.shared.vehicleID != nil {
                Text(shift.lastError ?? (check.issues.isEmpty ? "Sent to your manager." : "Sent to your manager, with the problems flagged."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if check.kind == .checkIn && !check.issues.isEmpty {
                Text("If a problem makes the car unsafe, don't drive it. Call your manager first.")
                    .font(.footnote.bold()).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Spacer()
            Button(action: close) {
                Text(check.kind == .checkIn ? "Start driving" : "Done")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 16)
                    .foregroundStyle(.white).background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(24)
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.45)) { appear = true } }
        .sensoryFeedback(.success, trigger: appear)
    }
}

// MARK: - Past checks on this phone

struct CheckHistoryView: View {
    @ObservedObject private var shift = ShiftStore.shared

    var body: some View {
        List {
            if shift.history.isEmpty {
                ContentUnavailableView("No checks yet", systemImage: "checklist",
                                       description: Text("Your check-ins and check-outs show here."))
            }
            ForEach(shift.history.reversed()) { c in
                NavigationLink {
                    CheckDetailView(kind: c.kind, date: c.date, title: c.vehicleName, odometer: c.odometerKm,
                                    fuel: c.fuelPct, battery: c.batteryV, codes: c.codes, answers: c.answers,
                                    notes: c.notes, shiftMinutes: c.shiftMinutes, driver: nil)
                } label: {
                    CheckListRow(kind: c.kind, date: c.date, summary: c.summary, problems: !c.issues.isEmpty, who: nil)
                }
            }
        }
        .navigationTitle("Past checks")
    }
}

struct CheckListRow: View {
    let kind: VehicleCheck.Kind
    let date: Date
    let summary: String
    let problems: Bool
    let who: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind.icon)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(kind.color.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(kind.title) · \(date.formatted(date: .abbreviated, time: .shortened))").font(.subheadline.bold())
                Text([who, summary].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(problems ? .orange : .secondary)
            }
        }
    }
}

/// Every answer of one check. Used by drivers (their own) and managers (their fleet's).
struct CheckDetailView: View {
    let kind: VehicleCheck.Kind
    let date: Date
    let title: String
    let odometer: Double?
    let fuel: Double?
    let battery: Double?
    let codes: [String]
    let answers: [CheckAnswer]
    let notes: String
    let shiftMinutes: Int?
    let driver: String?

    var body: some View {
        List {
            Section {
                LabeledContent("When", value: date.formatted(date: .abbreviated, time: .shortened))
                if let driver { LabeledContent("Driver", value: driver) }
                if let odometer { LabeledContent("Odometer", value: Units.distText(odometer)) }
                if let fuel { LabeledContent("Fuel", value: "\(Int(fuel))%") }
                if let battery { LabeledContent("Battery", value: String(format: "%.1f V", battery)) }
                LabeledContent("Fault codes", value: codes.isEmpty ? "None" : codes.joined(separator: ", "))
                if let m = shiftMinutes { LabeledContent("Shift length", value: ShiftCard.duration(Double(m) * 60)) }
            } header: {
                Label("\(kind.title) · \(title)", systemImage: kind.icon)
            }
            Section("Checks") {
                ForEach(answers) { a in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: a.icon).foregroundStyle(a.result.color).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.label)
                            if !a.note.isEmpty { Text(a.note).font(.caption).foregroundStyle(.orange) }
                        }
                        Spacer()
                        Text(a.result.title).font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(a.result.color.opacity(0.15), in: Capsule())
                            .foregroundStyle(a.result.color)
                    }
                }
            }
            if !notes.isEmpty { Section("Note") { Text(notes) } }
        }
        .navigationTitle(kind.title)
    }
}
