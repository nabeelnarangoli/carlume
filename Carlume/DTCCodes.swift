import Foundation

enum Severity: String, Codable {
    case high, medium, low
}

struct DTCInfo: Identifiable, Equatable {
    var id: String { kind + code }
    let code: String
    let kind: String        // stored, pending, permanent
    let text: String
    let severity: Severity
    let advice: String
}

/// Plain-language meaning, severity and next step for common fault codes.
/// These are the standard meanings every car uses. GM-specific codes (P1xxx,
/// B1xxx, C1xxx, U1xxx and some P3xxx) get a general description only: look them
/// up in GM service information or at a dealer. Confirm with a mechanic before
/// replacing parts; one code can have several causes.
enum DTCCodes {
    static let table: [String: (String, Severity, String)] = [
        "P0115": ("Coolant temperature sensor circuit fault", Severity.medium, "Get the sensor and wiring checked; the gauge may be wrong."),
        "P0116": ("Coolant temperature sensor reading doesn't make sense", Severity.medium, "Check the coolant reservoir level (engine cold) and look for leaks under the car. Book a cooling system check."),
        "P0117": ("Coolant temperature sensor reading too low (circuit)", Severity.medium, "Get the sensor and wiring checked; the gauge may be wrong."),
        "P0118": ("Coolant temperature sensor reading too high (circuit)", Severity.medium, "Get the sensor and wiring checked; the gauge may be wrong."),
        "P0125": ("Engine takes too long to warm up for normal fuel control", Severity.medium, "Often a thermostat stuck open. Check the coolant reservoir level (engine cold) and look for leaks under the car. Book a cooling system check."),
        "P0128": ("Coolant stays below thermostat temperature: thermostat likely stuck open", Severity.medium, "Replace the thermostat soon and check the coolant level. A failing thermostat can stick closed next."),
        "P0217": ("Engine overheating", Severity.high, "Pull over safely, switch off and let the engine cool. Don't open the radiator cap while hot. Check coolant level and fans before driving on."),
        "P0480": ("Cooling fan 1 control circuit", Severity.high, "The radiator fan may not run: watch the temperature and get it checked today."),
        "P0481": ("Cooling fan 2 control circuit", Severity.high, "The radiator fan may not run: watch the temperature and get it checked today."),
        "P0597": ("Thermostat heater control circuit open", Severity.medium, "Check the coolant reservoir level (engine cold) and look for leaks under the car. Book a cooling system check."),
        "P0598": ("Thermostat heater control circuit low", Severity.medium, "Check the coolant reservoir level (engine cold) and look for leaks under the car. Book a cooling system check."),
        "P0599": ("Thermostat heater control circuit high", Severity.medium, "Check the coolant reservoir level (engine cold) and look for leaks under the car. Book a cooling system check."),
        "P0520": ("Oil pressure sensor circuit", Severity.medium, "Check the oil level now; then get the sensor checked."),
        "P0521": ("Oil pressure sensor range / performance", Severity.medium, "Check the oil level now; then get the sensor checked."),
        "P0524": ("Engine oil pressure too low", Severity.high, "Pull over safely, switch off and let the engine cool. Don't open the radiator cap while hot. Check the oil level. Don't drive with low oil pressure."),
        "P0008": ("Engine timing position fault (bank 1), often timing chain wear", Severity.medium, "Book a check within a few days. Ask about timing chain stretch."),
        "P0011": ("Intake camshaft timing too advanced (bank 1)", Severity.medium, "Check oil level and condition; book a check within a few days."),
        "P0014": ("Exhaust camshaft timing too advanced (bank 1)", Severity.medium, "Check oil level and condition; book a check within a few days."),
        "P0016": ("Crankshaft and camshaft out of step (bank 1, sensor A)", Severity.medium, "Book a check within a few days. Ask about timing chain wear."),
        "P0017": ("Crankshaft and camshaft out of step (bank 1, sensor B)", Severity.medium, "Book a check within a few days. Ask about timing chain wear."),
        "P0018": ("Crankshaft and camshaft out of step (bank 2, sensor A)", Severity.medium, "Book a check within a few days. Ask about timing chain wear."),
        "P0019": ("Crankshaft and camshaft out of step (bank 2, sensor B)", Severity.medium, "Book a check within a few days. Ask about timing chain wear."),
        "P0021": ("Intake camshaft timing too advanced (bank 2)", Severity.medium, "Check oil level and condition; book a check within a few days."),
        "P0335": ("Crankshaft position sensor circuit", Severity.high, "The engine may stall or not restart. Get it checked today."),
        "P0340": ("Camshaft position sensor circuit (bank 1)", Severity.medium, "Book a check within a few days."),
        "P0101": ("Air flow (MAF) sensor reading out of range", Severity.medium, "Check the air filter and intake hose; book a check within a few days."),
        "P0106": ("Intake pressure (MAP) sensor out of range", Severity.medium, "Book a check within a few days."),
        "P0113": ("Intake air temperature sensor reading high (circuit)", Severity.low, "Check the sensor plug; book a check."),
        "P0122": ("Throttle position sensor A reading low", Severity.high, "The car may go into reduced power. Get it checked today."),
        "P0123": ("Throttle position sensor A reading high", Severity.high, "The car may go into reduced power. Get it checked today."),
        "P2101": ("Throttle motor control fault", Severity.high, "The car may go into reduced power. Get it checked today."),
        "P2135": ("Throttle / pedal position sensors disagree", Severity.high, "The car may go into reduced power. Get it checked today."),
        "P0171": ("Engine running lean (bank 1): too much air or too little fuel", Severity.medium, "Often a vacuum leak or dirty MAF sensor. Book a check within a few days."),
        "P0172": ("Engine running rich (bank 1): too much fuel", Severity.medium, "Book a check within a few days."),
        "P0174": ("Engine running lean (bank 2): too much air or too little fuel", Severity.medium, "Often a vacuum leak or dirty MAF sensor. Book a check within a few days."),
        "P0175": ("Engine running rich (bank 2): too much fuel", Severity.medium, "Book a check within a few days."),
        "P0299": ("Turbo boost lower than expected", Severity.medium, "Book a check within a few days."),
        "P0300": ("Random / multiple cylinder misfire", Severity.high, "If the check engine light flashes, slow down and stop driving: it can damage the catalytic converter."),
        "P0301": ("Cylinder 1 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0302": ("Cylinder 2 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0303": ("Cylinder 3 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0304": ("Cylinder 4 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0305": ("Cylinder 5 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0306": ("Cylinder 6 misfire", Severity.high, "If the check engine light flashes, slow down and stop driving. Often a spark plug or ignition coil."),
        "P0325": ("Knock sensor 1 circuit", Severity.low, "Book a check."),
        "P0131": ("Oxygen sensor voltage low (bank 1, sensor 1)", Severity.low, "Book a check."),
        "P0135": ("Oxygen sensor heater circuit (bank 1, sensor 1)", Severity.low, "Book a check."),
        "P0141": ("Oxygen sensor heater circuit (bank 1, sensor 2)", Severity.low, "Book a check."),
        "P0155": ("Oxygen sensor heater circuit (bank 2, sensor 1)", Severity.low, "Book a check."),
        "P0161": ("Oxygen sensor heater circuit (bank 2, sensor 2)", Severity.low, "Book a check."),
        "P0401": ("Not enough exhaust gas recirculation (EGR) flow", Severity.low, "Book a check."),
        "P0420": ("Catalytic converter not working well (bank 1)", Severity.low, "Book a check; fix any misfire codes first."),
        "P0430": ("Catalytic converter not working well (bank 2)", Severity.low, "Book a check; fix any misfire codes first."),
        "P2096": ("Fuel trim after catalytic converter too lean (bank 1)", Severity.low, "Book a check."),
        "P2097": ("Fuel trim after catalytic converter too rich (bank 1)", Severity.low, "Book a check."),
        "P0440": ("Fuel vapour (EVAP) system fault", Severity.low, "Check the fuel cap is tight; book a check."),
        "P0442": ("Small fuel vapour leak", Severity.low, "Check the fuel cap is tight and clicks; book a check if it returns."),
        "P0446": ("Fuel vapour vent control circuit", Severity.low, "Book a check."),
        "P0449": ("Fuel vapour vent valve circuit", Severity.low, "Book a check."),
        "P0455": ("Large fuel vapour leak", Severity.low, "Check the fuel cap is on and tight; book a check if it returns."),
        "P0456": ("Very small fuel vapour leak", Severity.low, "Check the fuel cap; book a check if it returns."),
        "P0496": ("Fuel vapour purge flow too high", Severity.low, "Book a check; can cause hard starting after refuelling."),
        "P0506": ("Idle speed lower than expected", Severity.low, "Book a check (throttle body cleaning is common)."),
        "P0507": ("Idle speed higher than expected", Severity.low, "Book a check; can be a vacuum leak."),
        "P0562": ("System voltage low: battery or alternator", Severity.medium, "Get the battery and alternator tested soon; the car may not restart."),
        "P0563": ("System voltage high: charging fault", Severity.medium, "Get the alternator / charging system checked soon."),
        "P0601": ("Engine computer memory fault", Severity.high, "Get it checked today."),
        "P0606": ("Engine computer internal fault", Severity.high, "Get it checked today."),
        "P0218": ("Transmission fluid overheating", Severity.high, "Slow down, stop and let it cool. Get the transmission and its cooler checked."),
        "P0700": ("Transmission computer has a fault", Severity.medium, "A transmission code is stored too; get it read and checked soon."),
        "P0711": ("Transmission fluid temperature sensor out of range", Severity.medium, "Book a check within a few days."),
        "P0715": ("Transmission input speed sensor circuit", Severity.medium, "Book a check within a few days."),
        "P0730": ("Transmission wrong gear ratio", Severity.high, "Drive gently and get the transmission checked today."),
        "P0741": ("Torque converter clutch stuck off", Severity.medium, "Book a check within a few days."),
        "C0035": ("Left front wheel speed sensor", Severity.medium, "ABS and stability control may be off. Book a check within a few days."),
        "C0040": ("Right front wheel speed sensor", Severity.medium, "ABS and stability control may be off. Book a check within a few days."),
        "C0045": ("Left rear wheel speed sensor", Severity.medium, "ABS and stability control may be off. Book a check within a few days."),
        "C0050": ("Right rear wheel speed sensor", Severity.medium, "ABS and stability control may be off. Book a check within a few days."),
        "U0100": ("Lost communication with the engine computer", Severity.high, "Get it checked today; often wiring or battery related."),
        "U0101": ("Lost communication with the transmission computer", Severity.high, "Get it checked today."),
        "U0121": ("Lost communication with the ABS module", Severity.medium, "Book a check within a few days."),
        "U0140": ("Lost communication with the body control module", Severity.medium, "Book a check within a few days."),
    ]

    static let groups: [Character: String] = [
        "P": "Engine / transmission", "C": "Chassis (brakes, steering, suspension)",
        "B": "Body (airbags, doors, lights, climate)", "U": "Network / module communication",
    ]

    static func describe(_ code: String, kind: String) -> DTCInfo {
        if let (text, severity, advice) = table[code] {
            return DTCInfo(code: code, kind: kind, text: text, severity: severity, advice: advice)
        }
        let group = code.first.flatMap { groups[$0] } ?? "Unknown"
        let second = code.dropFirst().first
        let makerSpecific = second == "1" || second == "3"
        let text = makerSpecific ? "\(group) fault (maker-specific code)" : "\(group) fault"
        let advice = (makerSpecific ? "Look this code up in the maker's service information or ask a dealer. "
                                    : "Search the code online or ask a mechanic. ") + "Book a check within a few days."
        return DTCInfo(code: code, kind: kind, text: text, severity: .medium, advice: advice)
    }
}
