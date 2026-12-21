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

/// Sign in or create an account, as a driver or a manager.
private struct SignInForm: View {
    let manager: Bool
    @ObservedObject private var account = Account.shared
    @State private var creating = false
    @State private var name = ""
    @State private var fleetName = ""
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        Form {
            Section {
                if creating {
                    TextField("Your name", text: $name).textContentType(.name)
                    if manager {
                        TextField("Company or fleet name", text: $fleetName).textContentType(.organizationName)
                    }
                }
                TextField(manager || creating ? "Email" : "Driver ID or email", text: $email)
                    .textContentType(.username).keyboardType(manager || creating ? .emailAddress : .asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(creating ? .newPassword : .password)
                Button {
                    Task {
                        if creating {
                            await account.signUp(email: email, password: password, name: name,
                                                 manager: manager, fleetName: fleetName)
                        } else {
                            await account.signIn(email: email, password: password)
                        }
                    }
                } label: {
                    HStack {
                        Text(creating ? "Create account" : "Sign in").bold()
                        if account.busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(account.busy || email.isEmpty || password.count < 6 || (creating && name.isEmpty))
                if let m = account.message { Text(m).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Label(manager ? "Fleet manager" : "Driver", systemImage: manager ? "building.2.fill" : "steeringwheel")
            } footer: {
                Text(creating
                     ? "Password: at least 6 characters."
                     : (manager ? "Use the same account as the Carlume web portal."
                                : "Use the driver ID and password your manager gave you."))
            }

            Section {
                if manager {
                    Button(creating ? "I already have an account" : "Create a manager account") { creating.toggle() }
                }
                if !creating {
                    if manager || email.contains("@") {
                        Button("Forgot password") { Task { await account.resetPassword(email: email) } }
                            .disabled(email.isEmpty)
                    } else {
                        Text("Forgot your password? Ask your manager to set a new one.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(creating ? "Create account" : "Sign in")
        .onAppear { account.message = nil }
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
