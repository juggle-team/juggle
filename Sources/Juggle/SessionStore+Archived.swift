import Foundation

/// Archived sessions are not listed. Who says a session is archived:
/// - the desktop app's own record on disk, for its sessions that run on this Mac (`archivedOnDisk`);
/// - a window of the desktop app showing it, for one in the cloud, which has no record here (`archivedInWindow`);
/// - claude.ai's list, when the Chrome extension sends it: an archived one is no longer in it (see `mergeWebCode`).
/// (The app's sidebar is no proof for a cloud session: rows out of view can be missing from what a window tells.)
extension SessionStore {
    /// How long after a window showed it archived a session's activity may still be the end of its last turn.
    static let archivedSlack: TimeInterval = 60

    /// Whether a session a window showed as archived `at` still is, going by when it was last active: one
    /// active again later was unarchived somewhere else.
    static func staysArchived(_ at: Date, activity: Date) -> Bool {
        activity <= at.addingTimeInterval(archivedSlack)
    }

    static func isArchived(_ s: Session, among archived: Set<String>) -> Bool {
        archived.contains(pinKey(s.id)) || (!s.desktopKey.isEmpty && archived.contains(pinKey(s.desktopKey)))
    }

    /// The rows of archived sessions, by id. Not one whose Claude Code runs (`live`): continued in a terminal, a
    /// session is open there whatever the app says of it. (Archiving one in the app ends its process.)
    static func archivedRows(_ list: [Session], archived: Set<String>, live: Set<String>) -> Set<String> {
        Set(list.lazy.filter { isArchived($0, among: archived) && !live.contains($0.id) }.map(\.id))
    }

    func isArchived(_ s: Session) -> Bool {
        Self.isArchived(s, among: archivedOnDisk.union(archivedInWindow.keys))
    }

    /// A window of the desktop app shows this Code session ("desktop-code-…") with the bar an archived one has.
    /// One that runs on this Mac goes by its record, which changes at the same moment.
    func windowShowsArchived(_ id: String) {
        guard id.hasPrefix("desktop-code-"), !id.hasPrefix("desktop-code-local_") else { return }
        archivedInWindow[Self.pinKey(id)] = Date()
        dropArchived()
    }

    /// Takes the archived sessions out of the list. A pin waits for its session, as when it closes.
    func dropArchived() {
        let archived = archivedOnDisk.union(archivedInWindow.keys)
        guard sessions.contains(where: { Self.isArchived($0, among: archived) }) else { return }
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        let gone = Self.archivedRows(sessions, archived: archived, live: live)
        guard !gone.isEmpty else { return }
        keepPins(of: sessions.filter { gone.contains($0.id) })
        sessions.removeAll { gone.contains($0.id) }
    }
}
