import SwiftData
import SwiftUI

/// Me: rank, theme, Pro, settings.
struct MeView: View {
    @Environment(ProStore.self) private var pro
    @Query(sort: \Workout.start) private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue
    @AppStorage(Prefs.profileName) private var name = ""
    @AppStorage(Prefs.birthYear) private var birthYear = 0
    @AppStorage(Prefs.height) private var height = ""
    @AppStorage(Prefs.experience) private var experience = "pro"
    @State private var showPro = false
    @State private var showSettings = false
    @State private var showProfile = false

    var body: some View {
        let data = RankData.compute(workouts: workouts, gyms: gyms, logs: logs, sex: Sex(rawValue: sexRaw) ?? .male)
        NavigationStack {
            List {
                Section("Profile") {
                    Button { showProfile = true } label: {
                        HStack(spacing: 14) {
                            Text(String((name.isEmpty ? "Me" : name).prefix(1)).uppercased())
                                .font(.title2.bold()).foregroundStyle(Color.onAccent).frame(width: 52, height: 52).background(Color.accent, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? "Add your name" : name).font(.headline).foregroundStyle(.primary)
                                Text(profileLine).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    NavigationLink { Form { MyCodeView().padding(.vertical, 8) }.navigationTitle("Your profile code") } label: {
                        Label("Your profile code", systemImage: "qrcode")
                    }
                }
                Section {
                    NavigationLink {
                        ScrollView { RanksView().padding(.horizontal, 20).padding(.bottom, 24) }.themedScreen().navigationTitle("Ranks")
                    } label: {
                        HStack(spacing: 14) {
                            if let r = data.overall { RankBadge(rank: r, size: 52) }
                            else { Image(systemName: "hexagon").font(.system(size: 40)).foregroundStyle(.secondary).frame(width: 52) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Overall rank").font(.caption).foregroundStyle(.secondary)
                                Text(data.overall?.title ?? "Unranked").font(.system(.title3, design: .rounded).bold())
                                    .foregroundStyle(data.overall.map { Color(hex: $0.tier.hex) } ?? .primary)
                                Text("\(data.groups.count) of \(RankGroup.allCases.count) groups ranked").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    ThemePicker().listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } header: { Text("Theme") } footer: { Text("Auto follows your iPhone's light or dark mode. Tinted washes the app in your accent.") }
                Section {
                    Picker("Guidance", selection: $experience) {
                        Text("Expert: just log").tag("pro")
                        Text("New: show how-tos").tag("new")
                    }
                } footer: { Text("New shows a demo button on every exercise while you train.") }
                Section("Lifta Pro") {
                    Button { showPro = true } label: {
                        HStack {
                            Label(pro.isPro ? "Pro: no ads" : "Remove ads · $4.99/month", systemImage: pro.isPro ? "checkmark.seal.fill" : "sparkles")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                Section {
                    Button { showSettings = true } label: { Label("Settings, Health, backup", systemImage: "gearshape") }
                }
            }
            .themedScreen()
            .navigationTitle("Me")
            .sheet(isPresented: $showPro) { ProView() }
            .sheet(isPresented: $showProfile) { BodyStatsSheet() }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }
}

extension MeView {
    /// "29 · Male · 5'10" · 182 lbs"
    var profileLine: String {
        let age = birthYear > 0 ? "\(Calendar.current.component(.year, from: .now) - birthYear)" : nil
        let sex = Sex(rawValue: sexRaw) == .female ? "Female" : "Male"
        let weight = logs.first { $0.weight != nil }?.weight.map { "\(fmtWeight($0)) lbs" }
        let parts = [age, sex, height.isEmpty ? nil : height, weight].compactMap { $0 }
        return age == nil ? parts.joined(separator: " · ") + " · add your age" : parts.joined(separator: " · ")
    }
}

/// Crew: friends. Sharing workouts by link works now; live sessions need the App Store build (CloudKit).
struct CrewView: View {
    @Query(sort: \Plan.created) private var plans: [Plan]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Train with friends. Send a workout now; live sessions turn on with the App Store release.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Eyebrow(text: "Send a workout")
                    if plans.isEmpty {
                        Text("Save a workout first, then send it here.").foregroundStyle(.secondary).card()
                    }
                    ForEach(plans) { p in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.subheadline.weight(.semibold))
                                Text("\(p.items.count) exercises").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let url = PlanShare.url(.init(name: p.name, from: nil, items: p.sortedItems.map { .init(exercise: $0.exerciseName, sets: $0.sets) })) {
                                ShareLink(item: url, subject: Text(p.name), message: Text("Try my \(p.name) workout in Lifta")) {
                                    Label("Send", systemImage: "paperplane").font(.footnote.weight(.semibold))
                                }
                                .buttonStyle(SecondaryButtonStyle(height: 36))
                            }
                        }
                        .card()
                    }
                    Eyebrow(text: "Coming with the App Store release").padding(.top, 6)
                    feature("arrow.left.arrow.right", "Share a machine", "Alternate sets on one machine. When you tap Done, your partner gets a \u{201C}your turn\u{201D} alert and you get a rest timer for a superset.")
                    feature("person.3", "Same workout, live", "Run the same workout on both phones and see each other's sets as they happen.")
                    feature("list.bullet.rectangle", "Friends' feed", "See finished workouts, react, comment, and save one with a tap.")
                    feature("trophy", "Leaderboards and monthly challenges", "Ranks and volume against your Crew and your gym.")
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
            }
            .themedScreen()
            .navigationTitle("Crew")
        }
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.accent).frame(width: 32, height: 32).background(Color.chip, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}
