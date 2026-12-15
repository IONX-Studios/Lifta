import CoreLocation
import UniformTypeIdentifiers
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.health) private var health = false
    @AppStorage(Prefs.mesoLength) private var meso = 0
    @AppStorage(Prefs.mesoStart) private var mesoStart = 0.0
    @AppStorage(Prefs.homeLat) private var homeLat = 0.0
    @State private var homeNote: String?
    @State private var healthNote: String?
    @State private var backup: URL?
    @State private var backupError: String?
    @State private var importing = false
    @State private var importNote: String?
    @State private var importingOther = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        homeNote = "Getting your location…"
                        Places.shared.here { loc in
                            guard let loc else { homeNote = "Couldn't get your location. Check Settings › Lifta › Location."; return }
                            UserDefaults.standard.set(loc.coordinate.latitude, forKey: Prefs.homeLat)
                            UserDefaults.standard.set(loc.coordinate.longitude, forKey: Prefs.homeLon)
                            Places.shared.refresh()
                            homeNote = "Home saved."
                        }
                    } label: { Label(Places.homeSet ? "Update home to where I am now" : "I'm home: save this location", systemImage: "house") }
                    if Places.shared.status != .authorizedAlways {
                        Button { Places.shared.requestAlways() } label: { Label("Allow location Always", systemImage: "location") }
                    }
                } header: { Text("Home") } footer: {
                    Text(homeNote ?? "When you get home after a workout, Lifta asks how the pump was and reminds you to log weight and photos. Gyms are saved from the Gym screen. Location stays on this iPhone.")
                }

                Section {
                    Toggle("Deload weeks", isOn: Binding(get: { meso > 1 }, set: { on in
                        meso = on ? 5 : 0
                        if on { mesoStart = Date.now.timeIntervalSince1970 }
                    }))
                    .tint(Color.accent)
                    if meso > 1 {
                        Stepper("\(meso)-week blocks", value: $meso, in: 4...8)
                        let start = Date(timeIntervalSince1970: mesoStart)
                        let week = Meso.week(start: start, length: meso)
                        Text(Meso.isDeload(start: start, length: meso) ? "This is your deload week." : "Week \(week + 1) of \(meso). Deload in week \(meso).")
                            .foregroundStyle(.secondary)
                        Button("Start a new block today") { mesoStart = Date.now.timeIntervalSince1970 }
                    }
                } header: { Text("Training blocks") } footer: {
                    Text("RP-style: sets build up through the block from your muscle feedback, then the last week is a deload with about half the sets and 15% less weight.")
                }

                Section {
                    Toggle("Save to Apple Health", isOn: $health).tint(Color.accent)
                        .onChange(of: health) { _, on in
                            guard on else { return }
                            Task {
                                if let err = await HealthSync.authorize() { healthNote = err; health = false } else { healthNote = nil; HealthSync.syncAll(ctx) }
                            }
                        }
                } header: { Text("Apple Health") } footer: { Text(healthNote ?? "Sends every workout (as strength training, with estimated calories), every weigh-in and your body-fat number to Apple Health, including ones from before you turned this on. New ones go as you log them. Lifta also reads your heart rate, activity and sleep to show them here.") }

                Section {
                    Button { importingOther = true } label: { Label("Import from another app", systemImage: "square.and.arrow.down.on.square") }
                } header: { Text("Import") } footer: {
                    Text("Strong, Hevy, FitNotes, any CSV, typed notes, or weigh-ins from Apple Health.")
                }

                Section {
                    LabeledContent("Data sharing", value: WidgetData.file == nil ? "Not available" : "On")
                } header: { Text("Widget") } footer: {
                    Text(WidgetData.file == nil ? "This install was signed without an App Group, so the widget can only open Lifta. Install Lifta-health.ipa and keep its extension when SideStore asks."
                                                : "Hold your Home or Lock Screen, tap Edit, and add Lifta.")
                }

                Section {
                    Text("During a workout, say \u{201C}Log a set in Lifta\u{201D} (Siri asks for weight and reps) or \u{201C}Complete set in Lifta\u{201D} to log it as filled in.")
                        .font(.subheadline)
                } header: { Text("Siri") }

                Section {
                    if let backup {
                        ShareLink(item: backup) { Label("Export backup", systemImage: "square.and.arrow.up") }
                    } else if let backupError {
                        Text(backupError).foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                    Button { importing = true } label: { Label("Restore from backup", systemImage: "square.and.arrow.down") }
                } header: { Text("Backup") } footer: {
                    Text(importNote ?? "A file with every workout, set, weigh-in, measurement and plan. Save it to Files or iCloud Drive. Photos aren't included. Restoring only adds what's missing; it never deletes. Workouts a partner sent you are restored here too.")
                }
                Section {
                    MyCodeView().padding(.vertical, 8)
                } header: { Text("Your profile code") }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do { importNote = try Backup.restore(result.get(), ctx) } catch {
                    print("Backup: restore failed: \(error)")
                    importNote = "Couldn't read that file: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $importingOther) { ImportSheet() }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do { backup = try Backup.write(ctx) } catch {
                    print("Backup: write failed: \(error)")
                    backupError = "Couldn't create the backup file: \(error.localizedDescription)"
                }
            }
        }
    }
}
