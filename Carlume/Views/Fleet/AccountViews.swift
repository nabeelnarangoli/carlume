import SwiftUI

/// The first screen: pick Driver, Fleet manager or Guest.
struct LoginView: View {
    @ObservedObject private var account = Account.shared
    @State private var role: Role?

    enum Role: Hashable { case driver, manager }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        Image(systemName: "car.side.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.cyan)
                            .frame(width: 84, height: 84)
                            .background(Color(red: 0.05, green: 0.09, blue: 0.18), in: RoundedRectangle(cornerRadius: 20))
                        Text("Carlume").font(.largeTitle.bold())
                        Text("Your car's health, live").foregroundStyle(.secondary)
                    }
                    .padding(.top, 30)

                    Text("How will you use Carlume?").font(.headline).frame(maxWidth: .infinity, alignment: .leading)

                    RoleCard(icon: "steeringwheel", tint: .green, title: "Driver",
                             text: "Sign in with your company account. Do your daily vehicle checks, and your car's status goes to your manager.",
                             enabled: Backend.configured) { role = .driver }
                    RoleCard(icon: "building.2.fill", tint: .indigo, title: "Fleet manager",
                             text: "See every vehicle in your fleet: warnings, fault codes, daily checks, fuel, service and trips.",
                             enabled: Backend.configured) { role = .manager }
                    RoleCard(icon: "person.fill", tint: .orange, title: "Continue as guest",
                             text: "For your own car. No account needed, and everything stays on this iPhone.",
                             enabled: true) { account.useWithoutAccount() }

