import Foundation
import Combine

/// Whose data is on screen: a guest, or a signed-in account. Each has its own vehicles and
/// trips, so a guest never sees (or changes) an account's cars, and the other way round.
enum DataScope {
    static let guest = "guest"
    private(set) static var current: String = initial()

    private static func initial() -> String {
        if UserDefaults.standard.bool(forKey: "account.solo") { return guest }
        if let id = Backend.session?.userID { return "user." + id }
        return guest
    }

    static func activate(_ scope: String) {
        guard scope != current else { return }
        current = scope
        VehicleStore.shared.reloadForScope()
        MonitorEngine.shared.trips.reloadForScope()
    }
}

/// The saved vehicles for whoever is using the app (see DataScope), and the one in use now.
/// The Live tab, the 3D car tab and Settings all show the active one.
final class VehicleStore: ObservableObject {
    static let shared = VehicleStore()

    private struct Garage: Codable {
        var vehicles: [VehicleProfile] = []
        var activeID: UUID?
    }

    @Published private(set) var vehicles: [VehicleProfile] = []
    @Published var profile: VehicleProfile = VehicleProfile() {
        didSet {
            if profile.id != oldValue.id || profile.created != oldValue.created {
                NotificationCenter.default.post(name: .carlumeVehicleChanged, object: nil)
            }
            guard !loading else { return }
            if let i = vehicles.firstIndex(where: { $0.id == profile.id }) {
                vehicles[i] = profile
            } else if profile.created {
                vehicles.append(profile)
            }
            save()
            if profile.serviceDateKey != oldValue.serviceDateKey { ServiceReminder.scheduleDateReminder(for: profile) }
        }
    }
    private var loading = false

    init() { reloadForScope() }

    /// What learned history (warm-up, running temperature, battery) is kept under: the
    /// vehicle in use, or one shared slot per account when no vehicle is set up.
    var learningKey: String { "." + (profile.created ? profile.id.uuidString : DataScope.current + ".none") }

    private static func key(_ scope: String) -> String { "garage." + scope }

    func reloadForScope() {
        loading = true
        defer { loading = false }
        let scope = DataScope.current
        var garage = Garage()
        if let data = UserDefaults.standard.data(forKey: Self.key(scope)),
           let g = try? JSONDecoder().decode(Garage.self, from: data) {
            garage = g
        } else if scope != DataScope.guest, !UserDefaults.standard.bool(forKey: "vehicleProfile.claimed"),
                  let data = UserDefaults.standard.data(forKey: VehicleProfile.storageKey),
                  let old = try? JSONDecoder().decode(VehicleProfile.self, from: data) {
            // The one vehicle saved before accounts had their own: it belongs to the first account.
            garage = Garage(vehicles: old.created ? [old] : [], activeID: old.created ? old.id : nil)
            UserDefaults.standard.set(true, forKey: "vehicleProfile.claimed")
            if let d = try? JSONEncoder().encode(garage) { UserDefaults.standard.set(d, forKey: Self.key(scope)) }
        }
        vehicles = garage.vehicles
        profile = garage.vehicles.first { $0.id == garage.activeID } ?? garage.vehicles.first ?? VehicleProfile()
    }

    private func save() {
        let garage = Garage(vehicles: vehicles, activeID: profile.created ? profile.id : vehicles.first?.id)
        if let d = try? JSONEncoder().encode(garage) { UserDefaults.standard.set(d, forKey: Self.key(DataScope.current)) }
    }

    /// Makes another saved vehicle the one in use.
    func activate(_ id: UUID) {
        guard let v = vehicles.first(where: { $0.id == id }), v.id != profile.id else { return }
        profile = v
        ServiceReminder.scheduleDateReminder(for: v)
    }

    /// Removes a saved vehicle. If it was in use, the next one takes its place.
    func remove(_ id: UUID) {
        vehicles.removeAll { $0.id == id }
        if profile.id == id {
            loading = true
            profile = vehicles.first ?? VehicleProfile()
            loading = false
            ServiceReminder.scheduleDateReminder(for: profile)
        }
        save()
    }

