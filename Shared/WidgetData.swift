import Foundation

/// What the app leaves for the Home and Lock Screen widget, in the App Group folder both can read.
struct WidgetData: Codable, Equatable {
    struct Muscle: Codable, Equatable { var name: String; var readyAt: Date }
    var next: String?
    /// The running workout, with sets done and planned.
    var active: String?
    var done = 0
    var total = 0
    var streak = 0
    /// Days trained in the last week or so; the widget counts the ones in the current week.
    var days: [Date] = []
    var target = 3
    var recovering: [Muscle] = []

    func daysThisWeek(at now: Date, calendar cal: Calendar = .current) -> Int {
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return Set(days.filter(week.contains).map { cal.startOfDay(for: $0) }).count
    }
    func stillRecovering(at now: Date) -> [Muscle] { recovering.filter { $0.readyAt > now }.sorted { $0.readyAt < $1.readyAt } }

    /// SideStore and AltStore add the team id to the group's name when they re-sign, and write the real one to Info.plist.
    static func group(_ info: [String: Any]?) -> String { (info?["ALTAppGroups"] as? [String])?.first ?? "group.app.liftlog.ios" }

    /// nil when this install wasn't signed with the App Group.
    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group(Bundle.main.infoDictionary))?.appendingPathComponent("widget.json")
    }

    static func load() -> WidgetData? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetData.self, from: data)
    }

    func save() throws {
        guard let file = Self.file else { return }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
