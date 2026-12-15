import SwiftData
import SwiftUI

struct WorkoutTab: View {
    @Binding var tab: Tab
    @Query(filter: #Predicate<Workout> { $0.end == nil }, sort: \Workout.start, order: .reverse) private var active: [Workout]
    var body: some View {
        NavigationStack {
            if let w = active.first { WorkoutView(workout: w) } else { WorkoutHub(tab: $tab) }
        }
    }
}

struct WorkoutView: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(RestTimer.self) private var timer
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @AppStorage("hideCompleted") private var hideDone = false
    @AppStorage("workoutOverview") private var overview = true
    @State private var focusAt: FocusStart?
    @State private var picking = false
    @State private var finishing = false
    @State private var gymSheet = false
    @State private var feedback: MuscleID?
    @State private var detail: WorkoutExercise?
    @State private var swapping: WorkoutExercise?
    @State private var toast: String?
    @State private var partnerSheet = false
    @State private var supersetting = false
    @State private var partnerFocus = false
    @State private var counting: WorkoutExercise?
    @State private var countingMe: WorkoutExercise?
    @State private var reordering = false
    @State private var link = DuoLink.shared
    @State private var voice = VoiceLog.shared
    /// The set the last voice command logged, for "undo".
    @State private var voiceSet: SetLog?
    @Query private var partners: [Partner]
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    /// Partner logged on this phone.
    private var partner: Partner? { partners.first { $0.uid == workout.partnerUID } }
    private var isDuo: Bool { partner != nil || link.connected != nil }
    private var lib: [String: Exercise] { Dictionary(exercises.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }) }
    private func isBW(_ e: WorkoutExercise) -> Bool { Bodyweight.check(e.exerciseName, equipment: e.equipment) }

    var body: some View {
        List {
            Section {
                Picker("View", selection: $overview) {
                    Text("Overview").tag(true)
                    Text("Full list").tag(false)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                if Store.isDeload {
                    Label("Deload week: lighter weights, fewer sets.", systemImage: "leaf").font(.subheadline).foregroundStyle(.green)
                }
                if isDuo { personCards.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                if voice.on || voice.problem != nil {
                    Label(voice.problem ?? (voice.heard.isEmpty ? "Listening: say \"set done\", \"10 reps\" or \"8 at 185\"" : "Heard \"\(voice.heard)\""),
                          systemImage: voice.problem == nil ? "waveform" : "mic.slash")
                        .font(.caption).foregroundStyle(voice.problem == nil ? Color.green : Color.orange).lineLimit(2)
                }
            }
            LiveVitalsRow(workout: workout).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if overview { overviewSections } else { fullSections }
            Section {
                HStack(spacing: 8) {
                    Button { supersetting = true } label: { Text("+ Superset").bold().frame(maxWidth: .infinity, minHeight: 36) }
                        .disabled(workout.entries.isEmpty)
                    if partner == nil, let e = workout.currentEntry, e.currentSet != nil {
                        Button { countingMe = e } label: { Label("Count my reps", systemImage: "camera.viewfinder").bold().lineLimit(1).frame(maxWidth: .infinity, minHeight: 36) }
                    }
                    if let p = partner, let e = workout.partnerEntry {
                        Button { counting = e } label: { Text("Count \(p.name)'s reps").bold().lineLimit(1).frame(maxWidth: .infinity, minHeight: 36) }
                    }
                }
                .buttonStyle(.bordered).tint(.white)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            quickAdd
            Section {
                Menu {
                    ForEach(Array(Set(workout.entries.map(\.muscle))).sorted(), id: \.self) { m in
                        Button(m) {
                            let added = Store.addVolume(m, to: workout, gym: gyms.current(gymName), goal: goal, ctx)
                            show(added.map { "Added \($0) for more \(m.lowercased()) volume" } ?? "No other \(m.lowercased()) exercises at this gym")
                        }
                    }
                } label: { Label("More volume", systemImage: "plus.square.on.square") }
                Button { Router.shared.quickLog = true } label: { Label("Log fast: type your sets", systemImage: "bolt.fill") }
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus") }
                Button { finishing = true } label: { Label("Finish workout", systemImage: "flag.checkered") }.bold()
            }
        }
        .listSectionSpacing(14)
        .scrollDismissesKeyboard(.interactively)
        .keyboardDone()
        .navigationTitle(workout.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { gymSheet = true } label: { Label(workout.gymName, systemImage: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon).font(.footnote.weight(.semibold))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { voice.toggle() } label: { Image(systemName: voice.on ? "mic.fill" : "mic") }
                    .tint(voice.on ? .green : nil)
                    .accessibilityLabel(voice.on ? "Stop voice logging" : "Log by voice")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { reordering = true } label: { Image(systemName: "arrow.up.arrow.down") }
                    .disabled(workout.entries.count < 2)
                    .accessibilityLabel("Reorder exercises")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { partnerSheet = true } label: { Image(systemName: isDuo ? "person.2.fill" : "person.2") }
                    .accessibilityLabel("Train with someone")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { focusAt = FocusStart(uid: nil) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .accessibilityLabel("Full screen")
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let toast { ToastView(text: toast) }
                if let p = partner {
                    DuoRestBars(partnerName: p.name, partnerStart: AppState.partnerTimer.start, partnerTarget: AppState.partnerTimer.target)
                        .onTapGesture { focusAt = FocusStart(uid: nil) }
                } else if let peer = link.peer {
                    DuoRestBars(partnerName: peer.name, partnerStart: peer.restStart, partnerTarget: peer.restTarget)
                        .onTapGesture { focusAt = FocusStart(uid: nil) }
                } else if timer.isRunning { RestBar().onTapGesture { focusAt = FocusStart(uid: nil) } }
            }
        }
        .fullScreenCover(item: $focusAt) { f in FocusView(workout: workout, startUID: f.uid) }
        .sheet(isPresented: $picking) {
            ExercisePicker { ex in Store.add(ex, to: workout, gym: gyms.current(gymName), goal: goal, ctx) }
        }
        .sheet(isPresented: $finishing) { FinishSheet(workout: workout) }
        .sheet(isPresented: $gymSheet) { GymSheet() }
        .sheet(item: $feedback) { m in FeedbackSheet(muscle: m.id, workout: workout) }
        .sheet(item: $detail) { e in
            if let ex = Store.library(ctx)[e.exerciseName] {
                NavigationStack {
                    HowToView(exercise: ex, workWeight: e.currentSet?.weight,
                              onSwap: { detail = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { swapping = e } })
                }
            }
        }
        .sheet(item: $swapping) { e in SwapSheet(entry: e) }
        .sheet(isPresented: $partnerSheet) { PartnerSheet(workout: workout) }
        .sheet(isPresented: $supersetting) {
            ExercisePicker { ex in
                if let e = workout.currentEntry ?? workout.sortedEntries.last { Store.addSuperset(ex, with: e, gym: gyms.current(gymName), goal: goal, ctx) }
            }
        }
        .fullScreenCover(isPresented: $partnerFocus) { if let p = partner { PartnerFocusView(workout: workout, partner: p) } }
        .fullScreenCover(item: $counting) { e in
            if let p = partner, let s = e.partnerCurrent {
                RepCamView(who: p.name, exercise: e.exerciseName, weight: s.weight, bodyweight: isBW(e), range: goal.reps(compound: e.isCompound), pattern: lib[e.exerciseName]?.pattern ?? "") { n in
                    s.reps = n
                    Duo.toggle(s, in: e, workout: workout, ctx)
                }
            }
        }
        .fullScreenCover(item: $countingMe) { e in
            if let s = e.currentSet {
                RepCamView(who: nil, exercise: e.exerciseName, weight: s.weight, bodyweight: isBW(e), range: goal.reps(compound: e.isCompound), pattern: lib[e.exerciseName]?.pattern ?? "") { n in
                    s.reps = n
                    log(s, e)
                }
            }
        }
        .sheet(isPresented: $reordering) { ReorderSheet(workout: workout) }
        .onAppear { voice.onCommand = { voiceCommand($0) } }
        .onDisappear { if workout.end != nil { voice.stop() } }
        .onChange(of: gymName) { _, new in workout.gymName = new }
        .onChange(of: myStatus, initial: true) { _, st in link.send(st) }
        .onChange(of: link.connected) { if link.connected != nil { workout.duo = true; link.send(myStatus) } }
    }

    // MARK: Duo

    /// What a linked phone sees about you.
    private var myStatus: PeerStatus {
        let e = workout.currentEntry
        let detail = e.flatMap { e in e.currentSet.map { "set \(e.sets.filter(\.done).count + 1) · \(fmtWeight($0.weight)) × \($0.reps)" } } ?? ""
        return PeerStatus(name: Duo.myName, exercise: e?.exerciseName ?? "All done", detail: detail, restStart: timer.start, restTarget: timer.target)
    }

    private var personCards: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            HStack(spacing: 8) {
                personCard("YOU", Color.accent, rest: timer.start, of: timer.target, at: tl.date,
                           doing: workout.currentEntry.map { "\($0.exerciseName) · set \($0.sets.filter(\.done).count + 1)" } ?? "All done") {
                    focusAt = FocusStart(uid: nil)
                }
                if let p = partner {
                    let pt = AppState.partnerTimer
                    personCard(p.name.uppercased(), .blue, rest: pt.start, of: pt.target, at: tl.date,
                               doing: workout.partnerEntry.map { "\($0.exerciseName) · set \($0.partnerSets.filter(\.done).count + 1)" } ?? "All done") {
                        partnerFocus = true
                    }
                } else if let name = link.connected {
                    let peer = link.peer
                    personCard((peer?.name ?? name).uppercased(), .blue, rest: peer?.restStart, of: peer?.restTarget ?? 90, at: tl.date,
                               doing: peer.map { $0.exercise + ($0.detail.isEmpty ? "" : " · \($0.detail)") } ?? "Connected") {}
                }
            }
        }
    }

    private func personCard(_ label: String, _ color: Color, rest: Date?, of target: Int, at now: Date, doing: String, action: @escaping () -> Void) -> some View {
        let left = target - Int(now.timeIntervalSince(rest ?? now))
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(label) · \(rest == nil ? "lifting" : "resting")").font(.caption.bold()).foregroundStyle(color).lineLimit(1)
                if rest != nil {
                    (Text(left < 0 ? "+" + fmtTime(-left) : fmtTime(left)) + Text(" of \(fmtTime(target))").font(.caption).foregroundColor(.secondary))
                        .font(.subheadline.bold().monospacedDigit())
                } else {
                    Text(doing).font(.subheadline.bold()).lineLimit(1)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(rest == nil ? color.opacity(0.16) : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(rest == nil ? color : Color(.tertiarySystemFill), lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    // MARK: Supersets

    /// "A1", "A2"… for exercises in a superset.
    private func supersetTag(_ e: WorkoutExercise) -> String? {
        guard e.superset != 0 else { return nil }
        let g = workout.sortedEntries.filter { $0.superset == e.superset }
        guard g.count > 1, let i = g.firstIndex(where: { $0 === e }) else { return nil }
        return "\(SupersetPill.letter(e.superset))\(i + 1)"
    }

    /// Header text when `e` is the first of its superset still to do.
    private func groupHeader(_ e: WorkoutExercise, in todo: [WorkoutExercise]) -> String? {
        guard supersetTag(e) != nil, todo.first(where: { $0.superset == e.superset }) === e else { return nil }
        let rounds = workout.entries.filter { $0.superset == e.superset }
            .map { $0.sets.filter { !$0.skipped && $0.kind != SetKind.warmup.rawValue }.count }.max() ?? 0
        return "SUPERSET \(SupersetPill.letter(e.superset)) · \(rounds) rounds · rest after round"
    }

    // MARK: Overview: done / now / up next

    @ViewBuilder private var overviewSections: some View {
        let all = workout.sortedEntries
        let done = all.filter(\.isComplete)
        let todo = all.filter { !$0.isComplete }
        let now = workout.currentEntry
        if !done.isEmpty {
            Section {
                if !hideDone {
                    ForEach(done) { e in
                        Button { detail = e } label: { overviewRow(e, now: false) }
                            .opacity(0.5)
                            .swipeActions(edge: .trailing) {
                                Button { Store.addSet(after: nil, in: e, ctx) } label: { Label("Add set", systemImage: "plus") }.tint(Color.accent)
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Completed · \(done.count)")
                    Spacer()
                    Button(hideDone ? "Show" : "Hide") { withAnimation { hideDone.toggle() } }.textCase(nil)
                }
            }
        }
        Section {
            ForEach(todo) { e in
                let header = groupHeader(e, in: todo)
                let bg = e === now ? Color.accent.opacity(0.14) : Color(.secondarySystemGroupedBackground)
                VStack(alignment: .leading, spacing: 8) {
                    if let header {
                        Label(header, systemImage: "link").font(.caption.bold()).foregroundStyle(.orange).lineLimit(1).frame(height: 30)
                    }
                    HStack(spacing: 0) {
                        Button { focusAt = FocusStart(uid: e.uid) } label: { overviewRow(e, now: e === now) }.buttonStyle(.borderless)
                        Menu { entryMenu(e) } label: {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 36)
                        }
                        .accessibilityLabel("Options for \(e.exerciseName)")
                    }
                }
                .listRowInsets(header == nil ? nil : EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 8))
                .listRowBackground(VStack(spacing: 0) {
                    if header != nil { Color.orange.opacity(0.16).frame(height: 30) }
                    bg
                })
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { focusAt = FocusStart(uid: e.uid) } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
                        if let ex = easier(e) {
                            Button { Store.swap(e, to: ex, always: false, gym: gyms.current(gymName), goal: goal, ctx) } label: {
                                Label("Easier", systemImage: "arrow.down")
                            }
                            .tint(.green)
                        }
                        Button { swapping = e } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }.tint(.orange)
                    }
                    // Hold and drag a row onto another to move it.
                    .draggable(e.uid) { Text(e.exerciseName).padding(8).background(Color.surface, in: Capsule()) }
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, id != e.uid else { return false }
                        withAnimation { Store.moveEntry(workout, uid: id, to: e) }
                        return true
                    }
            }
        } header: {
            Text(todo.isEmpty ? "All done" : "Up next · hold and drag to reorder")
        }
    }

    private func overviewRow(_ e: WorkoutExercise, now: Bool) -> some View {
        let logged = e.sets.filter(\.done).count
        var sub: String = e.isComplete ? "\(logged) sets · completed"
            : e.currentSet.map { s in "\(now ? "Now · " : "")set \(logged + 1) of \(e.sets.filter { !$0.skipped }.count) · \(Bodyweight.label(s.weight, bodyweight: isBW(e))) × \(s.reps)" } ?? ""
        if let p = partner, !e.isComplete, let ps = e.partnerCurrent ?? e.sortedPartnerSets.last {
            let mine = (e.currentSet ?? e.sortedSets.last).map { "\(fmtWeight($0.weight)) × \($0.reps)" } ?? "—"
            sub = "\(now ? "Now · " : "")You \(mine) · \(p.name) \(fmtWeight(ps.weight)) × \(ps.reps)"
        }
        let tag = supersetTag(e)
        let group = Store.partners(e)
        let restsAfter = group.allSatisfy { $0.order < e.order }
        return HStack(spacing: 10) {
            MiniBody(muscle: e.muscle, pattern: lib[e.exerciseName]?.pattern ?? "", size: 38)
                .overlay(alignment: .bottomTrailing) {
                    if let tag { Text(tag).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white).padding(.horizontal, 3).background(.orange, in: Capsule()).offset(x: 4, y: 2) }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(e.exerciseName).font(now ? .headline : .body).foregroundStyle(.primary)
                Text(sub).font(.caption).foregroundStyle(now ? Color.accent : Color.secondary)
                if !e.isComplete, let ex = easier(e) { Text("↓ Easier: \(ex.name)").font(.caption2.weight(.semibold)).foregroundStyle(.green) }
            }
            Spacer()
            if tag != nil, !restsAfter, !e.isComplete { Text("no rest").font(.caption).foregroundStyle(.secondary) }
            if isDuo {
                HStack(spacing: 4) {
                    if now { personDot("Y", Color.accent) }
                    if let p = partner, e === workout.partnerEntry { personDot(String(p.name.prefix(1)), .blue) }
                }
            }
            if e.isComplete { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
        .contentShape(Rectangle())
    }

    private func personDot(_ t: String, _ c: Color) -> some View {
        Text(t).font(.caption2.bold()).foregroundStyle(.white).frame(width: 22, height: 22).background(c, in: Circle())
    }

    /// The easier option for this exercise at this gym (bodyweight ladder, else more stable equipment).
    private func easier(_ e: WorkoutExercise) -> Exercise? { Store.easier(e.exerciseName, gym: gyms.current(gymName), lib) }

    @ViewBuilder private func entryMenu(_ e: WorkoutExercise) -> some View {
        let list = workout.sortedEntries
        if let i = list.firstIndex(where: { $0 === e }), i + 1 < list.count {
            let next = list[i + 1]
            Button { Store.toggleSuperset(e, with: next) } label: {
                Label(e.superset != 0 && e.superset == next.superset ? "Undo superset" : "Superset with \(next.exerciseName)", systemImage: "link")
            }
        }
        Button { swapping = e } label: { Label("Swap exercise", systemImage: "arrow.left.arrow.right") }
        if let ex = easier(e) {
            Button { Store.swap(e, to: ex, always: false, gym: gyms.current(gymName), goal: goal, ctx) } label: { Label("Use easier: \(ex.name)", systemImage: "arrow.down") }
        }
        Button { detail = e } label: { Label("Form, setup & history", systemImage: "info.circle") }
        Button { Store.addSet(after: nil, in: e, ctx) } label: { Label("Add set", systemImage: "plus") }
        if e.sets.allSatisfy({ !$0.done }), e.isCompound { Button { Store.addWarmups(e, ctx) } label: { Label("Add warm-up sets", systemImage: "flame") } }
        if let ex = Store.library(ctx)[e.exerciseName] { WeakSideMenu(exercise: ex) }
        Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Remove exercise", systemImage: "trash") }
    }

    // MARK: Full list

    @ViewBuilder private var fullSections: some View {
        ForEach(workout.sortedEntries) { e in
            Section {
                header(e)
                    .opacity(e.isComplete ? 0.55 : 1)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Remove", systemImage: "trash") }
                        Button { swapping = e } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }.tint(.orange)
                    }
                if !(hideDone && e.isComplete) {
                    HStack(spacing: 6) {
                        Text("SET").frame(width: 34)
                        Text("PREV").frame(maxWidth: .infinity)
                        Text("LBS").frame(width: 64)
                        Text("REPS").frame(width: 50)
                        Text("RIR").frame(width: 40)
                        Text("✓").frame(width: 36)
                    }
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(e.sortedSets.enumerated()), id: \.element.id) { i, s in
                        SetRow(set: s, number: i + 1, bodyweight: isBW(e),
                               onLog: { log(s, e) },
                               onAddBelow: { Store.addSet(after: s, in: e, ctx) },
                               onDelete: { Store.delete(s, ctx) })
                            .opacity(e.isComplete ? 0.55 : 1)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { Store.delete(s, ctx) } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                }
                Button("+ Add set") { Store.addSet(after: nil, in: e, ctx) }.font(.subheadline.weight(.semibold))
            }
        }
        if workout.entries.contains(where: \.isComplete) {
            Section { Toggle("Minimize completed exercises", isOn: $hideDone).tint(Color.accent) }
        }
    }

    private func header(_ e: WorkoutExercise) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Button { detail = e } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            MuscleTag(muscle: e.muscle)
                            if e.superset != 0 { SupersetPill(group: e.superset) }
                            if e.isComplete { Text("COMPLETED").font(.caption2.bold()).foregroundStyle(.green) }
                        }
                        HStack(spacing: 4) {
                            Text(e.exerciseName).font(.headline).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                        let r = goal.reps(compound: e.isCompound)
                        Text("\(e.equipment.isEmpty ? "Bodyweight" : e.equipment) · \(r.lowerBound)–\(r.upperBound) reps · RIR \(goal.targetRIR)"
                             + (e.swappedFrom.map { " · swapped from \($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                Menu { entryMenu(e) } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Exercise options")
            }
            if let note = lib[e.exerciseName]?.note, !note.isEmpty {
                Label(note, systemImage: "note.text").font(.caption).foregroundStyle(.secondary)
            }
            if !e.hint.isEmpty, !e.isComplete {
                Label(e.hint, systemImage: "arrow.up").font(.caption).foregroundStyle(Color.accent)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }
            if let side = Store.library(ctx)[e.exerciseName]?.weakSide, !e.isComplete {
                Label(WeakSide.tip(side), systemImage: "arrow.left.and.right").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func log(_ s: SetLog, _ e: WorkoutExercise) {
        let wasDone = s.done
        if let m = Store.toggle(s, in: e, workout: workout, timer: timer, ctx) { feedback = MuscleID(id: m) }
        guard !wasDone else { return }
        if let pr = Store.personalRecord(s, in: e, ctx) { show("🏆 " + pr) }
        else if let a = Coach.advice(weight: s.weight, reps: s.reps, rir: s.rir, range: goal.reps(compound: e.isCompound), targetRIR: goal.targetRIR,
                                     increment: Progression.increment(equipment: e.equipment, compound: e.isCompound)), e.currentSet != nil {
            Store.apply(a, to: e)
            show(Coach.text(a) + " Next sets updated.")
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { withAnimation { if toast == text { toast = nil } } }
    }

    // MARK: Voice

    private func voiceCommand(_ c: VoiceCommand) {
        switch c {
        case .log(let reps, let weight):
            guard let e = workout.currentEntry, let s = e.currentSet else { voice.say("All sets are already in"); return }
            if let reps { s.reps = reps }
            if let weight { s.weight = weight }
            log(s, e)
            voiceSet = s
            let what = "\(e.exerciseName), \(s.reps) by \(Bodyweight.label(s.weight, bodyweight: isBW(e)).replacingOccurrences(of: "BW", with: "body weight"))"
            voice.say("Logged. \(what)")
            show("🎙 Logged \(e.exerciseName) · \(Bodyweight.label(s.weight, bodyweight: isBW(e))) × \(s.reps). Say \"undo\" to take it back.")
        case .skipRest:
            timer.stop(); voice.say("Rest ended")
        case .addSet:
            guard let e = workout.currentEntry ?? workout.sortedEntries.last else { return }
            Store.addSet(after: nil, in: e, ctx); voice.say("Set added to \(e.exerciseName)")
        case .undo:
            guard let s = voiceSet, !s.isDeleted, s.done, let e = s.entry else { voice.say("Can't take that back"); return }
            _ = Store.toggle(s, in: e, workout: workout, timer: timer, ctx)
            voiceSet = nil
            voice.say("Undone")
            show("Took back that set")
        }
    }

    // MARK: Quick add

    /// Likely next exercises (same muscles as today, then liked and recent), one tap to add.
    @ViewBuilder private var quickAdd: some View {
        let have = Set(workout.entries.map(\.exerciseName))
        let gym = gyms.current(gymName)
        let recent = finished.prefix(8).flatMap { $0.sortedEntries.map(\.exerciseName) }
        let names = QuickAdd.suggest(workoutMuscles: workout.entries.map(\.muscle), inWorkout: have,
                                     liked: exercises.filter(\.liked).map(\.name), recent: recent,
                                     library: exercises.filter { gym?.has($0.equipment) ?? true }.map { ($0.name, $0.muscle) })
        if !names.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(names, id: \.self) { n in
                            Button {
                                if let ex = lib[n] { Store.add(ex, to: workout, gym: gym, goal: goal, ctx); show("Added \(n)") }
                            } label: {
                                HStack(spacing: 6) {
                                    MiniBody(muscle: lib[n]?.muscle ?? "", pattern: lib[n]?.pattern ?? "", size: 26)
                                    Text(n).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Image(systemName: "plus").font(.caption.bold()).foregroundStyle(Color.accent)
                                }
                                .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
                                .background(Color.chip, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: { Text("Quick add") }
        }
    }
}

/// Drag exercises into a new order. Used by live and past workouts.
struct ReorderSheet: View {
    let workout: Workout
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var exercises: [Exercise]

    var body: some View {
        NavigationStack {
            List {
                ForEach(workout.sortedEntries) { e in
                    HStack(spacing: 10) {
                        MiniBody(muscle: e.muscle, pattern: exercises.first { $0.name == e.exerciseName }?.pattern ?? "", size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.exerciseName)
                            if e.superset != 0 { Text("Superset \(SupersetPill.letter(e.superset))").font(.caption2.bold()).foregroundStyle(.orange) }
                        }
                        Spacer()
                        if e.isComplete { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                }
                .onMove { Store.move(workout, from: $0, to: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct FocusStart: Identifiable {
    let uid: String?
    var id: String { uid ?? "current" }
}

struct SupersetPill: View {
    let group: Int
    static func letter(_ g: Int) -> String { String(Character(UnicodeScalar(UInt8(64 + min(max(g, 1), 26))))) }
    var body: some View {
        Label("Superset \(Self.letter(group))", systemImage: "link")
            .font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(.orange).background(Color.orange.opacity(0.15), in: Capsule())
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.surface, in: Capsule())
            .padding(.horizontal, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

enum WeakSide {
    static func tip(_ side: String) -> String {
        let strong = side == "Left" ? "right" : "left"
        return "\(side) side is weaker: start one-arm/leg sets with your \(side.lowercased()) and stop the \(strong) at the same reps."
    }
}

struct WeakSideMenu: View {
    @Bindable var exercise: Exercise
    var body: some View {
        Picker(selection: $exercise.weakSide) {
            Text("Both sides even").tag(String?.none)
            Text("Left weaker").tag(String?.some("Left"))
            Text("Right weaker").tag(String?.some("Right"))
        } label: { Label("Left / right", systemImage: "arrow.left.and.right") }
        .pickerStyle(.menu)
    }
}

struct SetRow: View {
    @Bindable var set: SetLog
    let number: Int
    var bodyweight = false
    var onLog: () -> Void
    var onAddBelow: () -> Void
    var onDelete: () -> Void
    @State private var addingWeight = false

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button(action: onAddBelow) { Label("Add set below", systemImage: "plus") }
                Button { set.skipped.toggle() } label: { Label(set.skipped ? "Unskip set" : "Skip set", systemImage: "forward") }
                Button(role: .destructive, action: onDelete) { Label("Delete set", systemImage: "trash") }
                Picker("Set type", selection: $set.kind) {
                    ForEach(SetKind.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                Text(set.kind == SetKind.regular.rawValue ? "\(number)" : set.kind)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(set.kind == "W" ? Color.orange : set.kind == "D" ? Color.pink : set.kind == "M" ? Color.cyan : Color.primary)
                    .frame(width: 34, height: 30)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(set.prevText).font(.footnote.monospacedDigit()).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            if bodyweight && set.weight == 0 && !addingWeight {
                // Bodyweight: no weight to type. Tap to add load (weighted pull-ups, dips…).
                Button { addingWeight = true } label: { Text("BW +").font(.footnote.weight(.semibold)).frame(width: 64, height: 30) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Bodyweight. Add weight")
            } else {
                TextField(bodyweight ? "+lbs" : "lbs", value: $set.weight, format: .number).keyboardType(.decimalPad).cell(64)
            }
            TextField("reps", value: $set.reps, format: .number).keyboardType(.numberPad).cell(50)
            TextField("rir", value: $set.rir, format: .number).keyboardType(.numberPad).cell(40)
            Button(action: onLog) {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(set.done ? Color.accent : Color.secondary)
            }
            .buttonStyle(.borderless).frame(width: 36)
            .accessibilityLabel(set.done ? "Logged" : "Log set")
        }
        .opacity(set.skipped ? 0.35 : 1)
        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
        .contextMenu {   // hold a set for quick changes
            Button { set.weight += 5 } label: { Label("+5 lbs", systemImage: "plus") }
            Button { set.weight = max(0, set.weight - 5) } label: { Label("−5 lbs", systemImage: "minus") }
            Button { set.reps += 1 } label: { Label("+1 rep", systemImage: "plus.circle") }
            Button { set.reps = max(0, set.reps - 1) } label: { Label("−1 rep", systemImage: "minus.circle") }
            Button(action: onAddBelow) { Label("Add set below", systemImage: "plus.square.on.square") }
        }
    }
}

/// One set at a time. Opens on the exercise you're on; finished exercises drop out of the queue.
struct FocusView: View {
    @Bindable var workout: Workout
    var startUID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(RestTimer.self) private var timer
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var currentUID: String?
    @State private var feedback: MuscleID?
    @State private var form: WorkoutExercise?
    @State private var swapping: WorkoutExercise?
    @State private var toast: String?
    @State private var countingMe: WorkoutExercise?
    @AppStorage(Prefs.experience) private var experience = ""
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    /// Exercises with sets left, plus the one on screen so its "done" card can show.
    private var queue: [WorkoutExercise] { workout.sortedEntries.filter { !$0.isComplete || $0.uid == currentUID } }
    private var current: WorkoutExercise? { queue.first { $0.uid == currentUID } ?? queue.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let e = current { content(e) } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                        Text("Every exercise is done").font(.headline)
                        Button("Back to workout") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 80)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDone()
            .safeAreaInset(edge: .bottom) { if let toast { ToastView(text: toast) } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Label("Close", systemImage: "chevron.down") } }
                ToolbarItem(placement: .principal) {
                    Text("\(workout.entries.filter(\.isComplete).count) of \(workout.entries.count) done · \(workout.doneSets)/\(workout.totalSets) sets")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .sheet(item: $feedback) { m in FeedbackSheet(muscle: m.id, workout: workout) }
            .sheet(item: $form) { e in
                if let ex = Store.library(ctx)[e.exerciseName] {
                    NavigationStack {
                        HowToView(exercise: ex, workWeight: e.currentSet?.weight,
                                  onSwap: { form = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { swapping = e } })
                    }
                }
            }
            .sheet(item: $swapping) { e in SwapSheet(entry: e) }
            .fullScreenCover(item: $countingMe) { e in
                if let s = e.currentSet {
                    RepCamView(who: nil, exercise: e.exerciseName, weight: s.weight, bodyweight: Bodyweight.check(e.exerciseName, equipment: e.equipment),
                               range: goal.reps(compound: e.isCompound), pattern: Store.library(ctx)[e.exerciseName]?.pattern ?? "") { n in s.reps = n; log(s, e) }
                }
            }
            .onAppear { currentUID = startUID ?? workout.currentEntry?.uid }
        }
    }

    @ViewBuilder private func content(_ e: WorkoutExercise) -> some View {
        let q = queue
        let i = q.firstIndex { $0 === e } ?? 0
        VStack(spacing: 14) {
            HStack {
                Button { currentUID = q[i - 1].uid } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                Button { form = e } label: {
                    VStack(spacing: 2) {
                        HStack(spacing: 6) {
                            MuscleTag(muscle: e.muscle)
                            if e.superset != 0 { SupersetPill(group: e.superset) }
                        }
                        HStack(spacing: 4) {
                            Text(e.exerciseName).font(.title2.bold()).multilineTextAlignment(.center).foregroundStyle(.primary)
                            Image(systemName: "info.circle").font(.body).foregroundStyle(.secondary)
                        }
                        let r = goal.reps(compound: e.isCompound)
                        Text("\(e.equipment.isEmpty ? "Bodyweight" : e.equipment) · \(r.lowerBound)–\(r.upperBound) reps · RIR \(goal.targetRIR) · tap for form")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                Button { currentUID = q[i + 1].uid } label: { Image(systemName: "chevron.right") }.disabled(i >= q.count - 1)
            }
            .font(.title3.weight(.semibold))

            HStack(spacing: 6) {
                ForEach(Array(e.sortedSets.enumerated()), id: \.element.id) { n, s in
                    Text(s.done ? "✓" : s.kind == SetKind.warmup.rawValue ? "W" : "\(n + 1)").font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .background(s.done ? Color.accent : Color(.tertiarySystemFill), in: Circle())
                        .overlay(Circle().stroke(s.id == e.currentSet?.id ? Color.accent : .clear, lineWidth: 2).padding(-3))
                }
            }

            if let side = Store.library(ctx)[e.exerciseName]?.weakSide {
                Label(WeakSide.tip(side), systemImage: "arrow.left.and.right").font(.caption).foregroundStyle(.orange).card()
            }
            if e.isCompound, e.sets.allSatisfy({ !$0.done }), !e.sets.contains(where: { $0.kind == SetKind.warmup.rawValue }),
               let w = e.currentSet?.weight, !Warmup.sets(work: w, equipment: e.equipment).isEmpty,
               !workout.entries.contains(where: { $0.muscle == e.muscle && $0.order < e.order && $0.sets.contains(where: \.done) }) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Warm up first").font(.subheadline.bold())
                        Text(Warmup.sets(work: w, equipment: e.equipment).map { "\(fmtWeight($0.weight))×\($0.reps)" }.joined(separator: " · "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add") { Store.addWarmups(e, ctx) }.buttonStyle(.bordered)
                }
                .card()
            }

            if experience == "new" {
                Button { form = e } label: { Label("How to do it: demo and cues", systemImage: "play.rectangle.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).tint(Color.accent)
            }
            if let note = Store.library(ctx)[e.exerciseName]?.note, !note.isEmpty {
                Label(note, systemImage: "note.text").font(.subheadline).foregroundStyle(.secondary).card()
            }
            let bw = Bodyweight.check(e.exerciseName, equipment: e.equipment)
            if timer.isRunning { RestPanel(timer: timer, next: e.currentSet.map { "\(Bodyweight.label($0.weight, bodyweight: bw))\(bw && $0.weight == 0 ? "" : " lbs") × \($0.reps) · RIR \($0.rir)" }) }
            else if let s = e.currentSet {
                SetPanel(set: s, equipment: e.equipment, compound: e.isCompound, range: goal.reps(compound: e.isCompound), bodyweight: bw) { log(s, e) }
                Button { countingMe = e } label: { Label("Count my reps with the camera", systemImage: "camera.viewfinder").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }

            if e.currentSet == nil {
                VStack(spacing: 10) {
                    Label("\(e.exerciseName) done", systemImage: "checkmark.circle.fill").font(.headline)
                    if let next = workout.sortedEntries.first(where: { !$0.isComplete && $0 !== e }) {
                        Button { currentUID = workout.currentEntry?.uid ?? next.uid } label: {
                            Text("Next: \((workout.currentEntry ?? next).exerciseName)").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button { dismiss() } label: { Text("Back to workout").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .card()
            }
            HStack(spacing: 8) {
                Button { Store.addSet(after: nil, in: e, ctx) } label: { Label("Add set", systemImage: "plus").frame(maxWidth: .infinity) }
                Button { swapping = e } label: { Label("Swap", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered).controlSize(.large)
            if e.currentSet != nil, let ex = Store.easier(e.exerciseName, gym: gyms.current(gymName), Store.library(ctx)) {
                Button { Store.swap(e, to: ex, always: false, gym: gyms.current(gymName), goal: goal, ctx) } label: {
                    Label("Too hard? Switch to \(ex.name)", systemImage: "arrow.down").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.green)
            }
            if e.currentSet != nil, i < q.count - 1 {
                Text("Then: \(q[i + 1].exerciseName)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func log(_ s: SetLog, _ e: WorkoutExercise) {
        if let m = Store.toggle(s, in: e, workout: workout, timer: timer, ctx) { feedback = MuscleID(id: m) }
        if let pr = Store.personalRecord(s, in: e, ctx) { show("🏆 " + pr) }
        else if let a = Coach.advice(weight: s.weight, reps: s.reps, rir: s.rir, range: goal.reps(compound: e.isCompound), targetRIR: goal.targetRIR,
                                     increment: Progression.increment(equipment: e.equipment, compound: e.isCompound)), e.currentSet != nil {
            Store.apply(a, to: e)
            show(Coach.text(a) + " Next sets updated.")
        }
        // Superset: jump straight to the partner.
        if e.superset != 0, let next = workout.currentEntry, next.superset == e.superset { currentUID = next.uid }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation { if toast == text { toast = nil } } }
    }
}

/// The big rest countdown in full-screen mode, for you or a partner.
struct RestPanel: View {
    let timer: RestTimer
    let next: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let left = timer.remaining(at: tl.date)
            VStack(spacing: 12) {
                ZStack {
                    RestRing(elapsed: timer.elapsed(at: tl.date), target: timer.target, lineWidth: 14).frame(width: 210, height: 210)
                    VStack(spacing: 2) {
                        Text("RESTING").font(.caption).foregroundStyle(.secondary)
                        Text(left < 0 ? "+" + fmtTime(-left) : fmtTime(left))
                            .font(.system(size: 54, weight: .heavy).monospacedDigit()).foregroundStyle(left < 0 ? Color.orange : Color.primary)
                        Text(left < 0 ? "Over your rest — go!" : "suggested \(fmtTime(timer.target))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("Rest time").foregroundStyle(.secondary)
                    Spacer()
                    Text(fmtTime(timer.target)).bold().monospacedDigit()
                }
                .font(.subheadline)
                Slider(value: Binding(get: { Double(timer.target) }, set: { timer.setTarget(Int($0)) }), in: 30...300, step: 15)
                HStack(spacing: 8) {
                    Button { timer.setTarget(timer.target - 15) } label: { Text("−15s").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    Button { timer.stop() } label: { Text("End rest").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    Button { timer.setTarget(timer.target + 15) } label: { Text("+15s").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }
                .controlSize(.large)
                if let next {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UP NEXT").font(.caption).foregroundStyle(.secondary)
                        Text(next).font(.headline)
                    }
                    .card()
                }
            }
        }
    }
}

/// Big weight and reps controls. Tap either number to type it.
struct SetPanel<S: LoggableSet>: View {
    @Bindable var set: S
    let equipment: String
    let compound: Bool
    let range: ClosedRange<Int>
    var bodyweight = false
    var onLog: () -> Void
    @FocusState private var typing: Bool
    @State private var addingWeight = false

    var body: some View {
        let step = Progression.increment(equipment: equipment, compound: compound)
        VStack(spacing: 10) {
            if bodyweight && set.weight == 0 && !addingWeight {
                Button { addingWeight = true } label: {
                    Label("Bodyweight · add weight (weighted)", systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                Text("Last: \(set.prevText)").font(.caption).foregroundStyle(.secondary)
            } else {
                stepper(label: (bodyweight ? "added lbs" : "lbs") + " · last \(set.prevText)", minus: { set.weight = max(0, set.weight - step) }, plus: { set.weight += step }) {
                    TextField("0", value: $set.weight, format: .number).keyboardType(.decimalPad)
                }
            }
            if Plates.equipment.contains(equipment), let p = Plates.perSide(set.weight), !p.isEmpty {
                Text("Per side: " + p.map { fmtWeight($0) }.joined(separator: " + ")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            stepper(label: "reps · target \(range.lowerBound)–\(range.upperBound)", minus: { set.reps = max(0, set.reps - 1) }, plus: { set.reps += 1 }) {
                TextField("0", value: $set.reps, format: .number).keyboardType(.numberPad)
            }
            Picker("Reps in reserve", selection: $set.rir) {
                ForEach(0..<5) { Text($0 == 4 ? "4+" : "\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Reps in reserve").font(.caption).foregroundStyle(.secondary)
            Button { typing = false; onLog() } label: {
                Label("Log set", systemImage: "checkmark").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private func stepper<F: View>(label: String, minus: @escaping () -> Void, plus: @escaping () -> Void, @ViewBuilder field: () -> F) -> some View {
        HStack {
            Button(action: minus) { Image(systemName: "minus").frame(width: 48, height: 48) }.buttonStyle(.bordered).clipShape(Circle())
                .buttonRepeatBehavior(.enabled)   // hold to keep going
            VStack(spacing: 0) {
                field()
                    .focused($typing)
                    .font(.system(size: 36, weight: .heavy).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            Button(action: plus) { Image(systemName: "plus").frame(width: 48, height: 48) }.buttonStyle(.bordered).clipShape(Circle())
                .buttonRepeatBehavior(.enabled)
        }
        .card()
    }
}
