import XCTest
@testable import Juggle

/// Claude Code projects and their threads, by what the desktop app's sidebar and Threads panel say. Made-up names only.
final class ProjectRowsTests: XCTestCase {
    private let project = "https://claude.ai/epitaxy/project/chan_01Abc"

    func testTheSidebarSaysWhichProjectsRun() {
        let rows = ProjectRow.rows(from: [
            ProjectLink(url: project, label: "Billing, Running", title: "Billing"),
            ProjectLink(url: "https://claude.ai/epitaxy/project/chan_01Def", label: "Running costs, Unread messages", title: "Running costs"),
            ProjectLink(url: "https://claude.ai/project/01a203aa", label: "A chat project, Running", title: "A chat project"),
        ])
        XCTAssertEqual(rows.map(\.id), ["code-chan_01Abc", "code-chan_01Def"])
        XCTAssertEqual(rows.map(\.status), [.thinking, .done])
        XCTAssertEqual(rows[0].title, "Billing")
        XCTAssertEqual(rows[0].link, "claude://claude.ai/epitaxy/project/chan_01Abc")
    }

    func testAThreadStandsAsItsHeadingSays() {
        func thread(_ id: String, _ group: String) -> ProjectLink {
            ProjectLink(url: "\(project)?thread=cmsg_\(id)", label: "Fix \(id) Unread", title: "Fix \(id)", group: group)
        }
        let rows = ProjectRow.rows(from: [
            thread("a", "Working · 1"), thread("b", "Waiting on you · 1"), thread("c", "Resolved · 38"), thread("d", ""),
        ])
        XCTAssertEqual(rows.map(\.id), ["code-cmsg_a", "code-cmsg_b", "code-cmsg_c"])
        XCTAssertEqual(rows.map(\.status), [.thinking, .done, .done])
        XCTAssertEqual(rows[0].link, "claude://claude.ai/epitaxy/project/chan_01Abc?thread=cmsg_a")
    }

    /// The heading alone tells it, with the threads under it folded away. (A heading in a conversation doesn't.)
    func testTheWorkingHeadingCountsThreadsAtWork() {
        XCTAssertTrue(ProjectRow.countsThreadsAtWork("Working · 2"))
        for heading in ["Working · 0", "Working on the form", "Waiting on you · 1", "Idle · 2", "Resolved · 38", ""] {
            XCTAssertFalse(ProjectRow.countsThreadsAtWork(heading), heading)
        }
    }

    /// A thread open in the Threads panel takes the list's place: the page's address says which it is.
    func testAnOpenThreadIsKnownByTheAddress() {
        let row = ProjectRow.open(project + "?thread=cmsg_a", title: "Fix a", working: true)
        XCTAssertEqual(row?.id, "code-cmsg_a")
        XCTAssertEqual(row?.status, .thinking)
        XCTAssertEqual(row?.isThread, true)
        XCTAssertEqual(ProjectRow.open(project + "?thread=cmsg_a", title: "Fix a", working: false)?.status, .done)
        XCTAssertEqual(["Threads", " ", "Fix a"].compactMap(ProjectRow.threadName(inPanel:)), ["Fix a"])
    }

    /// A click on a thread's row reads both from the row's own link.
    func testAThreadsLinkTellsItsProjectAndThread() {
        let link = ProjectRow.link(project: "chan_01Abc", thread: "cmsg_a")
        XCTAssertEqual(ProjectRow.project(in: link), "chan_01Abc")
        XCTAssertEqual(ProjectRow.thread(in: link), "cmsg_a")
        XCTAssertNil(ProjectRow.thread(in: ProjectRow.link(project: "chan_01Abc")))
    }

    func testLinksIntoAProjectAreNotTheProject() {
        XCTAssertTrue(ProjectRow.rows(from: [
            ProjectLink(url: project + "?overviewTab=library", label: "View all", title: "View all"),
            ProjectLink(url: project + "?overviewDoc=original%3Achat%2F1", label: "An old chat", title: "An old chat", group: "Idle · 1"),
        ]).isEmpty)
    }

    /// The sidebar beside a project's page can list chats: it says nothing of which Code sessions the app has.
    func testAProjectsPageHasNoListOfCodeSessions() {
        XCTAssertNil(DesktopWatcher.codeList(url: project, title: "Billing - Claude Code", links: ["Billing", "A chat"]))
        XCTAssertNotNil(DesktopWatcher.codeList(url: "https://claude.ai/epitaxy/local_1", title: "Billing - Claude", links: ["Billing"]))
    }
}