    /// When the car itself reports a VIN that belongs to another saved vehicle, switch to it.
    func carReported(vin: String) {
        let v = vin.uppercased()
        guard v.count == 17, profile.vin.uppercased() != v,
              let match = vehicles.first(where: { $0.vin.uppercased() == v }) else { return }
        activate(match.id)
    }
}

/// What the 3D view draws: body shape, engine layout and drive.
/// Comes from the VIN (read from the car, or typed) or from a manual choice.
struct VehicleProfile: Codable, Equatable, Identifiable {
    enum Body: String, Codable, CaseIterable, Identifiable {
        case suv = "SUV", sedan = "Sedan", hatchback = "Hatchback", pickup = "Pickup", van = "Van / minivan"
        var id: String { rawValue }
    }
    enum Drive: String, Codable, CaseIterable, Identifiable {
        case fwd = "Front-wheel drive", rwd = "Rear-wheel drive", awd = "All-wheel / 4x4"
        var id: String { rawValue }
    }

    var id = UUID()
    var make = ""
    var model = ""
    var year = ""
    var body: Body = .suv
    var cylinders = 6
    var drive: Drive = .awd
    var vin = ""
    var source = "Default"      // "Default", "Your choice", "VIN (offline)", "VIN (NHTSA)"
    var name = ""               // the user's own name for it, e.g. "My Acadia"
    var created = false         // true once the user saves it in Settings or the 3D car tab
    var tankLitres: Double?     // optional, to show roughly how many litres are left

    // Odometer and service (see ServiceTracker.swift)
    var odometerKm: Double?         // latest reading: from the car (PID A6) or typed and then counted from speed
    var odometerFromCar = false     // true when the car itself reports its odometer
    var odometerUpdated: Date?
    var lastServiceKm: Double?
    var lastServiceDate: Date?
    var serviceEveryKm: Double = 10_000
    var serviceEveryMonths = 12     // 0 = by distance only
    var serviceRemindKm: Double = 500
    var engineHours: Double?        // counted by the app while the engine runs and it's connected
    var lastServiceHours: Double?
    var serviceEveryHours: Double = 0   // 0 = not by engine hours
    var serviceLog: [ServiceRecord] = []

    var title: String { [year, make, model].filter { !$0.isEmpty }.joined(separator: " ") }
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { return n }
        return model.isEmpty ? (make.isEmpty ? "My car" : make) : model
    }

    init() {}

    // Written by hand so a profile saved by an older version (without the newer fields) still loads.
    enum CodingKeys: String, CodingKey {
        case id, make, model, year, body, cylinders, drive, vin, source, name, created, tankLitres
        case odometerKm, odometerFromCar, odometerUpdated, lastServiceKm, lastServiceDate
        case serviceEveryKm, serviceEveryMonths, serviceRemindKm
        case engineHours, lastServiceHours, serviceEveryHours, serviceLog
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        make = try c.decodeIfPresent(String.self, forKey: .make) ?? make
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? model
        year = try c.decodeIfPresent(String.self, forKey: .year) ?? year
        body = (try? c.decodeIfPresent(Body.self, forKey: .body)) ?? body
        cylinders = try c.decodeIfPresent(Int.self, forKey: .cylinders) ?? cylinders
        drive = (try? c.decodeIfPresent(Drive.self, forKey: .drive)) ?? drive
        vin = try c.decodeIfPresent(String.self, forKey: .vin) ?? vin
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? source
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        created = try c.decodeIfPresent(Bool.self, forKey: .created) ?? false
        tankLitres = try c.decodeIfPresent(Double.self, forKey: .tankLitres)
        odometerKm = try c.decodeIfPresent(Double.self, forKey: .odometerKm)
        odometerFromCar = try c.decodeIfPresent(Bool.self, forKey: .odometerFromCar) ?? false
        odometerUpdated = try c.decodeIfPresent(Date.self, forKey: .odometerUpdated)
        lastServiceKm = try c.decodeIfPresent(Double.self, forKey: .lastServiceKm)
        lastServiceDate = try c.decodeIfPresent(Date.self, forKey: .lastServiceDate)
        serviceEveryKm = try c.decodeIfPresent(Double.self, forKey: .serviceEveryKm) ?? serviceEveryKm
        serviceEveryMonths = try c.decodeIfPresent(Int.self, forKey: .serviceEveryMonths) ?? serviceEveryMonths
        serviceRemindKm = try c.decodeIfPresent(Double.self, forKey: .serviceRemindKm) ?? serviceRemindKm
        engineHours = try c.decodeIfPresent(Double.self, forKey: .engineHours)
        lastServiceHours = try c.decodeIfPresent(Double.self, forKey: .lastServiceHours)
        serviceEveryHours = try c.decodeIfPresent(Double.self, forKey: .serviceEveryHours) ?? 0
        serviceLog = (try? c.decodeIfPresent([ServiceRecord].self, forKey: .serviceLog)) ?? []
    }

    static let storageKey = "vehicleProfile"

    static func load() -> VehicleProfile {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let p = try? JSONDecoder().decode(VehicleProfile.self, from: data) else { return VehicleProfile() }
        return p
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }
}

