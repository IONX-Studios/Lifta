import CoreImage.CIFilterBuiltins
import MultipeerConnectivity
import SwiftData
import SwiftUI
import VisionKit

/// Training with someone: a partner logged on this phone, or a linked phone nearby.
@MainActor enum Duo {
    // MARK: Your profile (what a partner scans)

    static var myID: String {
        let d = UserDefaults.standard
        if let id = d.string(forKey: Prefs.profileID) { return id }
        let id = UUID().uuidString
        d.set(id, forKey: Prefs.profileID)
        return id
    }
    static var myName: String {
        let n = UserDefaults.standard.string(forKey: Prefs.profileName)?.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? "Me" : n
    }
    static var myCode: String { "lifta:\(myID):\(myName)" }

    nonisolated static func parse(_ code: String) -> (id: String, name: String)? {
        let p = code.split(separator: ":", maxSplits: 2).map(String.init)
        guard p.count == 3, p[0] == "lifta", !p[1].isEmpty, !p[2].isEmpty else { return nil }
        return (p[1], p[2])
    }

    // MARK: Partner on this phone

    static func start(_ p: Partner, in w: Workout, goal: Goal, _ ctx: ModelContext) {
        if w.partnerUID != p.uid { for e in w.entries { clearPending(e, ctx) } } // switching partners: the old one's unlogged sets go
        w.partnerUID = p.uid
        w.duo = true
        for e in w.entries where e.partnerCurrent == nil && !e.isComplete { fill(e, partner: p.uid, goal: goal, ctx) }
        AppState.partnerTimer.who = p.name
        try? ctx.save()
    }

    static func stop(_ w: Workout, _ ctx: ModelContext) {
        for e in w.entries { clearPending(e, ctx) }
        w.partnerUID = nil
        AppState.partnerTimer.stop()
        try? ctx.save()
    }

    /// Removes the partner's sets that weren't logged yet.
    static func clearPending(_ e: WorkoutExercise, _ ctx: ModelContext) {
        for s in e.partnerSets where !s.done { e.partnerSets.removeAll { $0 === s }; ctx.delete(s) }
    }

