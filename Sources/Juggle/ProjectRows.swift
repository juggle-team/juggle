import Foundation

/// A link to a Claude Code project, or to one of its threads, as a window of the desktop app shows it.
struct ProjectLink {
    let url: String
    /// All of the link's words: its title and what the app says of it ("Billing, Running").
    let label: String
    /// Only the title.
    let title: String
    /// The heading a thread stands under in the project's Threads panel ("Working · 1").
    var group = ""
}

/// A project's own chat, or a thread of it. They run in the cloud and leave nothing on this Mac: what the
/// desktop app's sidebar and the project's Threads panel say of them is how Juggle knows them.
struct ProjectRow: Equatable {
    /// Without "desktop-", as the window's own keys: "code-chan_…" for a project, "code-cmsg_…" for a thread.
    let id: String
    let title: String
    let link: String
    let status: SessionStatus

    var isThread: Bool { id.hasPrefix("code-cmsg_") }

    /// The thread a project's page shows (its address has it), by what its panel says.
    static func open(_ url: String, title: String, working: Bool) -> ProjectRow? {
        ProjectRow(link: ProjectLink(url: url, label: title, title: title, group: working ? "Working" : "Idle"))
    }

    /// The name of the thread open in the Threads panel, when these first words of the panel can be it: not the
    /// panel's own name, nor the way back to the list.
    static func threadName(inPanel text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || ["threads", "back", "back to threads"].contains(name.lowercased()) ? nil : name
    }

    /// The headings of the Threads panel that say how the threads under them stand.
    static func isGroup(_ heading: String) -> Bool {
        heading.range(of: #"^(Working|Running|Waiting on you|Idle|Resolved)\b"#, options: .regularExpression) != nil
    }

    /// A heading of the Threads panel that counts threads at work ("Working · 2").
    static func countsThreadsAtWork(_ heading: String) -> Bool {
        heading.range(of: #"^(Working|Running) · [1-9]"#, options: .regularExpression) != nil
    }

    /// The rows some links tell of, each once: at work, when any of its links says so.
    static func rows(from links: [ProjectLink]) -> [ProjectRow] {
        var rows: [ProjectRow] = []
        for row in links.compactMap(ProjectRow.init(link:)) {
            if let i = rows.firstIndex(where: { $0.id == row.id }) {
                if rows[i].status == .done { rows[i] = row }
            } else {
                rows.append(row)
            }
        }
        return rows
    }

    /// The project an address is in: /epitaxy/project/chan_… in the app, /code/project/chan_… on the web.
    static func project(in url: String) -> String? {
        guard let parts = URLComponents(string: url), parts.host == "claude.ai" else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        guard path.count == 3, ["epitaxy", "code"].contains(path[0]), path[1] == "project", isID(path[2], "chan_") else { return nil }
        return path[2]
    }

    /// The thread an address shows beside its project's chat.
    static func thread(in url: String) -> String? {
        let items = URLComponents(string: url)?.queryItems ?? []
        return items.first { $0.name == "thread" }?.value.flatMap { isID($0, "cmsg_") ? $0 : nil }
    }

    static func link(project: String, thread: String? = nil) -> String {
        "claude://claude.ai/epitaxy/project/\(project)" + (thread.map { "?thread=\($0)" } ?? "")
    }

    private static func isID(_ text: String, _ prefix: String) -> Bool {
        text.hasPrefix(prefix) && text.count > prefix.count
            && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private init?(link: ProjectLink) {
        guard let project = Self.project(in: link.url) else { return nil }
        let title = link.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        self.title = title
        if let thread = Self.thread(in: link.url) {
            guard Self.isGroup(link.group) else { return nil } // (a mention of it in a conversation)
            id = "code-\(thread)"
            self.link = Self.link(project: project, thread: thread)
            // ("Waiting on you" is a turn that is over, with or without a question: finished, as claude.ai's
            // "blocked" is for other cloud sessions.)
            let working = link.group.range(of: #"^(Working|Running)\b"#, options: .regularExpression) != nil
            status = working ? .thinking : .done
        } else {
            // (A link into a part of the project, such as its files, is not the project.)
            guard URLComponents(string: link.url)?.query == nil, link.label.hasPrefix(title) else { return nil }
            id = "code-\(project)"
            self.link = Self.link(project: project)
            let words = link.label.dropFirst(title.count)
            func says(_ pattern: String) -> Bool {
                words.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            }
            status = says(#"\bawaiting\b"#) ? .waiting : says(#"\b(running|working)\b"#) ? .thinking : .done
        }
    }
}