/// VIN decoding.
/// Offline: checks the VIN's format and check digit, and reads the maker (first 3
/// characters) and model year (10th character). That's all a VIN reliably says without
/// the maker's own tables.
/// Online (only when you tap "Look up online"): asks NHTSA's free vPIC decoder for model,
/// body type, cylinders and drive. vPIC covers cars sold in the US; GCC-spec GM cars
/// usually decode, but some fields can come back empty.
enum VINDecoder {
    struct Offline {
        let valid: Bool
        let checkDigitOK: Bool
        let make: String?
        let year: Int?
        let problem: String?
    }

    static let makers: [String: String] = [
        "1GK": "GMC", "1GT": "GMC", "2GK": "GMC", "3GK": "GMC", "3GT": "GMC",
        "1G1": "Chevrolet", "1GC": "Chevrolet", "1GN": "Chevrolet", "2G1": "Chevrolet", "3GN": "Chevrolet", "3G1": "Chevrolet",
        "KL7": "Chevrolet", "KL1": "Chevrolet",
        "1G6": "Cadillac", "1GY": "Cadillac", "1G4": "Buick", "5GA": "Buick", "LRB": "Buick",
        "1FA": "Ford", "1FM": "Ford", "1FT": "Ford", "1FD": "Ford", "3FA": "Ford",
        "1C4": "Chrysler / Jeep / Dodge", "1C6": "Ram", "2C3": "Chrysler / Dodge", "1J4": "Jeep",
        "JTD": "Toyota", "JTE": "Toyota", "JTM": "Toyota", "JTN": "Toyota", "JT2": "Toyota", "4T1": "Toyota", "5TD": "Toyota",
        "JN1": "Nissan", "JN8": "Nissan", "5N1": "Nissan", "1N4": "Nissan",
        "JHM": "Honda", "1HG": "Honda", "5FN": "Honda", "SHH": "Honda",
        "KMH": "Hyundai", "5NP": "Hyundai", "KNA": "Kia", "KND": "Kia", "5XY": "Kia",
        "JM1": "Mazda", "JM3": "Mazda", "JF1": "Subaru", "JF2": "Subaru", "JA4": "Mitsubishi", "JMB": "Mitsubishi",
        "WBA": "BMW", "WBS": "BMW", "5UX": "BMW", "WDD": "Mercedes-Benz", "WDC": "Mercedes-Benz", "W1K": "Mercedes-Benz",
        "WVW": "Volkswagen", "WVG": "Volkswagen", "WAU": "Audi", "WP0": "Porsche", "WP1": "Porsche",
        "SAL": "Land Rover", "SAJ": "Jaguar", "YV1": "Volvo", "YV4": "Volvo", "5YJ": "Tesla", "7SA": "Tesla",
        "MAL": "Hyundai (India)", "MA3": "Suzuki (India)", "LVS": "Ford (China)",
    ]

    private static let yearChars = Array("ABCDEFGHJKLMNPRSTVWXY123456789")

