import SwiftUI
import SceneKit
import Combine

extension PartStatus {
    var color: Color {
        switch self {
        case .ok: return .green
        case .watch: return .orange
        case .fault: return .red
        case .noData: return .gray
        }
    }
}

/// The 3D tab: a model of the car with every part coloured by what the reader sees.
/// Green = working, orange = watch, red = fault (pulses, with a marker above it), grey = no data yet.
struct VehicleView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @StateObject private var car = Car3DController()
    @ObservedObject private var vehicles = VehicleStore.shared
    private var profile: VehicleProfile { engine.remote?.profile ?? vehicles.profile }
    @Environment(\.viewerClose) private var viewerClose
    @State private var selected: CarPart?
    @State private var showSetup = false
    @AppStorage("car3dXray") private var xray = true
    @AppStorage("car3dTurntable") private var turntable = false
    @Environment(\.verticalSizeClass) private var verticalSize

    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var reports: [CarPart: PartReport] {
        CarSystems.evaluate(codes: engine.codes, active: engine.active, values: engine.values,
                            connected: engine.connected, milOn: engine.milOn)
    }

    /// Parts in the order to list them: problems first.
    private var ordered: [CarPart] {
        let r = reports
        return CarPart.allCases.sorted { (r[$0]?.status ?? .noData) > (r[$1]?.status ?? .noData) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if verticalSize == .compact {
                    HStack(spacing: 0) {
                        sceneArea
                        partList.frame(maxWidth: 340)
                    }
                } else {
                    VStack(spacing: 0) {
                        sceneArea.frame(height: 360)
                        partList
                    }
                }
            }
            .navigationTitle(profile.created ? profile.displayName : profile.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ViewerCloseButton(close: viewerClose)
                ToolbarItem(placement: .navigationBarTrailing) {
                    // Only on the phone in the car: the manager's copy can't change the driver's vehicle.
                    if engine.remote == nil {
                        Button { showSetup = true } label: { Label("Vehicle", systemImage: "car.badge.gearshape") }
                    }
                }
            }
            .sheet(isPresented: $showSetup) {
                VehicleSetupView(profile: profile) { newProfile in
                    vehicles.profile = newProfile
                }
                .environmentObject(engine)
            }
            .sheet(item: $selected) { part in
                PartDetailView(part: part, report: reports[part] ?? PartReport())
                    .presentationDetents([.medium, .large])
                    .environmentObject(engine)
            }
            .onAppear {
                if let p = engine.remote?.profile { car.setProfile(p) }
                push()
            }
            .onReceive(vehicles.$profile.dropFirst()) { if engine.remote == nil { car.setProfile($0) } }
            .onChange(of: engine.remote?.profile) { _, p in if let p { car.setProfile(p) } }
            .onReceive(tick) { _ in push() }
            .onChange(of: selected) { _, _ in push() }
            .onChange(of: xray) { _, _ in push() }
            .onChange(of: turntable) { _, _ in push() }
        }
    }

    private func push() {
        car.update(statuses: reports.mapValues(\.status),
                   speed: engine.values["speed"]?.value,
                   rpm: engine.values["rpm"]?.value,
                   coolant: engine.values["coolant"]?.value,
                   selected: selected, xray: xray, turntable: turntable)
    }

    // MARK: - 3D area

    private var sceneArea: some View {
        ZStack(alignment: .top) {
            CarSceneView(controller: car, xray: xray) { part in
                if let part = part { selected = part }
            }
            VStack(spacing: 8) {
                hud
                Spacer()
                HStack {
                    legend
                    Spacer()
                    controls
                }
            }
            .padding(10)
        }
        .background(Color(red: 0.04, green: 0.06, blue: 0.10))
    }

    private var hud: some View {
        HStack(spacing: 8) {
            chip("speedometer", value(engine.values["speed"]?.value.map { Units.shown($0, unit: "km/h").value }, Units.speedUnit))
            chip("gauge.with.needle", value(engine.values["rpm"]?.value, "rpm"))
            chip("thermometer.medium", value(engine.values["coolant"]?.value.map(Units.temp), Units.tempUnit))
            chip("minus.plus.batteryblock", value(engine.values["battery_v"]?.value, "V", digits: 1))
        }
    }

    private func value(_ v: Double?, _ unit: String, digits: Int = 0) -> String {
        guard let v = v else { return "–" }
        return String(format: "%.\(digits)f %@", v, unit)
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach([PartStatus.ok, .watch, .fault, .noData], id: \.self) { s in
                HStack(spacing: 5) {
                    Circle().fill(s.color).frame(width: 8, height: 8)
                    Text(s.label).font(.caption2)
                }
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var controls: some View {
        VStack(spacing: 8) {
            roundButton(xray ? "eye.fill" : "eye", on: xray) { xray.toggle() }
                .accessibilityLabel("See-through body")
            roundButton("arrow.triangle.2.circlepath", on: turntable) { turntable.toggle() }
                .accessibilityLabel("Turn the car slowly")
            roundButton("scope", on: false) { selected = nil; car.resetCamera() }
                .accessibilityLabel("Reset the view")
        }
    }

    private func roundButton(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 38, height: 38)
                .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.35)) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
        }
        .foregroundStyle(.white)
    }

    // MARK: - Part list

    private var summary: String {
        let r = reports
        let faults = r.values.filter { $0.status == .fault }.count
        let watch = r.values.filter { $0.status == .watch }.count
        if !engine.connected && faults == 0 && watch == 0 { return "Connect the reader to see each part's status." }
        if faults == 0 && watch == 0 { return "Everything the reader can see is working." }
        var parts: [String] = []
        if faults > 0 { parts.append("\(faults) with a fault") }
        if watch > 0 { parts.append("\(watch) to watch") }
        return parts.joined(separator: ", ") + ". Tap a part for details."
    }

    private var partList: some View {
        List {
            Section {
                ForEach(ordered) { part in
                    let report = reports[part] ?? PartReport()
                    Button { selected = part } label: {
                        HStack(spacing: 12) {
                            Image(systemName: part.icon)
                                .foregroundStyle(report.status.color)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(part.name).foregroundStyle(.primary)
                                Text(report.reasons.first ?? liveLine(part) ?? report.status.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Text(report.status.label)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(report.status.color.opacity(0.18), in: Capsule())
                                .foregroundStyle(report.status.color)
                        }
                    }
                }
            } header: {
                Text(summary).textCase(nil)
            } footer: {
                Text("Built from \(profile.source == "Default" ? "the default profile" : profile.source.lowercased()). This is a general model of a \(profile.body.rawValue.lowercased()), not an exact copy of your car. Parts turn red from stored codes and danger warnings, orange from pending codes and warnings, green when their live values arrive.")
            }
        }
        .listStyle(.insetGrouped)
    }

    private func liveLine(_ part: CarPart) -> String? {
        let items = part.liveKeys.compactMap { key -> String? in
            guard let r = engine.values[key], let v = r.value, r.note == nil else { return nil }
            return "\(r.name) \(String(format: v.magnitude >= 100 ? "%.0f" : "%.1f", v)) \(r.unit)"
        }
        return items.isEmpty ? nil : items.prefix(2).joined(separator: " · ")
    }
}