                    if !Backend.configured {
                        Text("Driver and manager sign-in need the server details in Info.plist. Guest works now.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .navigationDestination(item: $role) { r in SignInForm(manager: r == .manager) }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct RoleCard: View {
    let icon: String
    let tint: Color
    let title: String
    let text: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(text).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// Sign in as a driver or a manager. Only managers can make an account here; drivers get
/// their login from their fleet manager.
private struct SignInForm: View {
    let manager: Bool
    @ObservedObject private var account = Account.shared
    @State private var email = ""
    @State private var password = ""
    @State private var signingUp = false

    var body: some View {
        Form {
            Section {
                TextField(manager ? "Email" : "Driver ID or email", text: $email)
                    .textContentType(.username).keyboardType(manager ? .emailAddress : .asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
                Button {
                    Task { await account.signIn(email: email, password: password) }
                } label: {
                    HStack {
                        Text("Sign in").bold()
                        if account.busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(account.busy || email.isEmpty || password.isEmpty)
                if let m = account.message { Text(m).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Label(manager ? "Fleet manager" : "Driver", systemImage: manager ? "building.2.fill" : "steeringwheel")
            } footer: {
                Text(manager ? "Use the same account as the Carlume web portal."
                             : "Use the driver ID and password your fleet manager gave you.")
            }

            if manager {
                Section {
                    Button { signingUp = true } label: {
                        Label("Create a manager account", systemImage: "person.badge.plus")
                    }
                    Button("Forgot password") { Task { await account.resetPassword(email: email) } }
                        .disabled(email.isEmpty)
                } footer: {
                    Text("New to Carlume? Create an account, pick a plan and add your vehicles and drivers.")
                }
            } else {
                Section {
                    Label {
                        Text("Don't have an account, or forgot your password? Contact your fleet manager. They create driver logins and can set a new password.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "person.crop.circle.badge.questionmark").foregroundStyle(.orange)
                    }
                }
            }
        }
        .navigationTitle("Sign in")
        .onAppear { account.message = nil }
        .navigationDestination(isPresented: $signingUp) { ManagerSignUpView() }
    }
}

// MARK: - Manager sign-up: details, then plan, then payment

struct PlanRow: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let price_usd_month: Double
    let vehicle_limit: Int
    let features: String
    var free: Bool { price_usd_month == 0 }
}

private struct ManagerSignUpView: View {
    @ObservedObject private var account = Account.shared
    @State private var step = 0
    @State private var name = ""
    @State private var company = ""
    @State private var email = ""
    @State private var password = ""
    @State private var plans: [PlanRow] = []
    @State private var plan: PlanRow?
    @State private var loadError: String?
    @State private var paying = false
    @State private var paid = false

    var body: some View {
        VStack(spacing: 0) {
            StepBar(step: step, titles: ["Account", "Plan", "Payment"])
                .padding(.horizontal).padding(.top, 8)
            Group {
                switch step {
                case 0: detailsStep
                case 1: planStep
                default: paymentStep
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)))
        }
        .animation(.easeInOut(duration: 0.25), value: step)
        .navigationTitle("Create account")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { account.message = nil }
        .task {
            do {
                plans = try await Backend.publicSelect("plans?select=id,name,price_usd_month,vehicle_limit,features&active=eq.true&order=sort",
                                                       as: PlanRow.self)
                plan = plans.first
            } catch { loadError = error.localizedDescription }
        }
    }

    private var detailsStep: some View {
        Form {
            Section {
                TextField("Your name", text: $name).textContentType(.name)
                TextField("Company or fleet name", text: $company).textContentType(.organizationName)
                TextField("Email", text: $email)
                    .textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password (at least 8 characters)", text: $password).textContentType(.newPassword)
            } footer: {
                Text("You'll use this email and password in the app and on the Carlume web portal.")
            }
            Section {
                Button { step = 1 } label: { Text("Next: choose a plan").bold().frame(maxWidth: .infinity) }
                    .disabled(name.isEmpty || company.isEmpty || !email.contains("@") || password.count < 8)
            }
        }
    }

    private var planStep: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let loadError { Text(loadError).font(.footnote).foregroundStyle(.orange) }
                if plans.isEmpty && loadError == nil { ProgressView().padding() }
                ForEach(plans) { p in
                    Button { plan = p } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: plan == p ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(plan == p ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(p.name).font(.headline)
                                    Spacer()
                                    Text(p.free ? "Free" : "$\(Int(p.price_usd_month)) / month").font(.headline)
                                }
                                Text("Up to \(p.vehicle_limit) vehicles").font(.subheadline).foregroundStyle(.secondary)
                                Text(p.features).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(plan == p ? Color.accentColor : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
                HStack {
                    Button("Back") { step = 0 }
                    Spacer()
                    Button { step = 2 } label: { Text(plan?.free == true ? "Next: confirm" : "Next: payment").bold() }
                        .buttonStyle(.borderedProminent).disabled(plan == nil)
                }
                .padding(.top, 6)
            }
            .padding()
        }
    }

    private var paymentStep: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let plan {
                    // A card-shaped summary of what's being bought.
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "car.side.fill").font(.title2)
                            Spacer()
                            Text(plan.free ? "FREE" : "MONTHLY").font(.caption.bold()).opacity(0.8)
                        }
                        Spacer(minLength: 8)
                        Text("Carlume \(plan.name)").font(.title2.bold())
                        Text("Up to \(plan.vehicle_limit) vehicles · \(company)").font(.subheadline).opacity(0.9)
                        Text(plan.free ? "$0" : "$\(Int(plan.price_usd_month)) / month").font(.title.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(20)
                    .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
                    .background(LinearGradient(colors: plan.free ? [.teal, .blue] : [.indigo, .purple],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 22))

                    if !plan.free {
                        Label("Demo payment: no card is asked for and no money is taken. Your account starts on the Free plan.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                        if paid {
                            Label("Payment done (demo)", systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }

                if let m = account.message { Text(m).font(.footnote).foregroundStyle(.orange) }

                Button {
                    Task { await finish() }
                } label: {
                    HStack {
                        if paying || account.busy { ProgressView().tint(.white) }
                        Text(buttonTitle).bold()
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .foregroundStyle(.white)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(paying || account.busy || plan == nil)

                Button("Back") { step = 1 }.disabled(paying || account.busy)
            }
            .padding()
            .animation(.spring(duration: 0.4), value: paid)
        }
    }

    private var buttonTitle: String {
        guard let plan else { return "Create my account" }
        if paying { return "Processing payment…" }
        if plan.free || paid { return "Create my account" }
        return "Pay $\(Int(plan.price_usd_month)) (demo)"
    }

    @MainActor private func finish() async {
        if let plan, !plan.free, !paid {
            // Demo only: pretend to process a payment, then carry on.
            paying = true
            try? await Task.sleep(for: .seconds(1.5))
            paying = false
            paid = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            try? await Task.sleep(for: .seconds(0.6))
        }
        UserDefaults.standard.set(plan?.id, forKey: "account.wantedPlan")
        await account.signUp(email: email, password: password, name: name, manager: true, fleetName: company)
    }
}

private struct StepBar: View {
    let step: Int
    let titles: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(titles.indices, id: \.self) { i in
                VStack(spacing: 4) {
                    Capsule().fill(i <= step ? Color.accentColor : Color.secondary.opacity(0.25)).frame(height: 4)
                    Text(titles[i]).font(.caption2.weight(i == step ? .bold : .regular))
                        .foregroundStyle(i <= step ? .primary : .secondary)
                }
            }
        }
    }
}

/// A driver links this phone to a fleet vehicle with the 6-character code from the manager.
struct JoinVehicleView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = Account.shared
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Vehicle code, e.g. K7Q3XA", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.title3.monospaced())
                    Button {
                        Task {
                            await account.joinVehicle(code: code)
                            if account.myVehicle != nil { dismiss() }
                        }
                    } label: {
                        HStack {
                            Text("Join vehicle").bold()
                            if account.busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).count < 6 || account.busy)
                    if let m = account.message { Text(m).font(.footnote).foregroundStyle(.orange) }
                } footer: {
                    Text("Your fleet manager gives each vehicle a code. Once joined, this phone sends the vehicle's warnings, fault codes, battery, fuel, odometer and trips to your manager. It never sends your location.")
                }
            }
            .navigationTitle("Join a fleet vehicle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
        }
    }
}

