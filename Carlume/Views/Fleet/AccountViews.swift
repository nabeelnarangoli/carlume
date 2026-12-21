import SwiftUI

/// The first screen: sign in as a driver or a manager, or use the app on your own.
struct LoginView: View {
    @ObservedObject private var account = Account.shared
    @State private var manager = false
    @State private var creating = false
    @State private var name = ""
    @State private var fleetName = ""
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "car.side.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.cyan)
                            .frame(width: 80, height: 80)
                            .background(Color(red: 0.05, green: 0.09, blue: 0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        Text("Carlume").font(.largeTitle.bold())
                        Text("Your car's health, live").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                if Backend.configured {
                    Section {
                        Picker("I am a", selection: $manager) {
                            Text("Driver").tag(false)
                            Text("Fleet manager").tag(true)
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        Text(manager
                             ? "Managers see every vehicle in their fleet: warnings, fault codes, battery, fuel, service and trips."
                             : "Drivers use the app in the car as usual. With a code from your manager, your vehicle's status goes to your manager too.")
                    }

                    Section {
                        if creating {
                            TextField("Your name", text: $name).textContentType(.name)
                            if manager {
                                TextField("Company or fleet name", text: $fleetName).textContentType(.organizationName)
                            }
                        }
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress).keyboardType(.emailAddress)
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
                    } footer: {
                        Text(creating ? "Password: at least 6 characters." : "")
                    }

                    Section {
                        Button(creating ? "I already have an account" : "Create an account") { creating.toggle() }
                        if !creating {
                            Button("Forgot password") { Task { await account.resetPassword(email: email) } }
                                .disabled(email.isEmpty)
                        }
                    }
                } else {
                    Section {
                        Text("Driver and manager sign-in isn't switched on in this copy of the app yet.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button("Use without an account") { account.useWithoutAccount() }
                } footer: {
                    Text("Everything for your own car works without an account. Your data stays on this iPhone.")
                }
            }
            .navigationBarHidden(true)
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
                Text("Using Carlume without an account.").foregroundStyle(.secondary)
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
