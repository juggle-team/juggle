import Foundation

/// How far back the list reaches ("Show Sessions" in both menus). Open sessions of the apps are listed for a
/// while after their last activity: 24 hours (the default), 3 days or 7 days. Or only sessions in use: a
/// session joins once it works or needs you, and one that is merely opened is not listed.
enum SessionReach: String, CaseIterable, Identifiable {
    case inUse, day, threeDays, week

    static let standard = SessionReach.day
    /// The longest reach. What Juggle keeps about removed sessions lasts this long, so a session removed days
    /// ago does not come back when the list is made to reach further.
    static let longest = SessionReach.week.age

    var id: String { rawValue }

    /// How long after its last activity an open session of an app is listed. (In use: as long as 24 hours, for
    /// the sessions that work or need you.)
    var age: TimeInterval {
        switch self {
        case .inUse, .day: return 24 * 3600
        case .threeDays: return 3 * 24 * 3600
        case .week: return 7 * 24 * 3600
        }
    }

    /// Its name in the menus: short, as the choices sit side by side.
    var title: String {
        switch self {
        case .inUse: return "In Use"
        case .day: return "24 Hours"
        case .threeDays: return "3 Days"
        case .week: return "7 Days"
        }
    }

    /// What the list holds with it, in a line under the choices.
    var note: String {
        switch self {
        case .inUse: return "Only sessions that work or need you"
        case .day: return "Open sessions active in the last 24 hours"
        case .threeDays: return "Open sessions active in the last 3 days"
        case .week: return "Open sessions active in the last 7 days"
        }
    }

    /// Its name where it stands alone (the round widget's menu).
    var longTitle: String {
        switch self {
        case .inUse: return "Only Sessions in Use"
        case .day: return "From the Last 24 Hours"
        case .threeDays: return "From the Last 3 Days"
        case .week: return "From the Last 7 Days"
        }
    }

    /// The menu's symbol for it (the round widget's menu).
    var symbol: String {
        switch self {
        case .inUse: return "bolt"
        case .day: return "24.circle"
        case .threeDays: return "3.circle"
        case .week: return "7.circle"
        }
    }

    /// How many days it covers, drawn as that many of seven dots filled; none for "In Use", drawn as a bolt.
    var days: Int {
        switch self {
        case .inUse: return 0
        case .day: return 1
        case .threeDays: return 3
        case .week: return 7
        }
    }

    /// The saved choice, or the default for none (or one this version doesn't know).
    static func saved(_ raw: String?) -> SessionReach { raw.flatMap(SessionReach.init(rawValue:)) ?? .standard }
}