/// The Account part of Settings.
struct AccountSection: View {
    @ObservedObject private var account = Account.shared
    @State private var joining = false
    @State private var newFleet = false
    @State private var fleetName = ""

    var body: some View {
        Section {
            switch account.mode {
            case .solo, .signedOut:
                Text("Using Carlume as a guest.").foregroundStyle(.secondary)
                Button("Sign in or create an account") { account.backToSignIn() }
            case .driver, .manager:
                LabeledContent("Signed in", value: account.email)
                if let v = account.myVehicle {
                    LabeledContent("Fleet vehicle", value: v.name)
                    NavigationLink { CheckHistoryView() } label: {
                        Label("My daily checks", systemImage: "checklist")
                    }
                    Button("Stop reporting for \(v.name)", role: .destructive) { Task { await account.leaveVehicle() } }
                } else {
                    Button("Join a fleet vehicle with a code") { joining = true }
                }
                if account.isManager {
                    Button("Open the fleet manager view") { account.switchToManager() }
                } else {
                    Button("Start a fleet of my own") { newFleet = true }
                }
                Button("Sign out", role: .destructive) { account.signOut() }
            }
        } header: {
            Text("Account")
        } footer: {
            Text(account.myVehicle == nil ? "" : "This phone sends this vehicle's status to your fleet manager about once a minute while connected, plus warnings and trips. Not your location.")
        }
        .sheet(isPresented: $joining) { JoinVehicleView() }
        .alert("Name your fleet", isPresented: $newFleet) {
            TextField("Company or fleet name", text: $fleetName)
            Button("Create") { Task { await account.createFleet(name: fleetName.isEmpty ? "My fleet" : fleetName) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}
