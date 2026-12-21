import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - Driver: two buttons on the Live screen

struct DriverRecordsRow: View {
    @State private var reporting = false
    @State private var showRecords = false
    @ObservedObject private var docs = DriverDocsStore.shared

    var body: some View {
        HStack(spacing: 10) {
            tile(icon: "exclamationmark.bubble.fill", tint: .red, title: "Report", caption: "Issue or accident") { reporting = true }
            tile(icon: "folder.fill", tint: .blue, title: "Documents",
                 caption: docs.dueCount > 0 ? "\(docs.dueCount) need renewing" : "Licence, ID, vehicle",
                 alert: docs.dueCount > 0) { showRecords = true }
        }
        .sheet(isPresented: $reporting) { ReportIncidentView(manager: nil) }
        .sheet(isPresented: $showRecords) { NavigationStack { DriverRecordsView() } }
        .task { await docs.load() }
    }

    private func tile(icon: String, tint: Color, title: String, caption: String, alert: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(tint.gradient, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text(caption).font(.caption2).foregroundStyle(alert ? .orange : .secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(alert ? Color.orange : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

/// The driver's own documents and their vehicle's, with phone reminders.
final class DriverDocsStore: ObservableObject {
    static let shared = DriverDocsStore()
    @Published var docs: [FleetDocument] = []
    @Published var incidents: [Incident] = []
    @Published var error: String?

    var dueCount: Int { docs.filter { $0.state == .soon || $0.state == .expired }.count }

    @MainActor
    func load() async {
        guard let uid = Backend.session?.userID else { return }
        do {
            var filter = "owner_type.eq.driver,driver_id.eq.\(uid)"
            if let v = Account.shared.myVehicle {
                filter = "and(owner_type.eq.driver,driver_id.eq.\(uid)),and(owner_type.eq.vehicle,vehicle_id.eq.\(v.id))"
            } else {
                filter = "and(\(filter))"
            }
            docs = try await Backend.select("documents?select=*&or=(\(filter))&order=expires_on.asc.nullslast", as: FleetDocument.self)
            incidents = try await Backend.select("incidents?select=*&order=happened_at.desc&limit=100", as: Incident.self)
            error = nil
            let vehicleName = Account.shared.myVehicle?.name ?? "your vehicle"
            DocReminders.schedule(docs) { $0.owner_type == "vehicle" ? vehicleName : "you" }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct DriverRecordsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DriverDocsStore.shared
    @ObservedObject private var account = Account.shared
    @State private var tab = 0
    @State private var adding: NewDoc?
    @State private var reporting = false

    var body: some View {
        List {
            Picker("", selection: $tab) {
                Text("Documents").tag(0)
                Text("My reports").tag(1)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if tab == 0 {
                docSection(title: "My documents", owner: "driver", kinds: DocKind.forDriver(),
                           docs: store.docs.filter { $0.owner_type == "driver" })
                if let v = account.myVehicle {
                    docSection(title: v.name, owner: "vehicle", kinds: DocKind.forVehicle(),
                               docs: store.docs.filter { $0.owner_type == "vehicle" })
                }
            } else {
                Section {
                    Button { reporting = true } label: {
                        Label("Report an issue or accident", systemImage: "plus.circle.fill")
                    }
                    if store.incidents.isEmpty {
                        Text("Nothing reported yet.").foregroundStyle(.secondary)
                    }
                    ForEach(store.incidents) { i in
                        NavigationLink { IncidentDetailView(incident: i, store: nil) } label: { IncidentRow(incident: i, subtitle: nil) }
                    }
                }
            }
            if let e = store.error { Text(e).font(.footnote).foregroundStyle(.orange) }
        }
        .navigationTitle(tab == 0 ? "Documents" : "My reports")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .refreshable { await store.load() }
        .task { await store.load() }
        // Everything the form needs is fixed when + is tapped, so the sheet never opens empty.
        .sheet(item: $adding) { n in
            DocumentFormView(fleetID: n.fleetID, ownerType: n.owner, driverID: n.driverID,
                             vehicleID: n.vehicleID, kinds: n.kinds, existing: nil) { Task { await store.load() } }
        }
        .sheet(isPresented: $reporting, onDismiss: { Task { await store.load() } }) { ReportIncidentView(manager: nil) }
    }

    private func docSection(title: String, owner: String, kinds: [DocKind], docs: [FleetDocument]) -> some View {
        Section {
            ForEach(docs) { d in
                NavigationLink { DocumentDetailView(doc: d, ownerName: owner == "driver" ? "You" : title) { Task { await store.load() } } } label: {
                    DocumentRow(doc: d)
                }
            }
            if docs.isEmpty { Text("No documents yet.").foregroundStyle(.secondary) }
        } header: {
            HStack {
                Label(title, systemImage: owner == "driver" ? "person.fill" : "car.fill")
                Spacer()
                Button {
                    guard let v = account.myVehicle else { return }
                    adding = NewDoc(fleetID: v.fleet_id, owner: owner,
                                    driverID: owner == "driver" ? Backend.session?.userID : nil,
                                    vehicleID: owner == "vehicle" ? v.id : nil, kinds: kinds)
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add a document")
                .disabled(account.myVehicle == nil)
            }
        }
    }
}

// MARK: - Reporting an issue or accident

struct ReportIncidentView: View {
    /// Set when a manager reports; nil for a driver reporting their own vehicle.
    let manager: FleetStore?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = Account.shared
    @State private var kind = "issue"
    @State private var title = ""
    @State private var details = ""
    @State private var severity = "medium"
    @State private var happened = Date()
    @State private var location = ""
    @State private var injuries = false
    @State private var otherParty = ""
    @State private var police = ""
    @State private var vehicleID: String?
    @State private var picks: [PhotosPickerItem] = []
    @State private var photos: [UIImage] = []
    @State private var saving = false
    @State private var error: String?
    @State private var done = false

    private var fleetID: String? { manager?.fleet?.id ?? account.myVehicle?.fleet_id }

    var body: some View {
        NavigationStack {
            if done {
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 80)).foregroundStyle(.green)
                    Text("Report sent").font(.title.bold())
                    Text(manager == nil ? "Your fleet manager can see it now and will follow up." : "Saved to the fleet's records.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                }
                .padding()
            } else {
                form
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    kindCard("issue", "Issue", "wrench.and.screwdriver.fill", .orange)
                    kindCard("accident", "Accident", "car.side.rear.and.collision.and.car.side.front", .red)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if kind == "accident" {
                Section {
                    Label("If anyone is hurt, call the emergency number first (\(RegionStore.shared.country.emergency)).",
                          systemImage: "cross.case.fill")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            Section("What happened") {
                TextField(kind == "accident" ? "Short title, e.g. Rear bumper hit at a signal" : "Short title, e.g. AC not cooling", text: $title)
                TextField("Details", text: $details, axis: .vertical).lineLimit(3...8)
                Picker("How serious", selection: $severity) {
                    Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high")
                }
                .pickerStyle(.segmented)
                DatePicker("When", selection: $happened, in: ...Date())
                TextField("Where (street, area)", text: $location)
            }
            if let manager {
                Section("Vehicle") {
                    Picker("Vehicle", selection: $vehicleID) {
                        Text("None").tag(String?.none)
                        ForEach(manager.vehicles) { v in Text(v.name).tag(Optional(v.id)) }
                    }
                }
            } else if let v = account.myVehicle {
                Section("Vehicle") { LabeledContent("Vehicle", value: v.name) }
            }
            if kind == "accident" {
                Section("Accident details") {
                    Toggle("Someone was injured", isOn: $injuries)
                    TextField("Other vehicle or person (plate, name, phone)", text: $otherParty, axis: .vertical)
                    TextField("Police report number", text: $police)
                }
            }
            Section {
                PhotosPicker(selection: $picks, maxSelectionCount: 6, matching: .images) {
                    Label(photos.isEmpty ? "Add photos" : "Change photos (\(photos.count))", systemImage: "camera.fill")
                }
                if !photos.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(photos.indices, id: \.self) { i in
                                Image(uiImage: photos[i]).resizable().scaledToFill()
                                    .frame(width: 70, height: 70).clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            } header: {
                Text("Photos")
            } footer: {
                Text("Up to 6 photos: the damage, both vehicles, the plates and the place.")
            }
            if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
        }
        .navigationTitle(kind == "accident" ? "Report an accident" : "Report an issue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else {
                    Button("Send") { Task { await send() } }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || fleetID == nil)
                }
            }
        }
        .onChange(of: picks) { _, items in
            Task {
                var out: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { out.append(img) }
                }
                photos = out
            }
        }
        .onAppear { if manager == nil { vehicleID = account.myVehicle?.id } }
    }

    private func kindCard(_ value: String, _ label: String, _ icon: String, _ tint: Color) -> some View {
        Button { withAnimation(.spring(duration: 0.3)) { kind = value } } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title)
                Text(label).font(.headline)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
            .foregroundStyle(kind == value ? .white : tint)
            .background(kind == value ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.12)),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    @MainActor private func send() async {
        guard let fleetID, let uid = Backend.session?.userID else { return }
        saving = true
        defer { saving = false }
        do {
            var paths: [String] = []
            for p in photos {
                if let data = p.uploadJPEG() {
                    paths.append(try await Backend.uploadFile(fleetID: fleetID, data: data, ext: "jpg", contentType: "image/jpeg"))
                }
            }
            let driver: String? = manager == nil ? uid : manager?.vehicles.first(where: { $0.id == vehicleID })?.driver_id
            struct Row: Encodable {
                let fleet_id: String; let vehicle_id: String?; let reported_by: String; let driver_id: String?
                let kind: String; let title: String; let description: String; let severity: String
                let happened_at: Date; let location: String; let injuries: Bool; let other_party: String
                let police_report: String; let odometer_km: Double?; let photos: [String]
            }
            let row = Row(fleet_id: fleetID, vehicle_id: vehicleID, reported_by: uid, driver_id: driver, kind: kind,
                          title: title.trimmingCharacters(in: .whitespaces), description: details, severity: severity,
                          happened_at: happened, location: location, injuries: kind == "accident" && injuries,
                          other_party: kind == "accident" ? otherParty : "", police_report: kind == "accident" ? police : "",
                          odometer_km: manager == nil ? VehicleStore.shared.profile.odometerKm : nil, photos: paths)
            try await Backend.insert("incidents", [row])
            if manager == nil {
                FleetSync.shared.sendAlert(level: severity == "high" || kind == "accident" ? .danger : .warning,
                                           message: (kind == "accident" ? "Accident reported: " : "Issue reported: ") + row.title,
                                           advice: details)
            }
            if let manager, let f = manager.fleet { await manager.load(f) }
            withAnimation { done = true }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct IncidentRow: View {
    let incident: Incident
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: incident.icon).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(incident.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(incident.title).font(.subheadline.bold()).lineLimit(1)
                Text([subtitle, incident.happened_at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(incident.statusTitle).font(.caption2.bold())
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(incident.statusColor.opacity(0.15), in: Capsule()).foregroundStyle(incident.statusColor)
        }
    }
}

struct IncidentDetailView: View {
    let incident: Incident
    /// The manager's store; nil for a driver, who can read but not change the status.
    let store: FleetStore?
    @State private var status = "open"
    @State private var note = ""
    @State private var saved: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Type", value: incident.isAccident ? "Accident" : "Issue")
                LabeledContent("How serious", value: incident.severity.capitalized)
                LabeledContent("When", value: incident.happened_at.formatted(date: .abbreviated, time: .shortened))
                if !incident.location.isEmpty { LabeledContent("Where", value: incident.location) }
                if let store, let v = incident.vehicle_id.flatMap({ id in store.vehicles.first { $0.id == id } }) {
                    LabeledContent("Vehicle", value: v.name)
                }
                if let store, let d = incident.driver_id.flatMap({ store.drivers[$0] }) { LabeledContent("Driver", value: d) }
                if let o = incident.odometer_km { LabeledContent("Odometer", value: Units.distText(o)) }
            } header: {
                Label(incident.title, systemImage: incident.icon)
            }
            if !incident.description.isEmpty { Section("Details") { Text(incident.description) } }
            if incident.isAccident {
                Section("Accident") {
                    LabeledContent("Injuries", value: incident.injuries ? "Yes" : "No")
                    if !incident.other_party.isEmpty { LabeledContent("Other party", value: incident.other_party) }
                    if !incident.police_report.isEmpty { LabeledContent("Police report", value: incident.police_report) }
                }
            }
            if !incident.photos.isEmpty {
                Section("Photos") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
                        ForEach(incident.photos, id: \.self) { p in
                            StoredImage(path: p).frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            Section("Follow-up") {
                if store != nil {
                    Picker("Status", selection: $status) {
                        Text("Open").tag("open"); Text("Being handled").tag("in_progress"); Text("Resolved").tag("resolved")
                    }
                    TextField("Note for the driver and the record", text: $note, axis: .vertical).lineLimit(2...6)
                    Button("Save") { Task { await save() } }
                    if let saved { Text(saved).font(.footnote).foregroundStyle(.secondary) }
                } else {
                    LabeledContent("Status", value: incident.statusTitle)
                    if !incident.manager_note.isEmpty { Text(incident.manager_note) }
                }
            }
        }
        .navigationTitle(incident.isAccident ? "Accident" : "Issue")
        .onAppear { status = incident.status; note = incident.manager_note }
    }

    @MainActor private func save() async {
        do {
            try await Backend.update("incidents?id=eq.\(incident.id)", ["status": status, "manager_note": note])
            saved = "Saved."
            if let store, let f = store.fleet { await store.load(f) }
        } catch { saved = error.localizedDescription }
    }
}

// MARK: - Documents

struct DocumentRow: View {
    let doc: FleetDocument
    var owner: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: doc.docKind.icon).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(doc.docKind.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.name).font(.subheadline.bold())
                Text([owner, doc.stateText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(doc.state == .ok || doc.state == .none ? .secondary : doc.stateColor)
            }
            Spacer()
            if doc.file_path != nil { Image(systemName: "paperclip").foregroundStyle(.secondary) }
            Circle().fill(doc.stateColor).frame(width: 10, height: 10)
        }
    }
}

/// What a new document is for, worked out when + is tapped.
struct NewDoc: Identifiable {
    let id = UUID()
    let fleetID: String
    let owner: String
    let driverID: String?
    let vehicleID: String?
    let kinds: [DocKind]
}

struct DocumentFormView: View {
    let fleetID: String
    let ownerType: String
    let driverID: String?
    let vehicleID: String?
    let kinds: [DocKind]
    let existing: FleetDocument?
    var saved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    @State private var kind: DocKind = .other
    @State private var title = ""
    @State private var number = ""
    @State private var hasIssued = false
    @State private var issued = Date()
    @State private var hasExpiry = true
    @State private var expires = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var remind = 30
    @State private var note = ""
    @State private var photo: PhotosPickerItem?
    @State private var fileData: Data?
    @State private var fileExt = "jpg"
    @State private var fileType = "image/jpeg"
    @State private var importing = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Document") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 8) {
                        ForEach(kinds) { k in
                            Button { kind = k } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: k.icon).font(.title3)
                                    Text(k.title).font(.caption2).multilineTextAlignment(.center).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, minHeight: 64)
                                .foregroundStyle(kind == k ? .white : k.tint)
                                .background(kind == k ? AnyShapeStyle(k.tint.gradient) : AnyShapeStyle(k.tint.opacity(0.12)),
                                            in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                    if kind == .other || kind == .permit {
                        TextField("Name of the document", text: $title)
                    }
                    TextField("Number (optional)", text: $number).autocorrectionDisabled()
                }
                Section("Dates") {
                    Toggle("Has an issue date", isOn: $hasIssued)
                    if hasIssued { DatePicker("Issued", selection: $issued, displayedComponents: .date) }
                    Toggle("Has an expiry date", isOn: $hasExpiry)
                    if hasExpiry {
                        DatePicker("Expires", selection: $expires, displayedComponents: .date)
                        Picker("Remind me", selection: $remind) {
                            Text("1 week before").tag(7); Text("2 weeks before").tag(14)
                            Text("1 month before").tag(30); Text("2 months before").tag(60); Text("3 months before").tag(90)
                        }
                    }
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) { Label("Add a photo of it", systemImage: "camera.fill") }
                    Button { importing = true } label: { Label("Add a PDF", systemImage: "doc.richtext") }
                    if fileData != nil {
                        Label(fileExt == "pdf" ? "PDF ready to save" : "Photo ready to save", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if existing?.file_path != nil {
                        Label("A file is already saved", systemImage: "paperclip").foregroundStyle(.secondary)
                    }
                } header: { Text("Copy of the document") }
                Section { TextField("Note", text: $note, axis: .vertical).lineLimit(1...4) }
                if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
            }
            .navigationTitle(existing == nil ? "Add a document" : "Edit document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Save") { Task { await save() } } }
                }
            }
            .onChange(of: photo) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        fileData = img.uploadJPEG(maxSide: 2200); fileExt = "jpg"; fileType = "image/jpeg"
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    if data.count > 10_000_000 { error = "That PDF is over 10 MB." } else {
                        fileData = data; fileExt = "pdf"; fileType = "application/pdf"
                    }
                }
            }
            .onAppear(perform: fill)
        }
    }

    private func fill() {
        kind = kinds.first ?? .other
        guard let d = existing else { return }
        kind = d.docKind
        title = d.title
        number = d.number
        note = d.note
        remind = d.remind_days
        if let i = d.issued_on.flatMap({ DocDates.parse($0) }) { hasIssued = true; issued = i }
        if let e = d.expiry { hasExpiry = true; expires = e } else { hasExpiry = false }
    }

    @MainActor private func save() async {
        saving = true
        defer { saving = false }
        do {
            var path = existing?.file_path
            if let fileData {
                path = try await Backend.uploadFile(fleetID: fleetID, data: fileData, ext: fileExt, contentType: fileType)
                if let old = existing?.file_path { await Backend.deleteFile(old) }
            }
            var fields: [String: Any] = [
                "kind": kind.rawValue, "title": (kind == .other || kind == .permit) ? title : "", "number": number,
                "issued_on": hasIssued ? DocDates.string(issued) : NSNull(),
                "expires_on": hasExpiry ? DocDates.string(expires) : NSNull(),
                "remind_days": remind, "note": note, "file_path": path ?? NSNull(),
            ]
            if let existing {
                try await Backend.update("documents?id=eq.\(existing.id)", fields)
            } else {
                fields["fleet_id"] = fleetID
                fields["owner_type"] = ownerType
                fields["driver_id"] = driverID ?? NSNull()
                fields["vehicle_id"] = vehicleID ?? NSNull()
                fields["created_by"] = Backend.session?.userID ?? NSNull()
                try await Backend.insertFields("documents", fields)
            }
            saved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct DocumentDetailView: View {
    let doc: FleetDocument
    let ownerName: String
    var changed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var fileData: Data?
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                LabeledContent("For", value: ownerName)
                if !doc.number.isEmpty { LabeledContent("Number", value: doc.number) }
                if let i = doc.issued_on.flatMap({ DocDates.parse($0) }) {
                    LabeledContent("Issued", value: i.formatted(date: .abbreviated, time: .omitted))
                }
                if let e = doc.expiry { LabeledContent("Expires", value: e.formatted(date: .abbreviated, time: .omitted)) }
                Label(doc.stateText, systemImage: doc.state == .expired ? "exclamationmark.triangle.fill" : "calendar")
                    .foregroundStyle(doc.stateColor)
                if doc.expiry != nil { LabeledContent("Reminder", value: "\(doc.remind_days) days before") }
                if !doc.note.isEmpty { Text(doc.note) }
            } header: {
                Label(doc.name, systemImage: doc.docKind.icon)
            }
            if let path = doc.file_path {
                Section("Copy") {
                    if path.hasSuffix(".pdf") {
                        if let fileData {
                            PDFPreview(data: fileData).frame(height: 420)
                        } else {
                            ProgressView().task { fileData = try? await Backend.downloadFile(path) }
                        }
                    } else {
                        StoredImage(path: path).frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            Section {
                Button("Edit") { editing = true }
                Button("Delete document", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(doc.name)
        .sheet(isPresented: $editing) {
            DocumentFormView(fleetID: doc.fleet_id ?? "", ownerType: doc.owner_type, driverID: doc.driver_id,
                             vehicleID: doc.vehicle_id,
                             kinds: doc.owner_type == "driver" ? DocKind.forDriver() : DocKind.forVehicle(),
                             existing: doc) { changed(); dismiss() }
        }
        .confirmationDialog("Delete \(doc.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    try? await Backend.delete("documents?id=eq.\(doc.id)")
                    if let p = doc.file_path { await Backend.deleteFile(p) }
                    changed()
                    dismiss()
                }
            }
        } message: { Text("This removes the document and its saved copy. It can't be undone.") }
    }
}

struct PDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.document = PDFDocument(data: data)
        return v
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

// MARK: - Manager tabs

struct FleetIncidentsView: View {
    @ObservedObject var store: FleetStore
    @State private var reporting = false
    @State private var filter = "open"

    private var shown: [Incident] {
        store.incidents.filter { filter == "all" || (filter == "open" ? $0.status != "resolved" : $0.status == "resolved") }
    }

    var body: some View {
        List {
            Picker("", selection: $filter) {
                Text("Open").tag("open"); Text("Resolved").tag("resolved"); Text("All").tag("all")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            if shown.isEmpty { Text("Nothing here.").foregroundStyle(.secondary) }
            ForEach(shown) { i in
                NavigationLink { IncidentDetailView(incident: i, store: store) } label: {
                    IncidentRow(incident: i, subtitle: i.vehicle_id.flatMap { id in store.vehicles.first { $0.id == id }?.name }
                                ?? i.driver_id.flatMap { store.drivers[$0] })
                }
            }
        }
        .navigationTitle("Incidents")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { reporting = true } label: { Image(systemName: "plus") }.accessibilityLabel("Report an incident")
            }
        }
        .refreshable { if let f = store.fleet { await store.load(f) } }
        .sheet(isPresented: $reporting) { ReportIncidentView(manager: store) }
    }
}

struct FleetDocumentsView: View {
    @ObservedObject var store: FleetStore
    @State private var tab = 0

    struct AddTarget: Identifiable { let id: String; let owner: String; let name: String }
    @State private var adding2: NewDoc?

    private var due: [FleetDocument] { store.documents.filter { $0.state == .soon || $0.state == .expired } }

    var body: some View {
        List {
            if !due.isEmpty {
                Section {
                    ForEach(due) { d in link(d) }
                } header: {
                    Label("Need renewing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            Picker("", selection: $tab) { Text("Drivers").tag(0); Text("Vehicles").tag(1) }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            if tab == 0 {
                ForEach(store.people.filter { $0.role == "driver" }) { p in
                    group(title: p.name.isEmpty ? "Driver" : p.name, icon: "person.fill",
                          docs: store.documents.filter { $0.owner_type == "driver" && $0.driver_id == p.id },
                          target: AddTarget(id: p.id, owner: "driver", name: p.name))
                }
                if store.people.filter({ $0.role == "driver" }).isEmpty {
                    Text("Add drivers in Manage first.").foregroundStyle(.secondary)
                }
            } else {
                ForEach(store.vehicles) { v in
                    group(title: v.name, icon: "car.fill",
                          docs: store.documents.filter { $0.owner_type == "vehicle" && $0.vehicle_id == v.id },
                          target: AddTarget(id: v.id, owner: "vehicle", name: v.name))
                }
            }
        }
        .navigationTitle("Documents")
        .refreshable { if let f = store.fleet { await store.load(f) } }
        .sheet(item: $adding2) { n in
            DocumentFormView(fleetID: n.fleetID, ownerType: n.owner, driverID: n.driverID,
                             vehicleID: n.vehicleID, kinds: n.kinds, existing: nil) {
                Task { if let f = store.fleet { await store.load(f) } }
            }
        }
    }

    private func group(title: String, icon: String, docs: [FleetDocument], target: AddTarget) -> some View {
        Section {
            ForEach(docs) { d in link(d) }
            if docs.isEmpty { Text("No documents yet.").font(.footnote).foregroundStyle(.secondary) }
        } header: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Button {
                    guard let f = store.fleet else { return }
                    adding2 = NewDoc(fleetID: f.id, owner: target.owner,
                                     driverID: target.owner == "driver" ? target.id : nil,
                                     vehicleID: target.owner == "vehicle" ? target.id : nil,
                                     kinds: target.owner == "driver" ? DocKind.forDriver() : DocKind.forVehicle())
                } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                .buttonStyle(.borderless)
                    .accessibilityLabel("Add a document for \(title)")
            }
        }
    }

    private func link(_ d: FleetDocument) -> some View {
        NavigationLink {
            DocumentDetailView(doc: d, ownerName: store.ownerName(d)) { Task { if let f = store.fleet { await store.load(f) } } }
        } label: {
            DocumentRow(doc: d, owner: store.ownerName(d))
        }
    }
}

// MARK: - Attendance from check-ins and check-outs

struct AttendanceShift: Identifiable {
    let id: String
    let driverID: String
    let vehicleID: String
    let checkIn: Date?
    let checkOut: Date?
    let problems: Int

    var minutes: Int? {
        guard let a = checkIn, let b = checkOut else { return nil }
        return max(0, Int(b.timeIntervalSince(a) / 60))
    }
    var day: Date { Calendar.current.startOfDay(for: checkIn ?? checkOut ?? Date()) }

    /// Pairs each check-in with the same driver's next check-out (within 20 hours).
    static func build(_ checks: [FleetCheck]) -> [AttendanceShift] {
        var out: [AttendanceShift] = []
        let byDriver = Dictionary(grouping: checks.filter { $0.driver_id != nil }, by: { $0.driver_id! })
        for (driver, list) in byDriver {
            var open: FleetCheck?
            for c in list.sorted(by: { $0.created_at < $1.created_at }) {
                if c.vehicleKind == .checkIn {
                    if let o = open {
                        out.append(.init(id: o.id, driverID: driver, vehicleID: o.vehicle_id, checkIn: o.created_at, checkOut: nil, problems: o.issue_count))
                    }
                    open = c
                } else if let o = open, c.created_at.timeIntervalSince(o.created_at) < 20 * 3600 {
                    out.append(.init(id: o.id, driverID: driver, vehicleID: o.vehicle_id, checkIn: o.created_at, checkOut: c.created_at,
                                     problems: o.issue_count + c.issue_count))
                    open = nil
                } else {
                    out.append(.init(id: c.id, driverID: driver, vehicleID: c.vehicle_id, checkIn: nil, checkOut: c.created_at, problems: c.issue_count))
                }
            }
            if let o = open {
                out.append(.init(id: o.id, driverID: driver, vehicleID: o.vehicle_id, checkIn: o.created_at, checkOut: nil, problems: o.issue_count))
            }
        }
        return out.sorted { ($0.checkIn ?? $0.checkOut ?? .distantPast) > ($1.checkIn ?? $1.checkOut ?? .distantPast) }
    }
}

struct AttendanceView: View {
    @ObservedObject var store: FleetStore
    @State private var from = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var to = Date()
    @State private var shifts: [AttendanceShift] = []
    @State private var driver: String?
    @State private var loading = false
    @State private var error: String?

    private var shown: [AttendanceShift] { shifts.filter { driver == nil || $0.driverID == driver } }

    var body: some View {
        List {
            Section {
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
                Picker("Driver", selection: $driver) {
                    Text("All drivers").tag(String?.none)
                    ForEach(store.people.filter { $0.role == "driver" }) { p in Text(p.name.isEmpty ? "Driver" : p.name).tag(Optional(p.id)) }
                }
            }
            Section("Summary") {
                let ids = Array(Set(shown.map(\.driverID))).sorted { name($0) < name($1) }
                if ids.isEmpty { Text(loading ? "Loading…" : "No check-ins in these dates.").foregroundStyle(.secondary) }
                ForEach(ids, id: \.self) { id in
                    let mine = shown.filter { $0.driverID == id }
                    let days = Set(mine.map(\.day)).count
                    let total = mine.compactMap(\.minutes).reduce(0, +)
                    let missing = mine.filter { $0.checkOut == nil || $0.checkIn == nil }.count
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name(id)).font(.headline)
                        HStack(spacing: 14) {
                            stat("\(days)", "days")
                            stat(ShiftCard.duration(Double(total) * 60), "worked")
                            stat(days > 0 ? ShiftCard.duration(Double(total) * 60 / Double(days)) : "–", "a day")
                            if missing > 0 { stat("\(missing)", "missing check", .orange) }
                        }
                    }
                }
            }
            Section("Days") {
                ForEach(shown) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(name(s.driverID)) · \(s.day.formatted(date: .abbreviated, time: .omitted))").font(.subheadline.bold())
                            Text("\(time(s.checkIn)) to \(time(s.checkOut)) · \(vehicleName(s.vehicleID))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let m = s.minutes {
                            Text(ShiftCard.duration(Double(m) * 60)).font(.caption.bold())
                        } else {
                            Text(s.checkOut == nil ? "No check-out" : "No check-in").font(.caption.bold()).foregroundStyle(.orange)
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
        }
        .navigationTitle("Attendance")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: csvFile(), preview: SharePreview("Attendance spreadsheet")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(shown.isEmpty)
            }
        }
        .task(id: "\(from)\(to)") { await load() }
    }

    private func stat(_ v: String, _ label: String, _ tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.subheadline.bold().monospacedDigit()).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func name(_ id: String) -> String { store.drivers[id] ?? "Driver" }
    private func vehicleName(_ id: String) -> String { store.vehicles.first { $0.id == id }?.name ?? "Vehicle" }
    private func time(_ d: Date?) -> String { d?.formatted(date: .omitted, time: .shortened) ?? "–" }

    @MainActor private func load() async {
        let ids = store.vehicles.map(\.id).joined(separator: ",")
        guard !ids.isEmpty else { shifts = []; return }
        loading = true
        defer { loading = false }
        let start = Calendar.current.startOfDay(for: from)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to)) ?? to
        do {
            let checks = try await Backend.select(
                "vehicle_checks?select=*&vehicle_id=in.(\(ids))&created_at=gte.\(start.formatted(.iso8601))&created_at=lt.\(end.formatted(.iso8601))&order=created_at",
                as: FleetCheck.self)
            shifts = AttendanceShift.build(checks)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func csvFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("carlume-attendance.csv")
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        var rows = ["date,driver,vehicle,check_in,check_out,hours,problems_reported"]
        for s in shown.reversed() {
            let cells = [df.string(from: s.day), name(s.driverID), vehicleName(s.vehicleID),
                         s.checkIn.map { tf.string(from: $0) } ?? "", s.checkOut.map { tf.string(from: $0) } ?? "",
                         s.minutes.map { String(format: "%.2f", Double($0) / 60) } ?? "", "\(s.problems)"]
            rows.append(cells.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ","))
        }
        try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
