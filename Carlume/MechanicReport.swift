import UIKit

/// A one-tap PDF for the mechanic: the car, its fault codes with what they mean, the
/// freeze frame, the self-tests, key live values, battery health and recent warnings.
enum MechanicReport {
    static func make(engine: MonitorEngine) -> URL? {
        let p = VehicleStore.shared.profile
        let region = RegionStore.shared
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)      // A4 in points
        let margin: CGFloat = 40
        let width = page.width - margin * 2

        let dateText = Date().formatted(date: .long, time: .shortened)
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd-HHmm"
            f.locale = Locale(identifier: "en_US_POSIX")
            return f.string(from: Date())
        }()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Carlume-report-\(stamp).pdf")

        var blocks: [(String, NSAttributedString)] = []
        func para(_ s: String, size: CGFloat = 11, bold: Bool = false, color: UIColor = .black) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.paragraphSpacing = 4
            return NSAttributedString(string: s + "\n", attributes: [
                .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
                .foregroundColor: color, .paragraphStyle: style])
        }
        func section(_ title: String, _ lines: [String]) {
            let body = NSMutableAttributedString(attributedString: para(title, size: 14, bold: true))
            for l in lines { body.append(para(l)) }
            body.append(para("", size: 6))
            blocks.append((title, body))
        }

        // Header
        let head = NSMutableAttributedString(attributedString: para("Carlume vehicle report", size: 22, bold: true))
        head.append(para(dateText, color: .darkGray))
        head.append(para("", size: 6))
        blocks.append(("head", head))

        var car = ["Vehicle: \(p.created ? p.displayName + ", " : "")\(p.title)"]
        let vin = p.vin.isEmpty ? (engine.vehicleInfo["VIN"] ?? "") : p.vin
        if !vin.isEmpty { car.append("VIN: \(vin)") }
        if let odo = p.odometerKm { car.append("Odometer: \(Units.distText(odo))\(p.odometerFromCar ? "" : " (counted by the app)")") }
        if let hours = p.engineHours, hours > 0 { car.append("Engine hours counted by the app: \(Int(hours))") }
        if let last = p.lastServiceKm {
            car.append("Last service: \(Units.distText(last))\(p.lastServiceDate.map { ", " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")")
        }
        car.append("Country: \(region.country.name)")
        section("Vehicle", car)

        var codes: [String] = []
        if let mil = engine.milOn { codes.append("Check engine light: \(mil ? "ON" : "off")") }
        if engine.codes.isEmpty {
            codes.append(engine.codesChecked == nil ? "Fault codes not read yet." : "No fault codes.")
        }
        for c in engine.codes {
            let v = Diagnosis.verdict(for: c)
            var line = "\(c.code) (\(c.kind)): \(c.text). \(v.title): \(v.explanation)"
            if let cost = Diagnosis.cost(for: c.code) { line += " Rough repair cost: \(cost.text), usually \(cost.what)." }
            codes.append(line)
        }
        section("Fault codes", codes)

        if !engine.freezeFrame.isEmpty {
            section("Freeze frame\(engine.freezeCode.map { " for " + $0 } ?? "") (the moment the code was stored)",
                    engine.freezeFrame.map { "\($0.name): \($0.value)" })
        }

        if let r = Readiness(engine.monitorBytes) {
            var lines = r.monitors.map { "\($0.name): \($0.complete ? "complete" : "NOT complete")" }
            if let d = engine.values["dist_cleared"]?.value { lines.append("Distance since codes were cleared: \(Units.distText(d))") }
            if let w = engine.values["warmups"]?.value { lines.append("Warm-ups since codes were cleared: \(Int(w))") }
            section("Self-tests (readiness monitors)", lines)
        }

        let keys = ["rpm", "speed", "coolant", "battery_v", "load", "maf", "stft1", "ltft1", "stft2", "ltft2",
                    "intake_temp", "fuel_level", "trans_temp"]
        let live = keys.compactMap { k -> String? in
            guard let r = engine.values[k], let v = r.value else { return nil }
            let shown = Units.shown(v, unit: r.unit)
            return "\(r.name): \(String(format: abs(shown.value) >= 100 ? "%.0f" : "%.1f", shown.value)) \(shown.unit)"
        }
        if !live.isEmpty { section("Live values when the report was made", live) }

        let b = engine.battery
        var bat = ["Battery health: \(b.grade.rawValue). \(b.summary)"]
        if let r = b.latestResting { bat.append(String(format: "Resting voltage after parking: %.2f V", r)) }
        if let c = b.latestCharging { bat.append(String(format: "Charging voltage: %.2f V", c)) }
        section("Battery", bat)

        let learned = engine.learner
        if let w = learned.usualWarmup {
            section("Normal for this car (learned)", [
                "Usual warm-up from cold: about \(Int(w.rounded())) min",
                learned.usualRunning.map { "Usual running temperature: \(Units.tempText($0))" } ?? "",
            ].filter { !$0.isEmpty })
        }

        let recent = engine.alerts.filter { !$0.demo }.prefix(12).map {
            "\($0.time.formatted(date: .abbreviated, time: .shortened)): \($0.message)"
        }
        if !recent.isEmpty { section("Recent warnings", Array(recent)) }

        let snaps = BlackBox.files().prefix(8).map { "\($0.lastPathComponent)" }
        if !snaps.isEmpty {
            section("Fault snapshots saved (90 seconds of readings around each warning, in the app's Logs)", Array(snaps))
        }

        let foot = para("Read-only report: Carlume only reads from the car and never changes or clears anything. Repair costs are rough ranges for \(region.country.name), not quotes. Confirm any diagnosis with a mechanic.",
                        size: 9, color: .darkGray)
        blocks.append(("foot", foot))

        // Lay the blocks out over as many pages as needed.
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { ctx in
                ctx.beginPage()
                var y = margin
                for (_, text) in blocks {
                    var remaining = text
                    while remaining.length > 0 {
                        let available = page.height - margin - y
                        let fitted = fit(remaining, width: width, height: available)
                        if fitted == 0 {
                            ctx.beginPage()
                            y = margin
                            continue
                        }
                        let part = remaining.attributedSubstring(from: NSRange(location: 0, length: fitted))
                        let h = part.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin], context: nil).height
                        part.draw(with: CGRect(x: margin, y: y, width: width, height: h + 2),
                                  options: [.usesLineFragmentOrigin], context: nil)
                        y += ceil(h)
                        remaining = remaining.attributedSubstring(from: NSRange(location: fitted, length: remaining.length - fitted))
                        if remaining.length > 0 {
                            ctx.beginPage()
                            y = margin
                        }
                    }
                }
            }
            return url
        } catch {
            return nil
        }
    }

    /// How many characters of `text` fit in the box, ending at a line break where possible.
    private static func fit(_ text: NSAttributedString, width: CGFloat, height: CGFloat) -> Int {
        guard height > 20 else { return 0 }
        let full = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin], context: nil).height
        if full <= height { return text.length }
        let ns = text.string as NSString
        var best = 0
        var idx = 0
        while true {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: ns.length - idx))
            if r.location == NSNotFound { break }
            let end = r.location + 1
            let h = text.attributedSubstring(from: NSRange(location: 0, length: end))
                .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                              options: [.usesLineFragmentOrigin], context: nil).height
            if h > height { break }
            best = end
            idx = end
        }
        return best
    }
}