    /// The partner's sets from their latest finished session of an exercise.
    static func lastSession(_ name: String, partner: String, _ ctx: ModelContext) -> [PartnerSet] {
        let d = FetchDescriptor<PartnerSet>(predicate: #Predicate { $0.partnerUID == partner && $0.exerciseName == name && $0.done })
        let done = ((try? ctx.fetch(d)) ?? []).filter { $0.entry?.workout?.end != nil }
        guard let latest = done.compactMap({ $0.entry?.workout?.start }).max() else { return [] }
        return done.filter { $0.entry?.workout?.start == latest }.sorted { $0.order < $1.order }
    }

    /// Gives the partner the same number of sets you have left, progressed from their own last session.
    /// ponytail: partner weights aren't gym-calibrated; add when partners train at more than one gym.
    static func fill(_ e: WorkoutExercise, partner: String, goal: Goal, _ ctx: ModelContext) {
        let count = max(1, e.sets.filter { !$0.done && !$0.skipped && $0.kind != SetKind.warmup.rawValue }.count)
        let range = goal.reps(compound: e.isCompound)
        let inc = Progression.increment(equipment: e.equipment, compound: e.isCompound)
        let last = lastSession(e.exerciseName, partner: partner, ctx)
        let first = (e.partnerSets.map(\.order).max() ?? -1) + 1
        for i in 0..<count {
            let s: PartnerSet
            if !last.isEmpty {
                let p = last[min(i, last.count - 1)]
                let n = Progression.next(after: SetTarget(weight: p.weight, reps: p.reps, rir: p.rir), range: range, targetRIR: goal.targetRIR, increment: inc)
                s = PartnerSet(partnerUID: partner, exerciseName: e.exerciseName, order: first + i, weight: n.weight, reps: n.reps, rir: n.rir,
                               prevText: "\(fmtWeight(p.weight))×\(p.reps)")
            } else {
                s = PartnerSet(partnerUID: partner, exerciseName: e.exerciseName, order: first + i, weight: 0, reps: range.lowerBound, rir: goal.targetRIR)
            }
            ctx.insert(s)
            e.partnerSets.append(s)
        }
    }

    /// Logs a partner set and runs only the partner's rest timer.
    static func toggle(_ s: PartnerSet, in e: WorkoutExercise, workout w: Workout, _ ctx: ModelContext) {
        let timer = AppState.partnerTimer
        s.done.toggle()
        guard s.done else { s.doneAt = nil; s.restTaken = nil; return }
        let now = Date.now
        if let prev = w.entries.flatMap(\.partnerSets).compactMap(\.doneAt).max() { s.restTaken = min(Int(now.timeIntervalSince(prev)), 900) }
        s.doneAt = now
        let anyLeft = w.entries.contains { $0.partnerCurrent != nil }
        let partnerNext = Store.partners(e).contains { $0.order > e.order && $0.partnerCurrent != nil }
        if !anyLeft || partnerNext { timer.stop() } else { timer.begin(e.restSeconds) }
        try? ctx.save()
    }

    static func addSet(in e: WorkoutExercise, partner: String, _ ctx: ModelContext) {
        let last = e.sortedPartnerSets.last
        let s = PartnerSet(partnerUID: partner, exerciseName: e.exerciseName, order: (last?.order ?? -1) + 1,
                           weight: last?.weight ?? 0, reps: last?.reps ?? 8, rir: last?.rir ?? 2)
        ctx.insert(s)
        e.partnerSets.append(s)
    }

    /// How many finished workouts you did together.
    static func workoutsTogether(_ p: Partner, _ ctx: ModelContext) -> Int {
        let uid = p.uid
        let d = FetchDescriptor<PartnerSet>(predicate: #Predicate { $0.partnerUID == uid && $0.done })
        return Set(((try? ctx.fetch(d)) ?? []).compactMap { $0.entry?.workout?.end != nil ? $0.entry?.workout?.start : nil }).count
    }

    /// The partner's workouts as a backup file their own Lifta imports (Settings › Restore).
    static func export(_ p: Partner, _ ctx: ModelContext) throws -> URL {
        let uid = p.uid
        let d = FetchDescriptor<PartnerSet>(predicate: #Predicate { $0.partnerUID == uid && $0.done })
        let sets = ((try? ctx.fetch(d)) ?? []).filter { $0.entry?.workout?.end != nil }
        let workouts = Dictionary(grouping: sets) { $0.entry?.workout?.persistentModelID }.compactMap { _, ss -> Backup.WorkoutRow? in
            guard let w = ss.first?.entry?.workout else { return nil }
            let mine = Dictionary(grouping: ss) { $0.entry?.persistentModelID }
            return Backup.row(w, pump: [:]) { e in
                mine[e.persistentModelID]?.sorted { $0.order < $1.order }.map {
                    Backup.SetRow(order: $0.order, weight: $0.weight, reps: $0.reps, rir: $0.rir, kind: SetKind.regular.rawValue, done: true, doneAt: $0.doneAt, rest: $0.restTaken)
                }
            }
        }.sorted { $0.start < $1.start }
        let f = Backup.File(exported: .now, workouts: workouts, body: [], measurements: [], plans: [], customExercises: [])
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let safe = p.name.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Lifta-\(safe.isEmpty ? "partner" : safe)-workouts.json")
        try enc.encode(f).write(to: url)
        return url
    }
}

// MARK: - Linked phones (nearby, no internet)

/// What a linked phone shows about the other person.
struct PeerStatus: Codable, Equatable {
    var name: String
    var exercise: String
    var detail: String
    var restStart: Date?
    var restTarget: Int
}

/// Two phones in one workout over MultipeerConnectivity: each logs its own sets and sees the other's exercise and rest.
@Observable final class DuoLink: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    static let shared = DuoLink()
    private static let service = "lifta-duo"

    var searching = false
    var connected: String?
    var peer: PeerStatus?

    @ObservationIgnored private var me: MCPeerID?
    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var lastSent: PeerStatus?

    @MainActor func start(name: String) {
        stop()
        // A short tag keeps two phones both called "Me" apart; it's cut off before showing the name.
        let id = MCPeerID(displayName: "\(name.prefix(40))#\(Duo.myID.prefix(6))")
        let s = MCSession(peer: id, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        let a = MCNearbyServiceAdvertiser(peer: id, discoveryInfo: nil, serviceType: Self.service)
        a.delegate = self
        let b = MCNearbyServiceBrowser(peer: id, serviceType: Self.service)
        b.delegate = self
        me = id; session = s; advertiser = a; browser = b
        a.startAdvertisingPeer()
        b.startBrowsingForPeers()
        searching = true
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        session = nil; advertiser = nil; browser = nil; lastSent = nil
        searching = false; connected = nil; peer = nil
    }

    private static func shown(_ peerName: String) -> String { String(peerName.split(separator: "#").first ?? Substring(peerName)) }

    func send(_ s: PeerStatus) {
        guard let session, !session.connectedPeers.isEmpty, s != lastSent, let data = try? JSONEncoder().encode(s) else { return }
        do { try session.send(data, toPeers: session.connectedPeers, with: .reliable); lastSent = s }
        catch { print("DuoLink: send failed: \(error)") }
    }

    // Both phones browse and advertise; only the one with the earlier name invites, so invitations don't cross.
    func browser(_ b: MCNearbyServiceBrowser, foundPeer id: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard let me, let session, me.displayName < id.displayName else { return }
        b.invitePeer(id, to: session, withContext: nil, timeout: 20)
    }
    func browser(_ b: MCNearbyServiceBrowser, lostPeer id: MCPeerID) {}
    func browser(_ b: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        print("DuoLink: browse failed: \(error)")
        DispatchQueue.main.async { self.searching = false }
    }
    func advertiser(_ a: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer id: MCPeerID, withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }
    func advertiser(_ a: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) { print("DuoLink: advertise failed: \(error)") }

    func session(_ s: MCSession, peer id: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            switch state {
            case .connected:
                self.connected = Self.shown(id.displayName)
                self.searching = false
                self.lastSent = nil
            case .notConnected where self.connected == Self.shown(id.displayName):
                self.connected = nil
                self.peer = nil
            default: break
            }
        }
    }
    func session(_ s: MCSession, didReceive data: Data, fromPeer id: MCPeerID) {
        guard let st = try? JSONDecoder().decode(PeerStatus.self, from: data) else { return }
        DispatchQueue.main.async { self.peer = st }
    }
    func session(_ s: MCSession, didReceive stream: InputStream, withName n: String, fromPeer id: MCPeerID) {}
    func session(_ s: MCSession, didStartReceivingResourceWithName n: String, fromPeer id: MCPeerID, with p: Progress) {}
    func session(_ s: MCSession, didFinishReceivingResourceWithName n: String, fromPeer id: MCPeerID, at url: URL?, withError e: Error?) {}
}

// MARK: - Partner sheet

struct PartnerSheet: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Partner.created, order: .reverse) private var partners: [Partner]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var guestName = ""
    @State private var scanning = false
    @State private var note: String?
    @State private var sendFile: URL?
    @State private var link = DuoLink.shared

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var guests: [Partner] { partners.filter { $0.linkedID == nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !partners.isEmpty {
                        label("RECENT PARTNERS")
                        VStack(spacing: 0) {
                            ForEach(partners) { p in
                                Button { pick(p) } label: {
                                    HStack(spacing: 12) {
                                        Text(String(p.name.prefix(1))).font(.headline).frame(width: 36, height: 36).background(Color.blue, in: Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(p.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                            Text("\(p.linkedID != nil ? "Linked to \(p.name)'s Lifta" : "Guest") · \(Duo.workoutsTogether(p, ctx)) workouts together")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if workout.partnerUID == p.uid { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                                    }
                                    .padding(12).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu { Button("Remove \(p.name)", role: .destructive) { ctx.delete(p); try? ctx.save() } }
                            }
                        }
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    }

                    label("ADD SOMEONE NEW")
                    VStack(alignment: .leading, spacing: 12) {
                        Text("They have Lifta").font(.headline)
                        Button { linkPhones() } label: {
                            choice(link.connected.map { "Linked with \($0)" } ?? (link.searching ? "Looking for their phone…" : "Link phones"),
                                   link.connected != nil ? "Tap to unlink." : "Each logs on their own phone. Same workout, live, no internet needed.",
                                   primary: true)
                        }
                        .buttonStyle(.plain)
                        Button { scanning = true } label: {
                            choice("Log them on this phone", "Scan their profile code. Their sets go back to their phone after.", primary: false)
                        }
                        .buttonStyle(.plain)
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Add as a guest").font(.headline)
                        TextField("Name", text: $guestName)
                            .textInputAutocapitalization(.words)
                            .padding(.horizontal, 12).frame(minHeight: 46)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                        Text("Kept on this phone. Send it all to them if they get Lifta later.").font(.footnote).foregroundStyle(.secondary)
                        Button {
                            let p = Partner(name: guestName.trimmingCharacters(in: .whitespaces))
                            ctx.insert(p)
                            pick(p)
                        } label: { Text("Add guest").bold().frame(maxWidth: .infinity, minHeight: 34) }
                        .buttonStyle(.bordered).controlSize(.large)
                        .disabled(guestName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .card()

                    if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }

                    if let g = guests.first(where: { Duo.workoutsTogether($0, ctx) > 0 }), let sendFile {
                        ShareLink(item: sendFile) {
                            Label("\(g.name) got Lifta? Send \(g.name)'s \(Duo.workoutsTogether(g, ctx)) workouts by AirDrop or Messages.", systemImage: "square.and.arrow.up")
                                .font(.footnote).multilineTextAlignment(.leading)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Train with someone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if workout.partnerUID != nil {
                    ToolbarItem(placement: .destructiveAction) { Button("Train solo") { Duo.stop(workout, ctx); dismiss() } }
                }
            }
            .sheet(isPresented: $scanning) { ScanCodeSheet { code in scanned(code) } }
            .task(id: guests.map(\.uid).joined()) {
                guard let g = guests.first(where: { Duo.workoutsTogether($0, ctx) > 0 }) else { return }
                do { sendFile = try Duo.export(g, ctx) } catch { print("PartnerSheet: export failed: \(error)") }
            }
        }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func choice(_ title: String, _ sub: String, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body.bold())
            Text(sub).font(.caption).foregroundStyle(primary ? Color.white.opacity(0.85) : Color.secondary)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(primary ? Color.accent : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
    }

    private func pick(_ p: Partner) {
        Duo.start(p, in: workout, goal: goal, ctx)
        dismiss()
    }

    private func linkPhones() {
        if link.connected != nil || link.searching { link.stop(); return }
        workout.duo = true
        link.start(name: Duo.myName)
    }

    private func scanned(_ code: String) {
        guard let c = Duo.parse(code) else { note = "That isn't a Lifta profile code."; return }
        if let p = partners.first(where: { $0.linkedID == c.id }) { p.name = c.name; pick(p); return }
        let p = Partner(name: c.name, linkedID: c.id)
        ctx.insert(p)
        pick(p)
    }
}

// MARK: - QR codes

/// Your profile code, for a partner to scan from their phone.
struct MyCodeView: View {
    @AppStorage(Prefs.profileName) private var name = ""
    var body: some View {
        VStack(spacing: 12) {
            TextField("Your name", text: $name).textInputAutocapitalization(.words).multilineTextAlignment(.center).font(.headline)
            if let img = QR.image(Duo.myCode) {
                Image(uiImage: img).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200)
                    .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Your Lifta profile code")
            }
            Text("Your partner scans this in their Lifta: Workout › Train with someone › Log them on this phone.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

enum QR {
    static func image(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct ScanCodeSheet: View {
    var onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRScanner { code in onCode(code); dismiss() }.ignoresSafeArea(edges: .bottom)
                } else {
                    Text("This iPhone can't scan codes here. Check camera access in Settings › Lifta.").padding().foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Scan their code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        guard !vc.isScanning else { return }
        do { try vc.startScanning() } catch { print("QRScanner: couldn't start: \(error)") }
    }
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let b) = item, let v = b.payloadStringValue, Duo.parse(v) != nil {
                    done = true
                    onCode(v)
                    return
                }
            }
        }
    }
}

// MARK: - Duo workout views

/// Both people's rest, side by side, above the tab bar.
struct DuoRestBars: View {
    @Environment(RestTimer.self) private var timer
    let partnerName: String
    let partnerStart: Date?
    let partnerTarget: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            VStack(spacing: 8) {
                row("YOU", Color.accent, timer.start, timer.target, tl.date)
                row(partnerName.uppercased(), .blue, partnerStart, partnerTarget, tl.date)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    private func row(_ label: String, _ color: Color, _ start: Date?, _ target: Int, _ now: Date) -> some View {
        let elapsed = start.map { Int(now.timeIntervalSince($0)) } ?? 0
        let left = target - elapsed
        return HStack(spacing: 10) {
            Text(label).font(.caption.bold()).foregroundStyle(color).lineLimit(1).frame(width: 48, alignment: .leading)
            ProgressView(value: start == nil ? 0 : min(Double(elapsed) / Double(max(target, 1)), 1)).tint(left < 0 ? .orange : color)
            Text(start == nil ? "lifting" : left < 0 ? "+\(fmtTime(-left)) over" : "\(fmtTime(left)) left")
                .font(.footnote.weight(start == nil ? .regular : .bold).monospacedDigit())
                .foregroundStyle(start == nil ? Color.secondary : Color.primary)
                .frame(width: 84, alignment: .trailing)
        }
    }
}

/// One set at a time for the partner logged on this phone, with their own rest.
struct PartnerFocusView: View {
    @Bindable var workout: Workout
    let partner: Partner
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var currentUID: String?
    @State private var counting = false

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var queue: [WorkoutExercise] { workout.sortedEntries.filter { $0.partnerCurrent != nil || $0.uid == currentUID } }
    private var current: WorkoutExercise? { queue.first { $0.uid == currentUID } ?? queue.first }

    var body: some View {
        let all = workout.entries.flatMap(\.partnerSets)
        NavigationStack {
            ScrollView {
                if let e = current { content(e) } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                        Text("\(partner.name) is done").font(.headline)
                        Button("Back to workout") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 80)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDone()
            .tint(.blue)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Label("Close", systemImage: "chevron.down") } }
                ToolbarItem(placement: .principal) {
                    Text("\(partner.name) · \(all.filter(\.done).count)/\(all.count) sets").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onAppear { currentUID = workout.partnerEntry?.uid }
            .fullScreenCover(isPresented: $counting) {
                if let e = current, let s = e.partnerCurrent {
                    RepCamView(who: partner.name, exercise: e.exerciseName, weight: s.weight, bodyweight: Bodyweight.check(e.exerciseName, equipment: e.equipment), range: goal.reps(compound: e.isCompound), pattern: Store.library(ctx)[e.exerciseName]?.pattern ?? "") { n in
                        s.reps = n
                        log(s, e)
                    }
                }
            }
        }
    }

    @ViewBuilder private func content(_ e: WorkoutExercise) -> some View {
        let q = queue
        let i = q.firstIndex { $0 === e } ?? 0
        let timer = AppState.partnerTimer
        VStack(spacing: 14) {
            HStack {
                Button { currentUID = q[i - 1].uid } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                VStack(spacing: 2) {
                    Text(partner.name.uppercased()).font(.caption.bold()).foregroundStyle(.blue)
                    Text(e.exerciseName).font(.title2.bold()).multilineTextAlignment(.center)
                    let r = goal.reps(compound: e.isCompound)
                    Text("\(e.equipment.isEmpty ? "Bodyweight" : e.equipment) · \(r.lowerBound)–\(r.upperBound) reps").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                Button { currentUID = q[i + 1].uid } label: { Image(systemName: "chevron.right") }.disabled(i >= q.count - 1)
            }
            .font(.title3.weight(.semibold))

            HStack(spacing: 6) {
                ForEach(Array(e.sortedPartnerSets.enumerated()), id: \.element.id) { n, s in
                    Text(s.done ? "✓" : "\(n + 1)").font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .background(s.done ? Color.blue : Color(.tertiarySystemFill), in: Circle())
                        .overlay(Circle().stroke(s.id == e.partnerCurrent?.id ? Color.blue : .clear, lineWidth: 2).padding(-3))
                }
            }

            if timer.isRunning {
                RestPanel(timer: timer, next: e.partnerCurrent.map { "\(fmtWeight($0.weight)) lbs × \($0.reps) · RIR \($0.rir)" })
            } else if let s = e.partnerCurrent {
                SetPanel(set: s, equipment: e.equipment, compound: e.isCompound, range: goal.reps(compound: e.isCompound)) { log(s, e) }
                Button { counting = true } label: { Label("Count reps with the camera", systemImage: "camera.viewfinder").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).controlSize(.large)
            } else {
                VStack(spacing: 10) {
                    Label("\(e.exerciseName) done", systemImage: "checkmark.circle.fill").font(.headline)
                    if let next = workout.partnerEntry {
                        Button { currentUID = next.uid } label: { Text("Next: \(next.exerciseName)").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .card()
            }
            Button { Duo.addSet(in: e, partner: partner.uid, ctx) } label: { Label("Add set", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
        }
        .padding()
    }

    private func log(_ s: PartnerSet, _ e: WorkoutExercise) {
        Duo.toggle(s, in: e, workout: workout, ctx)
        // Superset: jump straight to the partner exercise.
        if e.superset != 0, let next = workout.partnerEntry, next.superset == e.superset { currentUID = next.uid }
    }
}
