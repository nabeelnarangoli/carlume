import CarPlay
import Combine
import UIKit

/// Carlume on the car's screen through CarPlay: three tabs with the key readings, the fault codes
/// and the latest warnings, plus a pop-up for each new warning. It only shows what the
/// phone already reads; nothing here sends anything to the car.
///
/// Uses Apple's "driving task" CarPlay category, which needs the CarPlay driving task entitlement
/// from Apple before it runs in a real car. Xcode's CarPlay simulator works without it.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CPInterfaceController?
    private var updates: AnyCancellable?
    private var shownAlerts: Set<String> = []
    private var shownCrash: UUID?

    private let liveTemplate = CPInformationTemplate(title: "Live", layout: .twoColumn, items: [], actions: [])
    private let codesTemplate = CPListTemplate(title: "Codes", sections: [])
    private let alertsTemplate = CPListTemplate(title: "Alerts", sections: [])

    private var engine: MonitorEngine { MonitorEngine.shared }

    // MARK: - Connect and disconnect

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        engine.start()      // already running when the app is open; starts it when CarPlay opens the app

        liveTemplate.tabTitle = "Live"
        liveTemplate.tabImage = UIImage(systemName: "speedometer")
        codesTemplate.tabTitle = "Codes"
        codesTemplate.tabImage = UIImage(systemName: "exclamationmark.triangle")
        codesTemplate.emptyViewTitleVariants = ["No fault codes"]
        codesTemplate.emptyViewSubtitleVariants = ["Codes show here once the reader has checked the car."]
        alertsTemplate.tabTitle = "Alerts"
        alertsTemplate.tabImage = UIImage(systemName: "bell")
        alertsTemplate.emptyViewTitleVariants = ["No warnings"]

        let tabs = CPTabBarTemplate(templates: [liveTemplate, codesTemplate, alertsTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)

        // Don't redraw the car's screen more than once every 2 seconds.
        updates = engine.objectWillChange
            .throttle(for: .seconds(2), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
        refresh()
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        updates = nil
        interface = nil
    }

    // MARK: - Filling the screens

    private func refresh() {
        guard interface != nil else { return }
        liveTemplate.items = liveItems()
        codesTemplate.updateSections([CPListSection(items: codeItems())])
        alertsTemplate.updateSections(alertSections())
        if !askAboutCrash() { warnAboutNewUrgentProblems() }
    }

    private func value(_ key: String) -> Double? { engine.values[key]?.value }

    private func liveItems() -> [CPInformationItem] {
        let d = UserDefaults.standard
        var items: [CPInformationItem] = []

        let status: String
        if engine.enginePaused { status = "Engine off" }
        else if engine.connected { status = engine.demoMode ? "Live (demo)" : "Live" }
        else { status = "Reader not connected" }
        items.append(CPInformationItem(title: "Status", detail: status))

        if let c = value("coolant") {
            let state = TempState(c, warn: d.double(forKey: AppSettings.coolantWarn),
                                  danger: d.double(forKey: AppSettings.coolantDanger))
            items.append(CPInformationItem(title: "Coolant", detail: "\(Units.tempText(c)) · \(state.label)"))
        } else {
            items.append(CPInformationItem(title: "Coolant", detail: "–"))
        }

        let volts = value("battery_v") ?? value("module_voltage")
        let battery = BatteryState(volts: volts, engineRunning: (value("rpm") ?? 0) > 400,
                                   chargeMin: d.double(forKey: AppSettings.batteryRunningMin))
        items.append(CPInformationItem(title: "Battery",
                                       detail: volts.map { String(format: "%.1f V · ", $0) + battery.label } ?? "–"))

        if let f = value("fuel_level") { items.append(CPInformationItem(title: "Fuel", detail: "\(Int(f.rounded()))%")) }
        if let s = value("speed") {
            let shown = Units.shown(s, unit: "km/h")
            items.append(CPInformationItem(title: "Speed", detail: "\(Int(shown.value.rounded())) \(shown.unit)"))
        }
        if let r = value("rpm") { items.append(CPInformationItem(title: "Engine speed", detail: "\(Int(r.rounded())) rpm")) }

        let light = engine.milOn == nil ? "–" : (engine.milOn == true ? "ON" : "Off")
        items.append(CPInformationItem(title: "Check engine light", detail: light))
        if let v = Diagnosis.overall(engine.codes) {
            items.append(CPInformationItem(title: "Fault codes", detail: "\(engine.codes.count) · \(v.title)"))
        } else {
            items.append(CPInformationItem(title: "Fault codes", detail: engine.codesChecked == nil ? "Not checked yet" : "None"))
        }
        let service = VehicleStore.shared.profile.service
        if service.state != .unknown { items.append(CPInformationItem(title: "Service", detail: service.short)) }
        return items
    }

    private func codeItems() -> [CPListItem] {
        engine.codes.map { code in
            CPListItem(text: "\(code.code) · \(Diagnosis.verdict(for: code).title)", detailText: code.text)
        }
    }

    private func alertSections() -> [CPListSection] {
        var sections: [CPListSection] = []
        let now = AlertGroup.from(engine.active).map { g in
            CPListItem(text: (g.isUrgent ? "Urgent! " : "") + g.title,
                       detailText: [g.detail?.replacingOccurrences(of: "\n", with: " · "), g.advice.isEmpty ? nil : g.advice]
                        .compactMap { $0 }.joined(separator: " · "))
        }
        if !now.isEmpty { sections.append(CPListSection(items: now, header: "Right now", sectionIndexTitle: nil)) }
        let recent = engine.alerts.prefix(12).map { a in
            CPListItem(text: (a.level == .danger ? "Urgent! " : "") + a.message,
                       detailText: a.time.formatted(date: .omitted, time: .shortened))
        }
        if !recent.isEmpty { sections.append(CPListSection(items: Array(recent), header: "Recent", sectionIndexTitle: nil)) }
        return sections
    }

    /// After a possible crash: asks on the car's screen too, before family contacts are told.
    /// Returns true while that question is showing.
    private func askAboutCrash() -> Bool {
        guard let interface else { return false }
        guard let check = engine.crashCheck else {
            if shownCrash != nil {
                shownCrash = nil
                interface.dismissTemplate(animated: true, completion: nil)
            }
            return false
        }
        guard shownCrash != check.id else { return true }
        shownCrash = check.id
        let ok = CPAlertAction(title: "I'm OK", style: .cancel) { [weak self] _ in
            self?.engine.cancelCrashAlert()
        }
        let send = CPAlertAction(title: "Send alert", style: .destructive) { [weak self] _ in
            self?.engine.sendCrashAlert()
        }
        let alert = CPAlertTemplate(titleVariants: ["Urgent! Possible crash. Are you OK? Family contacts get an alert in 30 seconds.",
                                                    "Urgent! Possible crash. Are you OK?"],
                                    actions: [ok, send])
        if interface.presentedTemplate != nil {
            interface.dismissTemplate(animated: false) { _, _ in
                interface.presentTemplate(alert, animated: true, completion: nil)
            }
        } else {
            interface.presentTemplate(alert, animated: true, completion: nil)
        }
        return true
    }

    /// A pop-up on the car's screen once for each new warning, the same ones the phone pops up.
    /// Urgent ones start with "Urgent!". Closed ones stay in the Alerts tab while they last.
    private func warnAboutNewUrgentProblems() {
        guard let interface else { return }
        let groups = AlertGroup.from(engine.active)
        let keys = Set(groups.map(\.popupKey))
        shownAlerts.formIntersection(keys)          // ended ones can pop up again if they come back
        guard interface.presentedTemplate == nil,
              let next = groups.first(where: { !shownAlerts.contains($0.popupKey) }) else { return }
        shownAlerts.insert(next.popupKey)
        let head = (next.isUrgent ? "Urgent! " : "Warning: ") + next.title
        // The car shows the longest of these that fits its screen.
        var variants: [String] = []
        if !next.advice.isEmpty { variants.append(head + ". " + next.advice) }
        variants.append(head)
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            self?.interface?.dismissTemplate(animated: true, completion: nil)
        }
        interface.presentTemplate(CPAlertTemplate(titleVariants: variants, actions: [ok]), animated: true, completion: nil)
    }
}
