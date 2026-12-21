import Foundation
import Combine

/// The country the car is used in. It sets the currency for repair costs, km or miles,
/// °C or °F, the climate the warnings allow for and the emergency number.
/// Picked in Settings > Region; the first time it comes from the phone's own region.
struct Country: Identifiable, Hashable {
    enum Climate: String { case hot, temperate, cold }

    let code: String            // ISO 3166 code, e.g. "AE"
    let name: String
    let currency: String        // ISO 4217 code, e.g. "AED"
    let perUSD: Double          // rough exchange rate: how many of this currency buy 1 US dollar
    let labour: Double          // rough garage price level, the US = 1.0
    let miles: Bool
    let fahrenheit: Bool
    let climate: Climate
    let emergency: String

    var id: String { code }

    static let all: [Country] = [
        // code, name, currency, per USD, garage price level, miles, °F, climate, emergency number
        .init(code: "AE", name: "United Arab Emirates", currency: "AED", perUSD: 3.67, labour: 0.9, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "SA", name: "Saudi Arabia", currency: "SAR", perUSD: 3.75, labour: 0.85, miles: false, fahrenheit: false, climate: .hot, emergency: "911"),
        .init(code: "QA", name: "Qatar", currency: "QAR", perUSD: 3.64, labour: 0.95, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "KW", name: "Kuwait", currency: "KWD", perUSD: 0.31, labour: 0.9, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "BH", name: "Bahrain", currency: "BHD", perUSD: 0.376, labour: 0.85, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "OM", name: "Oman", currency: "OMR", perUSD: 0.385, labour: 0.8, miles: false, fahrenheit: false, climate: .hot, emergency: "9999"),
        .init(code: "JO", name: "Jordan", currency: "JOD", perUSD: 0.71, labour: 0.55, miles: false, fahrenheit: false, climate: .hot, emergency: "911"),
        .init(code: "EG", name: "Egypt", currency: "EGP", perUSD: 49, labour: 0.25, miles: false, fahrenheit: false, climate: .hot, emergency: "122"),
        .init(code: "IL", name: "Israel", currency: "ILS", perUSD: 3.7, labour: 1.0, miles: false, fahrenheit: false, climate: .hot, emergency: "100"),
        .init(code: "TR", name: "Türkiye", currency: "TRY", perUSD: 35, labour: 0.4, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "IN", name: "India", currency: "INR", perUSD: 85, labour: 0.25, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "PK", name: "Pakistan", currency: "PKR", perUSD: 280, labour: 0.2, miles: false, fahrenheit: false, climate: .hot, emergency: "15"),
        .init(code: "BD", name: "Bangladesh", currency: "BDT", perUSD: 120, labour: 0.2, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "LK", name: "Sri Lanka", currency: "LKR", perUSD: 300, labour: 0.25, miles: false, fahrenheit: false, climate: .hot, emergency: "119"),
        .init(code: "US", name: "United States", currency: "USD", perUSD: 1, labour: 1.0, miles: true, fahrenheit: true, climate: .temperate, emergency: "911"),
        .init(code: "CA", name: "Canada", currency: "CAD", perUSD: 1.38, labour: 1.0, miles: false, fahrenheit: false, climate: .cold, emergency: "911"),
        .init(code: "MX", name: "Mexico", currency: "MXN", perUSD: 18, labour: 0.45, miles: false, fahrenheit: false, climate: .hot, emergency: "911"),
        .init(code: "BR", name: "Brazil", currency: "BRL", perUSD: 5.5, labour: 0.45, miles: false, fahrenheit: false, climate: .hot, emergency: "190"),
        .init(code: "GB", name: "United Kingdom", currency: "GBP", perUSD: 0.79, labour: 1.0, miles: true, fahrenheit: false, climate: .temperate, emergency: "999"),
        .init(code: "IE", name: "Ireland", currency: "EUR", perUSD: 0.92, labour: 1.0, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "DE", name: "Germany", currency: "EUR", perUSD: 0.92, labour: 1.05, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "FR", name: "France", currency: "EUR", perUSD: 0.92, labour: 1.0, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "ES", name: "Spain", currency: "EUR", perUSD: 0.92, labour: 0.85, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "IT", name: "Italy", currency: "EUR", perUSD: 0.92, labour: 0.9, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "PT", name: "Portugal", currency: "EUR", perUSD: 0.92, labour: 0.75, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "NL", name: "Netherlands", currency: "EUR", perUSD: 0.92, labour: 1.05, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "BE", name: "Belgium", currency: "EUR", perUSD: 0.92, labour: 1.0, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "AT", name: "Austria", currency: "EUR", perUSD: 0.92, labour: 1.0, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "CH", name: "Switzerland", currency: "CHF", perUSD: 0.88, labour: 1.4, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "GR", name: "Greece", currency: "EUR", perUSD: 0.92, labour: 0.75, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "PL", name: "Poland", currency: "PLN", perUSD: 4.0, labour: 0.6, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "CZ", name: "Czechia", currency: "CZK", perUSD: 23, labour: 0.65, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "SE", name: "Sweden", currency: "SEK", perUSD: 10.5, labour: 1.1, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "NO", name: "Norway", currency: "NOK", perUSD: 10.8, labour: 1.3, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "DK", name: "Denmark", currency: "DKK", perUSD: 6.9, labour: 1.2, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "FI", name: "Finland", currency: "EUR", perUSD: 0.92, labour: 1.05, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "RU", name: "Russia", currency: "RUB", perUSD: 95, labour: 0.4, miles: false, fahrenheit: false, climate: .cold, emergency: "112"),
        .init(code: "ZA", name: "South Africa", currency: "ZAR", perUSD: 18, labour: 0.45, miles: false, fahrenheit: false, climate: .hot, emergency: "10111"),
        .init(code: "NG", name: "Nigeria", currency: "NGN", perUSD: 1500, labour: 0.25, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "KE", name: "Kenya", currency: "KES", perUSD: 129, labour: 0.3, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "CN", name: "China", currency: "CNY", perUSD: 7.2, labour: 0.45, miles: false, fahrenheit: false, climate: .temperate, emergency: "110"),
        .init(code: "JP", name: "Japan", currency: "JPY", perUSD: 150, labour: 1.0, miles: false, fahrenheit: false, climate: .temperate, emergency: "110"),
        .init(code: "KR", name: "South Korea", currency: "KRW", perUSD: 1380, labour: 0.8, miles: false, fahrenheit: false, climate: .temperate, emergency: "112"),
        .init(code: "SG", name: "Singapore", currency: "SGD", perUSD: 1.34, labour: 1.1, miles: false, fahrenheit: false, climate: .hot, emergency: "995"),
        .init(code: "MY", name: "Malaysia", currency: "MYR", perUSD: 4.5, labour: 0.4, miles: false, fahrenheit: false, climate: .hot, emergency: "999"),
        .init(code: "ID", name: "Indonesia", currency: "IDR", perUSD: 16000, labour: 0.3, miles: false, fahrenheit: false, climate: .hot, emergency: "112"),
        .init(code: "TH", name: "Thailand", currency: "THB", perUSD: 35, labour: 0.35, miles: false, fahrenheit: false, climate: .hot, emergency: "191"),
        .init(code: "PH", name: "Philippines", currency: "PHP", perUSD: 57, labour: 0.3, miles: false, fahrenheit: false, climate: .hot, emergency: "911"),
        .init(code: "VN", name: "Vietnam", currency: "VND", perUSD: 25000, labour: 0.3, miles: false, fahrenheit: false, climate: .hot, emergency: "113"),
        .init(code: "AU", name: "Australia", currency: "AUD", perUSD: 1.52, labour: 1.1, miles: false, fahrenheit: false, climate: .hot, emergency: "000"),
        .init(code: "NZ", name: "New Zealand", currency: "NZD", perUSD: 1.66, labour: 1.05, miles: false, fahrenheit: false, climate: .temperate, emergency: "111"),
    ].sorted { $0.name < $1.name }