    static func offline(_ raw: String) -> Offline {
        let vin = raw.uppercased().trimmingCharacters(in: .whitespaces)
        let chars = Array(vin)
        guard chars.count == 17 else {
            return Offline(valid: false, checkDigitOK: false, make: nil, year: nil, problem: "A VIN has 17 characters; this has \(chars.count).")
        }
        if chars.contains(where: { "IOQ".contains($0) }) || !chars.allSatisfy({ $0.isLetter || $0.isNumber }) {
            return Offline(valid: false, checkDigitOK: false, make: nil, year: nil, problem: "VINs never use I, O or Q, or symbols.")
        }
        let wmi = String(chars[0..<3])
        let make = makers[wmi] ?? makers[String(chars[0..<2]) + "*"]
        var year: Int?
        if let i = yearChars.firstIndex(of: chars[9]) {
            // Same letter repeats every 30 years. For North American VINs a letter in
            // position 7 means 2010 or later.
            var y = 1980 + i
            if chars[6].isLetter || y + 30 <= Calendar.current.component(.year, from: Date()) + 1 { y += 30 }
            year = y
        }
        return Offline(valid: true, checkDigitOK: checkDigitOK(chars), make: make, year: year, problem: nil)
    }

    /// North American check digit (position 9).
    static func checkDigitOK(_ c: [Character]) -> Bool {
        let values: [Character: Int] = [
            "A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7, "H": 8, "J": 1, "K": 2, "L": 3, "M": 4, "N": 5,
            "P": 7, "R": 9, "S": 2, "T": 3, "U": 4, "V": 5, "W": 6, "X": 7, "Y": 8, "Z": 9,
        ]
        let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        var sum = 0
        for (i, ch) in c.enumerated() {
            let v = ch.wholeNumberValue ?? values[ch] ?? 0
            sum += v * weights[i]
        }
        let r = sum % 11
        let expected: Character = r == 10 ? "X" : Character(String(r))
        return c[8] == expected
    }

    struct Online {
        var make = "", model = "", year = "", bodyClass = "", cylinders = "", drive = "", fuel = "", trim = "", errorCode = ""
    }

    /// NHTSA vPIC lookup. Sends only the VIN.
    static func online(_ vin: String) async throws -> Online {
        let clean = vin.uppercased().filter { $0.isLetter || $0.isNumber }
        guard let url = URL(string: "https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVinValues/\(clean)?format=json") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let row = (json?["Results"] as? [[String: Any]])?.first ?? json ?? [:]
        func s(_ k: String) -> String { (row[k] as? String ?? "").trimmingCharacters(in: .whitespaces) }
        return Online(make: s("Make"), model: s("Model"), year: s("ModelYear"), bodyClass: s("BodyClass"),
                      cylinders: s("EngineCylinders"), drive: s("DriveType"), fuel: s("FuelTypePrimary"),
                      trim: s("Trim"), errorCode: s("ErrorCode"))
    }

    static func body(from bodyClass: String) -> VehicleProfile.Body? {
        let b = bodyClass.lowercased()
        if b.contains("sport utility") || b.contains("suv") || b.contains("crossover") { return .suv }
        if b.contains("pickup") { return .pickup }
        if b.contains("van") || b.contains("mpv") && !b.contains("sport utility") { return .van }
        if b.contains("hatchback") || b.contains("wagon") { return .hatchback }
        if b.contains("sedan") || b.contains("saloon") || b.contains("coupe") || b.contains("convertible") { return .sedan }
        return nil
    }

    static func drive(from text: String) -> VehicleProfile.Drive? {
        let d = text.lowercased()
        if d.contains("awd") || d.contains("4wd") || d.contains("4x4") || d.contains("all-wheel") || d.contains("all wheel") { return .awd }
        if d.contains("fwd") || d.contains("front") { return .fwd }
        if d.contains("rwd") || d.contains("rear") { return .rwd }
        return nil
    }
}

extension Notification.Name {
    /// The vehicle in use changed (switched, added first, or another account signed in).
    static let carlumeVehicleChanged = Notification.Name("carlumeVehicleChanged")
}
