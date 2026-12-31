import Foundation

extension Session {
    private static let windowKey = "desktop-code-"

    /// A Claude Code project (its main chat), not a single session.
    var isProject: Bool { id.hasPrefix(Self.windowKey + "chan_") }

    /// For a thread of a project: the id its project is listed under.
    var projectID: String? {
        guard id.hasPrefix(Self.windowKey + "cmsg_") else { return nil }
        return ProjectRow.project(in: url).map { Self.windowKey + $0 }
    }
}

/// What a row of the list stands for: a session, a project, or a thread shown under its project.
struct RowPart: Equatable {
    enum Kind { case session, project, thread }
    var kind = Kind.session
    /// Of a project: how many of its threads work and have finished, as far as is known.
    var working = 0
    var finished = 0
    /// Of a project: it has threads to show, and shows them.
    var foldable = false
    var open = false
    /// Of a thread: the last one under its project.
    var last = false
}

/// How projects stand in the list: one row each, with its threads under it once you open it.
enum ProjectList {
    /// The threads that stand under a project: thread id to project id. (One you pinned stands on its own, and
    /// so does one whose project isn't listed.)
    static func parents(in list: [Session]) -> [String: String] {
        let projects = Set(list.lazy.filter(\.isProject).map(\.id))
        guard !projects.isEmpty else { return [:] }
        var parents: [String: String] = [:]
        for s in list where !s.pinned {
            if let project = s.projectID, projects.contains(project) { parents[s.id] = project }
        }
        return parents
    }

    /// The projects a thread is working in.
    static func busy(in list: [Session]) -> Set<String> {
        let parents = parents(in: list)
        return Set(list.lazy.filter { $0.status == .thinking }.compactMap { parents[$0.id] })
    }

    /// The same list, each project followed by its threads.
    static func arranged(_ list: [Session]) -> [Session] {
        let parents = parents(in: list)
        guard !parents.isEmpty else { return list }
        let threads = Dictionary(grouping: list.filter { parents[$0.id] != nil }) { parents[$0.id] ?? "" }
        return list.filter { parents[$0.id] == nil }.flatMap { [$0] + (threads[$0.id] ?? []) }
    }

    /// The rows the list shows: threads only under a project in `open`. A project works while a thread of it
    /// does, and carries the unseen mark of the threads it doesn't show.
    static func shown(_ list: [Session], open: Set<String>) -> [Session] {
        let parents = parents(in: list)
        guard !parents.isEmpty else { return list }
        return list.compactMap { s in
            if let project = parents[s.id] { return open.contains(project) ? s : nil }
            guard s.isProject else { return s }
            let threads = list.filter { parents[$0.id] == s.id }
            var row = s
            if row.status == .done, let since = threads.filter({ $0.status == .thinking }).map(\.since).min() {
                row.status = .thinking
                row.since = since
            }
            if !open.contains(s.id), threads.contains(where: \.unseen) { row.unseen = true }
            return row
        }
    }

    /// The same list with this row, if finished, marked unseen, and as news of that moment when one is given.
    static func unseen(_ id: String, in list: [Session], since: Date?) -> [Session] {
        guard let i = list.firstIndex(where: { $0.id == id }), list[i].status == .done else { return list }
        var list = list
        list[i].unseen = true
        if let since {
            list[i].since = since
            list[i].lastUpdate = since
        }
        return list
    }

    static func part(of s: Session, in list: [Session], open: Set<String>) -> RowPart {
        let parents = parents(in: list)
        if let project = parents[s.id] {
            return RowPart(kind: .thread, last: list.last { parents[$0.id] == project }?.id == s.id)
        }
        guard s.isProject else { return RowPart() }
        let threads = list.filter { parents[$0.id] == s.id }
        let working = threads.filter { $0.status == .thinking }.count
        return RowPart(kind: .project, working: working, finished: threads.count - working,
                       foldable: !threads.isEmpty, open: !threads.isEmpty && open.contains(s.id))
    }
}

extension SessionStore {
    /// The sessions as they are counted: a project and its threads are one.
    var counted: [Session] { ProjectList.shown(sessions, open: []) }

    /// What a row stands for. A search shows what it found, threads too, each on its own.
    func part(of s: Session) -> RowPart {
        var part = ProjectList.part(of: s, in: sessions, open: openProjects)
        guard !query.isEmpty else { return part }
        if part.kind == .thread { return RowPart() }
        part.foldable = false
        part.open = false
        return part
    }

    func toggleProject(_ id: String) {
        if openProjects.contains(id) { openProjects.remove(id) } else { openProjects.insert(id) }
    }

    /// The desktop app has something unread in this finished project or thread. `news`: it came just now.
    func markUnseen(_ id: String, news: Bool) {
        let list = ProjectList.unseen(id, in: sessions, since: news ? Date() : nil)
        if list != sessions { sessions = sorted(list) }
    }

    /// The user went to this session. Going to a project's main chat is seeing its threads too: it tells of them.
    func markSeen(_ id: String) {
        let parents = ProjectList.parents(in: sessions)
        var list = sessions
        for i in list.indices where list[i].id == id || parents[list[i].id] == id { list[i].unseen = false }
        if list != sessions { sessions = list }
    }
}