// MARK: - SceneKit view

struct CarSceneView: UIViewRepresentable {
    let controller: Car3DController
    let xray: Bool
    let onTap: (CarPart?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.delegate = controller
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 30
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(0, 0.75, 0)
        view.defaultCameraController.maximumVerticalAngle = 75
        view.defaultCameraController.minimumVerticalAngle = -5
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.xray = xray
    }

    final class Coordinator: NSObject {
        weak var view: SCNView?
        var onTap: (CarPart?) -> Void = { _ in }
        var xray = true

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = view else { return }
            onTap(Car3DController.part(at: g.location(in: view), in: view, xray: xray))
        }
    }
}

// MARK: - Part details

struct PartDetailView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    let part: CarPart
    let report: PartReport
    @Environment(\.dismiss) private var dismiss

    private var codes: [DTCInfo] {
        engine.codes.filter { CarSystems.parts(for: $0.code).contains(part) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(report.status.label, systemImage: part.icon)
                        .foregroundStyle(report.status.color)
                        .font(.headline)
                }
                if !codes.isEmpty {
                    Section("Fault codes") {
                        ForEach(codes) { c in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(c.code) · \(c.kind.capitalized)").font(.subheadline.weight(.semibold))
                                    .foregroundStyle(c.severity.color)
                                Text(c.text)
                                Text(c.advice).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                let warnings = report.reasons.filter { r in !codes.contains { r.contains($0.code) } }
                if !warnings.isEmpty {
                    Section("Warnings") {
                        ForEach(warnings, id: \.self) { Text($0) }
                    }
                }
                Section("Live values") {
                    let rows = part.liveKeys.compactMap { key -> (String, String)? in
                        guard let r = engine.values[key] else { return nil }
                        if let note = r.note { return (r.name, note) }
                        guard let v = r.value else { return nil }
                        return (r.name, String(format: v.magnitude >= 100 ? "%.0f %@" : "%.1f %@", v, r.unit))
                    }
                    if rows.isEmpty {
                        Text(engine.connected ? "This car doesn't send a live value for this part." : "Connect the reader to see live values.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rows.indices, id: \.self) { i in
                            LabeledContent(rows[i].0, value: rows[i].1)
                        }
                    }
                }
                Section {
                    Text("The app only reads from the car. Fixing or clearing anything is done by you or your mechanic.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(part.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Vehicle setup

struct VehicleSetupView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @Environment(\.dismiss) private var dismiss
    @State var profile: VehicleProfile
    let onSave: (VehicleProfile) -> Void

    @State private var vin = ""
    @State private var tankText = ""
    @State private var lookingUp = false
    @State private var online: VINDecoder.Online?
    @State private var lookupError: String?
    @State private var odoText = ""
    @State private var initialOdoText = ""
    @State private var lastKmText = ""
    @State private var everyKmText = ""
    @State private var remindKmText = ""
    @State private var hasServiceDate = false
    @State private var serviceDate = Date()
    @State private var justServiced = false
    @State private var serviceNote = ""

    private var carOdometer: Double? { engine.values["odometer"]?.value }

    private func number(_ t: String) -> Double? {
        let clean = t.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")
        guard let v = Double(clean), v >= 0 else { return nil }
        return v
    }

    /// Shown in the region's unit (km or miles); kept in km inside.
    private func whole(_ km: Double?) -> String { km.map { String(Int(Units.dist($0).rounded())) } ?? "" }
    private func kmFrom(_ t: String) -> Double? { number(t).map(Units.toKm) }

    private var offline: VINDecoder.Offline? { vin.count >= 11 ? VINDecoder.offline(vin) : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. My Acadia", text: $profile.name)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Shown at the top of the Live tab, with the battery, fuel and odometer under it.")
                }
                vinSection
                if let online = online { onlineSection(online) }
                Section("Or choose it yourself") {
                    TextField("Make", text: $profile.make)
                    TextField("Model", text: $profile.model)
                    TextField("Year", text: $profile.year).keyboardType(.numberPad)
                    Picker("Body", selection: $profile.body) {
                        ForEach(VehicleProfile.Body.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("Cylinders: \(profile.cylinders)", value: $profile.cylinders, in: 2...12)
                    Picker("Drive", selection: $profile.drive) {
                        ForEach(VehicleProfile.Drive.allCases) { Text($0.rawValue).tag($0) }
                    }
                    HStack {
                        Text("Fuel tank (litres)")
                        TextField("Optional", text: $tankText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                    }
                }
                serviceSection
            }
            .navigationTitle(profile.created ? "Your vehicle" : "Create your vehicle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if profile.source == "Default" { profile.source = "Your choice" }
                        let litres = Double(tankText.replacingOccurrences(of: ",", with: "."))
                        profile.tankLitres = (litres ?? 0) > 0 ? litres : nil
                        saveService()
                        profile.created = true
                        onSave(profile)
                        dismiss()
                    }
                }
            }
            .onAppear {
                vin = profile.vin.isEmpty ? (engine.vehicleInfo["VIN"] ?? "") : profile.vin
                if let t = profile.tankLitres { tankText = String(format: "%g", t) }
                odoText = whole(carOdometer ?? VehicleStore.shared.profile.odometerKm)
                initialOdoText = odoText
                lastKmText = whole(profile.lastServiceKm)
                everyKmText = whole(profile.serviceEveryKm)
                remindKmText = whole(profile.serviceRemindKm)
                hasServiceDate = profile.lastServiceDate != nil
                serviceDate = profile.lastServiceDate ?? Date()
            }
        }
    }

    private var serviceSection: some View {
        Section {
            HStack {
                Text("Odometer now (\(Units.distUnit))")
                TextField("e.g. 48215", text: $odoText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .disabled(carOdometer != nil)
            }
            HStack {
                Text("Last service at (\(Units.distUnit))")
                TextField("e.g. 45000", text: $lastKmText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
            }
            Toggle("Add the last service date", isOn: $hasServiceDate)
            if hasServiceDate {
                DatePicker("Last service date", selection: $serviceDate, in: ...Date(), displayedComponents: .date)
            }
            HStack {
                Text("Service every (\(Units.distUnit))")
                TextField("10000", text: $everyKmText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
            }
            Picker("Or every", selection: $profile.serviceEveryMonths) {
                Text("Distance only").tag(0)
                ForEach([3, 6, 12, 24], id: \.self) { Text("\($0) months").tag($0) }
            }
            Picker("Or engine hours", selection: $profile.serviceEveryHours) {
                Text("Not used").tag(0.0)
                ForEach([100.0, 150, 200, 250, 300, 500], id: \.self) { Text("Every \(Int($0)) h").tag($0) }
            }
            if let h = VehicleStore.shared.profile.engineHours {
                LabeledContent("Engine hours counted", value: "\(Int(h)) h")
            }
            HStack {
                Text("Remind me (\(Units.distUnit) before)")
                TextField("500", text: $remindKmText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
            }
            Button("I just had a service") {
                lastKmText = odoText
                hasServiceDate = true
                serviceDate = Date()
                justServiced = true
            }
            .disabled(number(odoText) == nil)
            if justServiced {
                TextField("What was done (optional), e.g. oil and filter", text: $serviceNote)
                Text("Saved to the service history when you tap Save.").font(.caption).foregroundStyle(.secondary)
            }
            NavigationLink {
                ServiceLogView()
            } label: {
                LabeledContent("Service history", value: "\(VehicleStore.shared.profile.serviceLog.count)")
            }
        } header: {
            Text("Odometer and service")
        } footer: {
            Text(carOdometer != nil
                 ? "Your car reports its odometer, so it's read from the car. You get a notification when the service is due soon and when it's due, by distance or by date, whichever comes first."
                 : "Your car doesn't report its odometer to the app, so type the reading from your dashboard once. The app then adds the distance you drive with the app connected, so check it now and then and correct it here. You get a notification when the service is due soon and when it's due, by distance or by date, whichever comes first.")
        }
    }

    private func saveService() {
        let latest = VehicleStore.shared.profile
        if odoText.trimmingCharacters(in: .whitespaces).isEmpty {
            profile.odometerKm = nil
        } else if odoText != initialOdoText, carOdometer == nil, let v = kmFrom(odoText) {
            profile.odometerKm = v
            profile.odometerFromCar = false
            profile.odometerUpdated = Date()
        } else {
            // Untouched: keep the newest reading, which may have moved on while this screen was open.
            profile.odometerKm = latest.odometerKm ?? kmFrom(odoText)
            profile.odometerFromCar = latest.odometerFromCar
            profile.odometerUpdated = latest.odometerUpdated
        }
        profile.lastServiceKm = kmFrom(lastKmText)
        profile.engineHours = latest.engineHours
        profile.serviceLog = latest.serviceLog
        if justServiced {
            profile.lastServiceHours = latest.engineHours
            profile.serviceLog.append(ServiceRecord(date: serviceDate, km: profile.lastServiceKm,
                                                    engineHours: latest.engineHours,
                                                    note: serviceNote.isEmpty ? "Service" : serviceNote))
        }
        profile.lastServiceDate = hasServiceDate ? serviceDate : nil
        profile.serviceEveryKm = kmFrom(everyKmText).flatMap { $0 > 0 ? $0 : nil } ?? 10_000
        profile.serviceRemindKm = kmFrom(remindKmText) ?? 500
    }

    private var vinSection: some View {
        Section {
            TextField("17-character VIN", text: $vin)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            if let carVIN = engine.vehicleInfo["VIN"], carVIN != vin {
                Button("Use the VIN read from the car") { vin = carVIN }
            }
            if let o = offline {
                if o.valid {
                    LabeledContent("Maker", value: o.make ?? "Not in the app's list")
                    LabeledContent("Model year", value: o.year.map(String.init) ?? "Unknown")
                    LabeledContent("Check digit", value: o.checkDigitOK ? "Correct" : "Doesn't match (normal for many non-US VINs)")
                    Button("Use maker and year") {
                        if let make = o.make, make != profile.make { profile.make = make; profile.model = "" }
                        if let y = o.year { profile.year = String(y) }
                        profile.vin = vin.uppercased()
                        profile.source = "VIN (offline)"
                    }
                } else if let problem = o.problem {
                    Text(problem).foregroundStyle(.orange)
                }
            }
            Button {
                lookup()
            } label: {
                HStack {
                    Text("Look up online (NHTSA)")
                    if lookingUp { Spacer(); ProgressView() }
                }
            }
            .disabled(offline?.valid != true || lookingUp)
            if let e = lookupError { Text(e).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("From the VIN")
        } footer: {
            Text("Offline, the VIN gives the maker and model year. The online lookup sends only the VIN to NHTSA, the US government's free vehicle database, and fills in model, body, cylinders and drive. It covers cars sold in the US; GCC cars usually decode, but some details can come back empty.")
        }
    }

    private func onlineSection(_ o: VINDecoder.Online) -> some View {
        Section("NHTSA result") {
            LabeledContent("Vehicle", value: [o.year, o.make, o.model, o.trim].filter { !$0.isEmpty }.joined(separator: " "))
            if !o.bodyClass.isEmpty { LabeledContent("Body", value: o.bodyClass) }
            if !o.cylinders.isEmpty { LabeledContent("Cylinders", value: o.cylinders) }
            if !o.drive.isEmpty { LabeledContent("Drive", value: o.drive) }
            if !o.fuel.isEmpty { LabeledContent("Fuel", value: o.fuel) }
            Button("Use these details") {
                if !o.make.isEmpty { profile.make = o.make.capitalized }
                if !o.model.isEmpty { profile.model = o.model }
                if !o.year.isEmpty { profile.year = o.year }
                if let b = VINDecoder.body(from: o.bodyClass) { profile.body = b }
                if let c = Int(o.cylinders), c > 0 { profile.cylinders = c }
                if let d = VINDecoder.drive(from: o.drive) { profile.drive = d }
                profile.vin = vin.uppercased()
                profile.source = "VIN (NHTSA)"
            }
        }
    }

    private func lookup() {
        lookingUp = true
        lookupError = nil
        let code = vin
        Task { @MainActor in
            do {
                let result = try await VINDecoder.online(code)
                if result.make.isEmpty && result.model.isEmpty {
                    lookupError = "NHTSA had no details for this VIN. Choose the vehicle below instead."
                } else {
                    online = result
                }
            } catch {
                lookupError = "Couldn't reach NHTSA. Check the internet connection and try again."
            }
            lookingUp = false
        }
    }
}
