import Foundation

/// How far back the list reaches ("Show Sessions" in both menus). Open sessions of the apps are listed for a
/// while after their last activity: a day (the default), three days or a week. Or only once they work: a
/// session joins once it works or needs you, and one that is merely opened is not listed.
enum SessionReach: String, CaseIterable, Identifiable {
    case atWork, day, threeDays, week

    static let standard = SessionReach.day
    /// The longest reach. What Juggle keeps about removed sessions lasts this long, so a session removed days
    /// ago does not come back when the list is made to reach further.
    static let longest = SessionReach.week.age

    var id: String { rawValue }

    /// How long after its last activity an open session of an app is listed. (Only at work: as long as a day,
    /// for the sessions that do work.)
    var age: TimeInterval {
        switch self {
        case .atWork, .day: return 24 * 3600
        case .threeDays: return 3 * 24 * 3600
        case .week: return 7 * 24 * 3600
        }
    }

    /// Its name in the menus: short, as the choices sit side by side.
    var title: String {
        switch self {
        case .atWork: return "At Work"
        case .day: return "24 Hours"
        case .threeDays: return "3 Days"
        case .week: return "Week"
        }
    }

    /// What the list holds with it, in a line under the choices.
    var note: String {
        switch self {
        case .atWork: return "Only sessions you have sent something to"
        case .day: return "Open sessions active in the last 24 hours"
        case .threeDays: return "Open sessions active in the last 3 days"
        case .week: return "Open sessions active in the last week"
        }
    }

    /// Its name where it stands alone (the round widget's menu).
    var longTitle: String {
        switch self {
        case .atWork: return "Only Once They Work"
        case .day: return "From the Last 24 Hours"
        case .threeDays: return "From the Last 3 Days"
        case .week: return "From the Last Week"
        }
    }

    /// The menu's symbol for it (the round widget's menu).
    var symbol: String {
        switch self {
        case .atWork: return "bolt"
        case .day: return "clock"
        case .threeDays, .week: return "calendar"
        }
    }

    /// How many days it covers, drawn as that many dots; none for "At Work", which is drawn as a bolt.
    var days: Int {
        switch self {
        case .atWork: return 0
        case .day: return 1
        case .threeDays: return 3
        case .week: return 7
        }
    }

    /// The saved choice, or the default for none (or one this version doesn't know).
    static func saved(_ raw: String?) -> SessionReach { raw.flatMap(SessionReach.init(rawValue:)) ?? .standard }
}
