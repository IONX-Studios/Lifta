import AuthenticationServices
import CryptoKit
import SwiftData
import SwiftUI

// Crew: friends and their finished workouts, on Supabase (tables and rules: supabase/migrations). Plain HTTPS calls, no SDK.
// The address and publishable key come from the build (see ci and README), so the public repo holds neither; without them
// the Crew tab only offers sending workouts by link.

struct CrewConfig {
    let url: URL, key: String
    static let current = CrewConfig(Bundle.main.infoDictionary)

    init?(_ info: [String: Any]?) {
        guard let u = info?["SupabaseURL"] as? String, let url = URL(string: u), url.scheme == "https", url.host != nil,
              let k = info?["SupabaseKey"] as? String, !k.isEmpty else { return nil }
        self.url = url
        key = k
    }
}

struct CrewFailure: LocalizedError {
    let status: Int, message: String
    var errorDescription: String? { message }
}

/// Tokens for the signed-in person. Kept in the Keychain.
struct CrewSession: Codable, Equatable {
    var access: String, refresh: String, expires: Date, user: String
    /// Name from Google and the like, to prefill the profile.
    var name: String?

    private struct Reply: Decodable {
        struct User: Decodable {
            struct Meta: Decodable { let full_name: String?, name: String? }
            let id: String, user_metadata: Meta?
        }
        let access_token: String, refresh_token: String, expires_in: Double, user: User
    }

    init(reply: Data, now: Date = .now) throws {
        let r = try JSONDecoder().decode(Reply.self, from: reply)
        access = r.access_token
        refresh = r.refresh_token
        expires = now.addingTimeInterval(r.expires_in)
        user = r.user.id
        name = r.user.user_metadata?.full_name ?? r.user.user_metadata?.name
    }

    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "lifta.crew", kSecAttrAccount: "session"]

    static func load() -> CrewSession? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(CrewSession.self, from: d)
    }

    static func store(_ s: CrewSession?) {
        SecItemDelete(item as CFDictionary)
        guard let s, let d = try? JSONEncoder().encode(s) else { return }
        let status = SecItemAdd(item.merging([kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a } as CFDictionary, nil)
        if status != errSecSuccess { print("Crew: couldn't save the sign-in (\(status))") }
    }
}

/// Proves the app that finishes a browser sign-in is the one that started it.
enum PKCE {
    static func url64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func verifier() -> String { url64(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }
    static func challenge(_ verifier: String) -> String { url64(Data(SHA256.hash(data: Data(verifier.utf8)))) }
}

struct CrewExercise: Codable, Equatable { var exercise: String; var sets: Int; var best: String? }

struct CrewPost: Decodable, Identifiable, Equatable {
    struct Person: Decodable, Equatable { let name: String }
    struct Reaction: Decodable, Equatable { let owner: String }
    let id: String, owner: String, name: String, started_at: Date, minutes: Int, sets: Int, volume: Double
    let exercises: [CrewExercise]
    let profiles: Person?
    var reactions: [Reaction]

    /// Postgres writes "2026-12-14T04:31:14.123456+00:00"; the fraction is dropped.
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { c in
            let s = try c.singleValueContainer().decode(String.self).replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            guard let date = ISO8601DateFormatter().date(from: s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Not a date: \(s)"))
            }
            return date
        }
        return d
    }
}

/// What a finished workout shares: no photos, notes, body weight or health data.
struct CrewDraft: Encodable, Equatable {
    let name: String, started_at: String, minutes: Int, sets: Int, volume: Int, exercises: [CrewExercise]

    init?(_ w: Workout) {
        let hard = w.allSets.filter(\.isHard)
        guard w.end != nil, !hard.isEmpty else { return nil }
        name = w.name.isEmpty ? "Workout" : String(w.name.prefix(80))
        started_at = ISO8601DateFormatter().string(from: w.start)
        minutes = min(1440, w.minutes)
        sets = min(500, hard.count)
        volume = Int(hard.reduce(0.0) { $0 + $1.weight * Double($1.reps) })
        exercises = w.sortedEntries.prefix(40).compactMap { e in
            let s = e.sets.filter(\.isHard)
            guard let top = s.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) else { return nil }
            let label = Bodyweight.label(top.weight, bodyweight: Bodyweight.check(e.exerciseName, equipment: e.equipment))
            return CrewExercise(exercise: String(e.exerciseName.prefix(80)), sets: s.count, best: "\(label) × \(top.reps)")
        }
    }
}