    /// Used when the phone's region isn't in the list.
    static let other = Country(code: "XX", name: "Other country", currency: "USD", perUSD: 1, labour: 1.0,
                               miles: false, fahrenheit: false, climate: .temperate, emergency: "112")

    static func find(_ code: String?) -> Country? {
        guard let code else { return nil }
        if code == other.code { return other }
        return all.first { $0.code == code }
    }
}

final class RegionStore: ObservableObject {
    static let shared = RegionStore()

    private enum Key {
        static let country = "regionCountry"
        static let miles = "regionMiles"            // nil = the country's own
        static let fahrenheit = "regionFahrenheit"
    }

    @Published var countryCode: String {
        didSet {
            UserDefaults.standard.set(countryCode, forKey: Key.country)
            milesOverride = nil
            fahrenheitOverride = nil
        }
    }
    @Published var milesOverride: Bool? {
        didSet { save(milesOverride, Key.miles) }
    }
    @Published var fahrenheitOverride: Bool? {
        didSet { save(fahrenheitOverride, Key.fahrenheit) }
    }

    init() {
        let d = UserDefaults.standard
        let phone = Locale.current.region?.identifier
        countryCode = d.string(forKey: Key.country) ?? (Country.find(phone)?.code ?? Country.other.code)
        milesOverride = d.object(forKey: Key.miles) as? Bool
        fahrenheitOverride = d.object(forKey: Key.fahrenheit) as? Bool
    }

