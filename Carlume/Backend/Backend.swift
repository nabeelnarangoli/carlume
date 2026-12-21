import Foundation
import Security

/// The Carlume server (a Supabase project): accounts, fleets, vehicles and their status.
/// Its address and public key are in Info.plist (CarlumeServerURL, CarlumeServerKey).
/// The public key is meant to be in the app; the database's access rules decide what each
/// signed-in person can read or write.
enum Backend {
    static var url: URL? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "CarlumeServerURL") as? String,
              !s.isEmpty, let u = URL(string: s) else { return nil }
        return u
    }
    static var key: String { Bundle.main.object(forInfoDictionaryKey: "CarlumeServerKey") as? String ?? "" }
    static var configured: Bool { url != nil && !key.isEmpty }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: Session

    struct Session: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var userID: String
        var email: String
    }

    private struct AuthAnswer: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Double?
        let user: AuthUser?
        let id: String?                 // sign-up waiting for email confirmation returns the user itself
        let error_description: String?
        let msg: String?
        let message: String?
    }
    private struct AuthUser: Decodable {
        let id: String
        let email: String?
    }

    private(set) static var session: Session? = Keychain.load()

    static func signOut() {
        session = nil
        Keychain.save(nil)
    }

    /// Creates an account. Returns false when the server wants the email confirmed first.
    static func signUp(email: String, password: String, name: String, role: String, fleetName: String = "") async throws -> Bool {
        let body: [String: Any] = ["email": email, "password": password,
                                   "data": ["full_name": name, "role": role, "fleet_name": fleetName]]
        let a = try await auth("signup", body: body)
        if a.access_token != nil { try store(a); return true }
        return false
    }

    static func signIn(email: String, password: String) async throws {
        let a = try await auth("token?grant_type=password", body: ["email": loginEmail(email), "password": password])
        try store(a)
    }

    static func resetPassword(email: String) async throws {
        _ = try await raw("auth/v1/recover", method: "POST", body: try JSONSerialization.data(withJSONObject: ["email": email]),
                          token: nil)
    }

    private static func auth(_ path: String, body: [String: Any]) async throws -> AuthAnswer {
        let data = try await raw("auth/v1/" + path, method: "POST",
                                 body: try JSONSerialization.data(withJSONObject: body), token: nil, allowError: true)
        let a = try JSONDecoder().decode(AuthAnswer.self, from: data)
        if a.error_description != nil || a.msg != nil || (a.access_token == nil && a.user == nil && a.id == nil) {
            throw Failure(message: a.error_description ?? a.msg ?? a.message ?? "Sign-in didn't work. Check the email and password.")
        }
        return a
    }

    private static func store(_ a: AuthAnswer) throws {
        guard let access = a.access_token, let refresh = a.refresh_token, let user = a.user else {
            throw Failure(message: "The server didn't return a session.")
        }
        let s = Session(accessToken: access, refreshToken: refresh,
                        expiresAt: Date().addingTimeInterval((a.expires_in ?? 3600) - 60),
                        userID: user.id, email: user.email ?? "")
        session = s
        Keychain.save(s)
    }

    /// A valid access token, refreshed when it's about to run out.
    static func token() async throws -> String {
        guard var s = session else { throw Failure(message: "Not signed in.") }
        if Date() < s.expiresAt { return s.accessToken }
        let a = try await auth("token?grant_type=refresh_token", body: ["refresh_token": s.refreshToken])
        guard let access = a.access_token, let refresh = a.refresh_token else {
            signOut()
            throw Failure(message: "Please sign in again.")
        }
        s.accessToken = access
        s.refreshToken = refresh
        s.expiresAt = Date().addingTimeInterval((a.expires_in ?? 3600) - 60)
        session = s
        Keychain.save(s)
        return access
    }

    // MARK: Data

    /// GET rows: path like "vehicles?select=*&fleet_id=eq.<id>".
    static func select<T: Decodable>(_ path: String, as: T.Type) async throws -> [T] {
        let data = try await raw("rest/v1/" + path, method: "GET", body: nil, token: try await token())
        return try decoder.decode([T].self, from: data)
    }

    /// GET rows anyone may read, such as the plans, without signing in.
    static func publicSelect<T: Decodable>(_ path: String, as: T.Type) async throws -> [T] {
        let data = try await raw("rest/v1/" + path, method: "GET", body: nil, token: nil)
        return try decoder.decode([T].self, from: data)
    }

    /// Insert or update rows (upsert on the primary key).
    static func upsert<T: Encodable>(_ table: String, _ rows: [T], onConflict: String? = nil) async throws {
        var path = "rest/v1/" + table
        if let c = onConflict { path += "?on_conflict=" + c }
        _ = try await raw(path, method: "POST", body: try encoder.encode(rows), token: try await token(),
                          prefer: "resolution=merge-duplicates,return=minimal")
    }

    static func insert<T: Encodable>(_ table: String, _ rows: [T]) async throws {
        _ = try await raw("rest/v1/" + table, method: "POST", body: try encoder.encode(rows), token: try await token(),
                          prefer: "return=minimal")
    }

    /// Insert one row given as a dictionary (NSNull for empty values).
    static func insertFields(_ table: String, _ fields: [String: Any]) async throws {
        _ = try await raw("rest/v1/" + table, method: "POST",
                          body: try JSONSerialization.data(withJSONObject: [fields]), token: try await token(),
                          prefer: "return=minimal")
    }

    static func update(_ pathWithFilter: String, _ fields: [String: Any]) async throws {
        _ = try await raw("rest/v1/" + pathWithFilter, method: "PATCH",
                          body: try JSONSerialization.data(withJSONObject: fields), token: try await token(),
                          prefer: "return=minimal")
    }

    static func delete(_ pathWithFilter: String) async throws {
        _ = try await raw("rest/v1/" + pathWithFilter, method: "DELETE", body: nil, token: try await token(),
                          prefer: "return=minimal")
    }

    /// Calls one of the server functions in supabase/functions.
    @discardableResult
    static func function(_ name: String, _ body: [String: Any]) async throws -> Data {
        try await raw("functions/v1/" + name, method: "POST",
                      body: try JSONSerialization.data(withJSONObject: body), token: try await token())
    }

    /// Driver IDs without an @ sign in as an address on a domain that can never receive mail.
    static let driverDomain = "drivers.carlume.invalid"
    static func loginEmail(_ login: String) -> String {
        let l = login.trimmingCharacters(in: .whitespaces).lowercased()
        return l.contains("@") ? l : l + "@" + driverDomain
    }
    static func shownLogin(_ email: String) -> String {
        email.hasSuffix("@" + driverDomain) ? String(email.dropLast(driverDomain.count + 1)) : email
    }

    /// Calls a database function (create_fleet, join_vehicle, ...). Returns its raw JSON answer.
    @discardableResult
    static func rpc(_ name: String, _ args: [String: Any] = [:]) async throws -> Data {
        try await raw("rest/v1/rpc/" + name, method: "POST",
                      body: try JSONSerialization.data(withJSONObject: args), token: try await token())
    }

    // MARK: HTTP

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: s) { return date }
            throw Failure(message: "Bad date \(s)")
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static func raw(_ path: String, method: String, body: Data?, token: String?,
                            prefer: String? = nil, allowError: Bool = false) async throws -> Data {
        guard let base = url, let full = URL(string: path, relativeTo: base) else {
            throw Failure(message: "Fleet mode isn't set up in this copy of the app yet.")
        }
        var req = URLRequest(url: full)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = 20
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer " + (token ?? key), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) && !allowError {
            struct E: Decodable { let message: String?; let msg: String?; let hint: String?; let error: String? }
            let e = try? JSONDecoder().decode(E.self, from: data)
            throw Failure(message: e?.error ?? e?.message ?? e?.msg ?? "The server answered with error \(code).")
        }
        return data
    }
}

/// Keeps the sign-in session in the iPhone's Keychain, not in plain settings.
enum Keychain {
    private static let account = "carlume.session"

    static func save(_ s: Backend.Session?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let s, let data = try? JSONEncoder().encode(s) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> Backend.Session? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Backend.Session.self, from: data)
    }
}