struct CrewFriend: Identifiable, Equatable {
    enum State { case friend, theyAsked, youAsked }
    let id: String, name: String, state: State
}

@MainActor @Observable final class Crew {
    static let shared = Crew()
    static let shareKey = "crewShare", sinceKey = "crewShareSince"
    private static let postedKey = "crewPosted"

    private(set) var session: CrewSession?
    private(set) var name: String?
    private(set) var code: String?
    private(set) var friends: [CrewFriend] = []
    private(set) var posts: [CrewPost] = []
    /// Sign-in options switched on in Supabase, in the order to show them.
    private(set) var providers: [String] = []
    private(set) var emailOn = false
    private(set) var loaded = false
    var problem: String?

    @ObservationIgnored private let config: CrewConfig?
    @ObservationIgnored private var refreshing: Task<CrewSession, Error>?
    @ObservationIgnored private let browser = BrowserSignIn()

    var available: Bool { config != nil }

    init(config: CrewConfig? = CrewConfig.current) {
        self.config = config
        if config != nil { session = CrewSession.load() }
    }

    // MARK: Requests

    private func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil, token: String?, prefer: String? = nil) async throws -> Data {
        guard let config else { throw CrewFailure(status: 0, message: "Crew isn't set up in this build.") }
        var parts = URLComponents(url: config.url.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { parts?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts?.url else { throw CrewFailure(status: 0, message: "Bad address.") }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue(config.key, forHTTPHeaderField: "apikey")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let said = ["msg", "message", "error_description"].compactMap { j?[$0] as? String }.first
            throw CrewFailure(status: status, message: said ?? "Crew didn't answer (\(status)). Try again in a bit.")
        }
        return data
    }

    /// A call as the signed-in person, renewing the sign-in first when it's about to run out.
    private func call(_ method: String, _ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil, prefer: String? = nil) async throws -> Data {
        try await send(method, path, query, body: body, token: try await token(), prefer: prefer)
    }

    private func token() async throws -> String {
        guard let s = session else { throw CrewFailure(status: 401, message: "Sign in first.") }
        if s.expires.timeIntervalSinceNow > 60 { return s.access }
        // Refresh tokens work once, so calls running side by side share one renewal.
        let task = refreshing ?? Task {
            try CrewSession(reply: await send("POST", "auth/v1/token", ["grant_type": "refresh_token"], body: ["refresh_token": s.refresh], token: nil))
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            let new = try await task.value
            if session != nil { set(new) }
            return new.access
        } catch let e as CrewFailure where (400..<500).contains(e.status) && e.status != 429 {
            set(nil) // the sign-in was revoked or is too old
            throw CrewFailure(status: 401, message: "Please sign in again.")
        }
    }

    private func set(_ s: CrewSession?) {
        session = s
        CrewSession.store(s)
        if s == nil { name = nil; code = nil; friends = []; posts = []; loaded = false }
    }

    /// Runs something and shows what went wrong, if anything did.
    @discardableResult
    func attempt(_ work: () async throws -> Void) async -> Bool {
        do { try await work(); problem = nil; return true } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return false }
            print("Crew: \(error)")
            problem = error.localizedDescription
            return false
        }
    }

    // MARK: Sign-in

    static let known = ["apple", "google", "discord", "facebook", "github", "twitch", "spotify"]

    /// Only offers what's switched on in the Supabase dashboard, so turning on Apple later needs no new build.
    func loadProviders() async {
        await attempt {
            struct Settings: Decodable { let external: [String: Bool] }
            let s = try JSONDecoder().decode(Settings.self, from: await send("GET", "auth/v1/settings", token: nil))
            providers = Self.known.filter { s.external[$0] == true }
            emailOn = s.external["email"] == true
        }
    }

    func signIn(with provider: String) async {
        guard let config else { return }
        await attempt {
            let verifier = PKCE.verifier()
            var c = URLComponents(url: config.url.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)
            c?.queryItems = [URLQueryItem(name: "provider", value: provider), URLQueryItem(name: "redirect_to", value: "\(PlanShare.scheme)://auth"),
                             URLQueryItem(name: "code_challenge", value: PKCE.challenge(verifier)), URLQueryItem(name: "code_challenge_method", value: "s256")]
            guard let url = c?.url, let back = try await browser.open(url, scheme: PlanShare.scheme) else { return }
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let code = items.first(where: { $0.name == "code" })?.value else {
                throw CrewFailure(status: 0, message: items.first { $0.name == "error_description" }?.value ?? "That sign-in didn't finish.")
            }
            set(try CrewSession(reply: await send("POST", "auth/v1/token", ["grant_type": "pkce"], body: ["auth_code": code, "code_verifier": verifier], token: nil)))
            try await reload()
        }
    }

    func emailCode(to email: String) async -> Bool {
        struct Body: Encodable { let email: String; let create_user = true }
        return await attempt { _ = try await send("POST", "auth/v1/otp", body: Body(email: email), token: nil) }
    }

    func signIn(email: String, code: String) async {
        await attempt {
            set(try CrewSession(reply: await send("POST", "auth/v1/verify", body: ["type": "email", "email": email, "token": code], token: nil)))
            try await reload()
        }
    }

    func signOut() async {
        if let s = session { _ = try? await send("POST", "auth/v1/logout", ["scope": "local"], token: s.access) } // signed out here either way
        stopSharing()
        set(nil)
    }

    func deleteAccount() async {
        await attempt {
            _ = try await call("POST", "rest/v1/rpc/delete_account")
            stopSharing()
            set(nil)
        }
    }

    private func stopSharing() {
        for k in [Self.shareKey, Self.sinceKey, Self.postedKey] { UserDefaults.standard.removeObject(forKey: k) }
    }

    // MARK: Friends and feed

    func refresh(_ ctx: ModelContext) async {
        guard session != nil else { return }
        await attempt { try await reload() }
        if name != nil { await share(ctx) }
    }

    private func reload() async throws {
        guard let me = session?.user else { return }
        struct Row: Decodable { let name: String }
        struct Code: Decodable { let code: String }
        struct Pair: Decodable { let requester: String, addressee: String, accepted: Bool, asked: Row?, got: Row? }
        name = try JSONDecoder().decode([Row].self, from: await call("GET", "rest/v1/profiles", ["select": "name", "id": "eq.\(me)"])).first?.name
        loaded = true
        guard name != nil else { return }
        code = try JSONDecoder().decode([Code].self, from: await call("GET", "rest/v1/friend_codes", ["select": "code"])).first?.code
        let pairs = try JSONDecoder().decode([Pair].self, from: await call("GET", "rest/v1/friendships", [
            "select": "requester,addressee,accepted,asked:profiles!friendships_requester_fkey(name),got:profiles!friendships_addressee_fkey(name)"]))
        friends = pairs.map { p in
            let mine = p.requester == me
            return CrewFriend(id: mine ? p.addressee : p.requester, name: (mine ? p.got : p.asked)?.name ?? "Someone",
                              state: p.accepted ? .friend : mine ? .youAsked : .theyAsked)
        }.sorted { $0.name < $1.name }
        posts = try CrewPost.decoder().decode([CrewPost].self, from: await call("GET", "rest/v1/posts", [
            "select": "id,owner,name,started_at,minutes,sets,volume,exercises,profiles!posts_owner_fkey(name),reactions(owner)", "order": "started_at.desc", "limit": "50"]))
    }

    func save(name new: String) async {
        guard let me = session?.user else { return }
        await attempt {
            _ = try await call("POST", "rest/v1/profiles", body: ["id": me, "name": String(new.prefix(40))], prefer: "resolution=merge-duplicates,return=minimal")
            try await reload()
        }
    }

    /// Returns what to tell the person.
    func add(code: String) async -> String? {
        var said: String?
        await attempt {
            let r = try JSONDecoder().decode(String.self, from: await call("POST", "rest/v1/rpc/request_friend", body: ["friend_code": code]))
            said = r == "sent" ? "Request sent. You'll see their workouts once they accept." : r == "friends" ? "You're friends." : "No one has that code. Check it and try again."
            try await reload()
        }
        return said
    }

    private func pair(_ f: CrewFriend) -> [String: String] {
        let me = session?.user ?? ""
        return ["or": "(and(requester.eq.\(me),addressee.eq.\(f.id)),and(requester.eq.\(f.id),addressee.eq.\(me)))"]
    }

    func accept(_ f: CrewFriend) async {
        await attempt { _ = try await call("PATCH", "rest/v1/friendships", pair(f), body: ["accepted": true], prefer: "return=minimal"); try await reload() }
    }

    func remove(_ f: CrewFriend) async {
        await attempt { _ = try await call("DELETE", "rest/v1/friendships", pair(f)); try await reload() }
    }

    func block(_ id: String) async {
        await attempt {
            _ = try await call("POST", "rest/v1/blocks", body: ["blocked": id], prefer: "return=minimal")
            _ = try await call("DELETE", "rest/v1/friendships", pair(CrewFriend(id: id, name: "", state: .friend)))
            try await reload()
        }
    }

    func report(_ p: CrewPost) async {
        await attempt {
            do { _ = try await call("POST", "rest/v1/post_reports", body: ["post": p.id], prefer: "return=minimal") }
            catch let e as CrewFailure where e.status == 409 {} // already reported
            posts.removeAll { $0.id == p.id }
        }
    }

    func liked(_ p: CrewPost) -> Bool { p.reactions.contains { $0.owner == session?.user } }

    func react(_ p: CrewPost) async {
        guard let me = session?.user, let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        let on = liked(p)
        // Show it right away, put it back if the server says no.
        if on { posts[i].reactions.removeAll { $0.owner == me } } else { posts[i].reactions.append(.init(owner: me)) }
        let ok = await attempt {
            if on { _ = try await call("DELETE", "rest/v1/reactions", ["post": "eq.\(p.id)", "owner": "eq.\(me)"]) }
            else { _ = try await call("POST", "rest/v1/reactions", body: ["post": p.id], prefer: "return=minimal") }
        }
        if !ok, let j = posts.firstIndex(where: { $0.id == p.id }) { posts[j].reactions = p.reactions }
    }

    func delete(_ p: CrewPost) async {
        await attempt { _ = try await call("DELETE", "rest/v1/posts", ["id": "eq.\(p.id)"]); posts.removeAll { $0.id == p.id } }
    }

    /// Posts workouts finished since sharing was turned on that haven't been posted. Safe to call often; offline ones go next time.
    func share(_ ctx: ModelContext) async {
        let d = UserDefaults.standard
        guard session != nil, d.bool(forKey: Self.shareKey) else { return }
        let since = Date(timeIntervalSince1970: d.double(forKey: Self.sinceKey))
        let drafts = Store.all(Workout.self, ctx).filter { $0.end != nil && $0.start >= since }.compactMap(CrewDraft.init)
        var posted = Set(d.stringArray(forKey: Self.postedKey) ?? [])
        var new = false
        for draft in drafts where !posted.contains(draft.started_at) {
            let ok = await attempt {
                _ = try await call("POST", "rest/v1/posts", ["on_conflict": "owner,started_at"], body: draft, prefer: "resolution=ignore-duplicates,return=minimal")
            }
            guard ok else { break }
            posted.insert(draft.started_at)
            d.set(Array(posted), forKey: Self.postedKey)
            new = true
        }
        if new { await attempt { try await reload() } }
    }
}