    private func save(_ v: Bool?, _ key: String) {
        if let v { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    var country: Country { Country.find(countryCode) ?? .other }
    var useMiles: Bool { milesOverride ?? country.miles }
    var useFahrenheit: Bool { fahrenheitOverride ?? country.fahrenheit }
    var climate: Country.Climate { country.climate }

    /// A rough repair cost in the local currency, from a US-dollar range.
    func costText(usdLow: Double, usdHigh: Double) -> String {
        let c = country
        let k = c.perUSD * c.labour
        return Money.range(usdLow * k, usdHigh * k, currency: c.currency)
    }
}

enum Money {
    static func range(_ low: Double, _ high: Double, currency: String) -> String {
        "\(amount(low, currency)) – \(amount(high, currency))"
    }

    /// Rounded to a sensible step so it doesn't look more exact than it is.
    static func amount(_ v: Double, _ currency: String) -> String {
        let step: Double = v >= 100_000 ? 10_000 : v >= 10_000 ? 1_000 : v >= 1_000 ? 50 : v >= 100 ? 10 : 1
        let rounded = (v / step).rounded() * step
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: rounded)) ?? "\(currency) \(Int(rounded))"
    }
}

/// Everything the app shows in km or °C goes through here, so the units follow the region.
/// The app keeps every value in km and °C inside; only what you see changes.
enum Units {
    static var miles: Bool { RegionStore.shared.useMiles }
    static var fahrenheit: Bool { RegionStore.shared.useFahrenheit }

    static var tempUnit: String { fahrenheit ? "°F" : "°C" }
    static var distUnit: String { miles ? "mi" : "km" }
    static var speedUnit: String { miles ? "mph" : "km/h" }

    static func temp(_ c: Double) -> Double { fahrenheit ? c * 9 / 5 + 32 : c }
    static func tempDelta(_ c: Double) -> Double { fahrenheit ? c * 9 / 5 : c }
    static func dist(_ km: Double) -> Double { miles ? km / 1.609344 : km }
    static func toKm(_ shown: Double) -> Double { miles ? shown * 1.609344 : shown }

    static func tempText(_ c: Double) -> String { "\(Int(temp(c).rounded())) \(tempUnit)" }
    static func tempDeltaText(_ c: Double) -> String { "\(Int(tempDelta(c).rounded())) \(tempUnit)" }

    static func distText(_ km: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return (f.string(from: NSNumber(value: dist(km).rounded())) ?? "\(Int(dist(km)))") + " " + distUnit
    }

    /// For the All data list and other generic readings: converts by the reading's own unit.
    static func shown(_ value: Double, unit: String) -> (value: Double, unit: String) {
        switch unit {
        case "°C": return (temp(value), tempUnit)
        case "km/h": return (miles ? value / 1.609344 : value, speedUnit)
        case "km": return (dist(value), distUnit)
        default: return (value, unit)
        }
    }
}