/// The system's sign-in browser. Returns nil when the person closes it.
@MainActor private final class BrowserSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var running: ASWebAuthenticationSession?

    func open(_ url: URL, scheme: String) async throws -> URL? {
        defer { running = nil }
        return try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { back, error in
                if let error {
                    if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { done.resume(returning: nil) } else { done.resume(throwing: error) }
                } else { done.resume(returning: back) }
            }
            s.presentationContextProvider = self
            guard s.canStart else { done.resume(throwing: CrewFailure(status: 0, message: "Couldn't open the sign-in page.")); return }
            running = s
            s.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}

// MARK: - Screens

/// The online half of the Crew tab: sign in → pick a name → friends and feed.
struct CrewHome: View {
    @Environment(\.modelContext) private var ctx
    @AppStorage(Crew.shareKey) private var sharing = false
    @AppStorage(Crew.sinceKey) private var since = 0.0
    @AppStorage(Prefs.profileName) private var profileName = ""
    @State private var crew = Crew.shared
    @State private var newName = ""
    @State private var friendCode = ""
    @State private var said: String?
    @State private var busy = false
    @State private var saving: SharedPlan?
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let p = crew.problem { Label(p, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            if crew.session == nil { CrewSignIn() }
            else if !crew.loaded {
                if crew.problem == nil { ProgressView().frame(maxWidth: .infinity) } else { Button("Try again") { run { await crew.refresh(ctx) } } }
            }
            else if crew.name == nil { pickName }
            else { feed; friendList; account }
        }
        .disabled(busy)
        .task(id: crew.session?.user) { await crew.refresh(ctx) }
        .sheet(item: $saving) { ImportPlanSheet(payload: $0.payload) }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }

    private var pickName: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What should friends call you?").font(.headline)
            TextField("Name", text: $newName).textFieldStyle(.roundedBorder)
            Button("Continue") { run { await crew.save(name: newName.trimmingCharacters(in: .whitespaces)) } }
                .buttonStyle(PrimaryButtonStyle(height: 40)).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .card()
        .onAppear { newName = profileName.isEmpty ? crew.session?.name ?? "" : profileName }
    }

    @ViewBuilder private var feed: some View {
        Eyebrow(text: "Feed")
        Toggle(isOn: Binding(get: { sharing }, set: { on in
            since = Date.now.timeIntervalSince1970 // only workouts from now on, never your history
            sharing = on
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share my finished workouts").font(.subheadline.weight(.semibold))
                Text("Friends see exercises, sets and top weights. Never photos, body weight or health data.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(Color.accent).card()
        if crew.posts.isEmpty { Text("Nothing here yet. Workouts you and your friends share show up here.").font(.subheadline).foregroundStyle(.secondary).card() }
        ForEach(crew.posts) { post($0) }
    }

    private func post(_ p: CrewPost) -> some View {
        let mine = p.owner == crew.session?.user
        let liked = crew.liked(p)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(mine ? "You" : p.profiles?.name ?? "A friend").font(.caption).foregroundStyle(.secondary)
                    Text(p.name).font(.headline)
                }
                Spacer()
                Text(p.started_at.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                Menu {
                    if mine { Button("Delete post", role: .destructive) { run { await crew.delete(p) } } } else {
                        Button("Report") { run { await crew.report(p) } }
                        Button("Block \(p.profiles?.name ?? "this person")", role: .destructive) { run { await crew.block(p.owner) } }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .accessibilityLabel("Options for this post")
            }
            Text("\(p.sets) sets · \(p.minutes) min · \(Int(p.volume).formatted()) lbs").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            ForEach(Array(p.exercises.prefix(5).enumerated()), id: \.offset) { _, e in
                HStack {
                    Text(e.exercise).lineLimit(1)
                    Spacer()
                    Text("\(e.sets) × · best \(e.best ?? "—")").foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.footnote)
            }
            HStack {
                Button { Task { await crew.react(p) } } label: {
                    Label("\(p.reactions.count)", systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup").font(.footnote.weight(.semibold))
                }
                .accessibilityLabel(liked ? "Remove your like, \(p.reactions.count) likes" : "Like, \(p.reactions.count) likes")
                Spacer()
                if !mine, !p.exercises.isEmpty {
                    Button("Save workout") {
                        saving = SharedPlan(payload: .init(name: p.name, from: p.profiles?.name, items: p.exercises.map { .init(exercise: $0.exercise, sets: min(max($0.sets, 1), 10)) }))
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
            .tint(Color.accent)
        }
        .card()
    }

    @ViewBuilder private var friendList: some View {
        Eyebrow(text: "Friends")
        VStack(alignment: .leading, spacing: 12) {
            if let code = crew.code {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Your code").font(.caption).foregroundStyle(.secondary)
                        Text(code).font(.title3.bold().monospaced()).textSelection(.enabled)
                    }
                    Spacer()
                    ShareLink(item: "Add me on Lifta: \(code)") { Label("Share", systemImage: "square.and.arrow.up").font(.footnote.weight(.semibold)) }
                        .buttonStyle(SecondaryButtonStyle(height: 36))
                }
            }
            HStack {
                TextField("A friend's code", text: $friendCode).textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Button("Add") { run { said = await crew.add(code: friendCode); if said != nil { friendCode = "" } } }
                    .buttonStyle(PrimaryButtonStyle(height: 36)).disabled(friendCode.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let said { Text(said).font(.caption).foregroundStyle(.secondary) }
            ForEach(crew.friends) { f in
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).font(.subheadline.weight(.semibold))
                        if f.state != .friend { Text(f.state == .theyAsked ? "Wants to be friends" : "Waiting for them").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if f.state == .theyAsked { Button("Accept") { run { await crew.accept(f) } }.buttonStyle(PrimaryButtonStyle(height: 36)) }
                    Menu {
                        Button(f.state == .friend ? "Remove friend" : "Delete request", role: .destructive) { run { await crew.remove(f) } }
                        Button("Block", role: .destructive) { run { await crew.block(f.id) } }
                    } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                    .accessibilityLabel("Options for \(f.name)")
                }
            }
        }
        .card()
    }

    private var account: some View {
        HStack {
            Text("Signed in as \(crew.name ?? "")").foregroundStyle(.secondary)
            Spacer()
            Button("Sign out") { run { await crew.signOut() } }
            Button("Delete account", role: .destructive) { deleting = true }
        }
        .font(.footnote)
        .confirmationDialog("Delete your Crew account?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { run { await crew.deleteAccount() } }
        } message: { Text("Your friends, posts and likes are deleted for good. Workouts on this iPhone stay.") }
    }
}

struct CrewSignIn: View {
    @State private var crew = Crew.shared
    @State private var email = ""
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to add friends and see each other's workouts. Everything else in Lifta works without an account.").font(.subheadline)
            ForEach(crew.providers, id: \.self) { p in
                Button { run { await crew.signIn(with: p) } } label: { Text("Continue with \(p == "github" ? "GitHub" : p.capitalized)").frame(maxWidth: .infinity) }
                    .buttonStyle(SecondaryButtonStyle(height: 44))
            }
            if crew.emailOn {
                if sent {
                    Text("Enter the code sent to \(email).").font(.caption).foregroundStyle(.secondary)
                    TextField("Code", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).textFieldStyle(.roundedBorder)
                    Button("Sign in") { run { await crew.signIn(email: email, code: code.trimmingCharacters(in: .whitespaces)) } }
                        .buttonStyle(PrimaryButtonStyle(height: 44)).disabled(code.count < 6)
                    Button("Use another email") { sent = false; code = "" }.font(.footnote)
                } else {
                    TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button("Email me a code") { run { email = email.trimmingCharacters(in: .whitespaces); sent = await crew.emailCode(to: email) } }
                        .buttonStyle(PrimaryButtonStyle(height: 44)).disabled(!email.contains("@"))
                }
            }
            if crew.providers.isEmpty && !crew.emailOn { Text(crew.problem == nil ? "Checking sign-in options…" : "Can't reach Crew right now.").font(.caption).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .card()
        .task { await crew.loadProviders() }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
