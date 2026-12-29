import AppKit
import SwiftUI
import XCTest
@testable import Juggle

/// Both menus drawn as lists, to compare with the design's `menus.png`: the menu bar icon's on a light Mac with
/// sessions waiting and on a dark Mac with none, and the round widget's right-click menu. The first and last items
/// are `MenuEntries`' own (words, symbols, shortcuts, which can be chosen); the middle sections are sketched from
/// `MenuBarItem` and `WidgetMenu`, as a real menu can't be drawn off screen. Made-up counts only.
/// `JUGGLE_SHOTS=1 JUGGLE_SHOTS_OUT=<folder> swift test --filter MenuShots`; an ordinary `swift test` skips it.
final class MenuShots: XCTestCase {
    private var out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("juggle-menu-shots")

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["JUGGLE_SHOTS"] == "1", "set JUGGLE_SHOTS=1 to draw the menus")
        if let folder = env["JUGGLE_SHOTS_OUT"], !folder.isEmpty { out = URL(fileURLWithPath: folder) }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    @MainActor func testMenus() throws {
        let view = HStack(alignment: .top, spacing: 28) {
            Column(caption: "Menu bar icon · light Mac · 2 need you") {
                MenuSketch(light: true, header: "2 need you · 3 working · 1 unseen",
                           top: MenuEntries.top(waiting: 2, widgetShown: true), end: MenuEntries.end(updates: true))
            }
            Column(caption: "Menu bar icon · dark Mac · nothing waiting") {
                MenuSketch(light: false, header: "2 working",
                           top: MenuEntries.top(waiting: 0, widgetShown: true), end: MenuEntries.end(updates: true))
            }
            Column(caption: "Round widget, right-click · dark Mac · 1 needs you") {
                MenuSketch(light: false, header: nil,
                           top: MenuEntries.top(waiting: 1, widgetShown: true), end: MenuEntries.end(updates: true))
            }
        }
        .padding(28)
        .background(LinearGradient(colors: [Color(hex: 0x5A4E78), Color(hex: 0x2E2742)], startPoint: .top, endPoint: .bottom))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: out.appendingPathComponent("menus.png"))
    }
}

private struct Column<Content: View>: View {
    let caption: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(caption).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.8))
            content()
        }
    }
}

/// A menu as macOS draws one: a rounded plate, items with their symbol, title and shortcut, titled sections.
private struct MenuSketch: View {
    let light: Bool
    /// The menu bar menu's header line (nil: the right-click menu, which has none).
    let header: String?
    let top: [MenuEntry]
    let end: [MenuEntry]

    private var ink: Color { light ? .black.opacity(0.85) : .white.opacity(0.9) }
    private var faint: Color { light ? .black.opacity(0.3) : .white.opacity(0.3) }
    private var quiet: Color { light ? .black.opacity(0.5) : .white.opacity(0.5) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Juggle").font(.system(size: 13, weight: .semibold)).foregroundColor(ink)
                    Text(header).font(.system(size: 11)).foregroundColor(quiet)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                divider
            }
            ForEach(top, id: \.title) { item($0.title, $0.symbol, shortcut: $0.shortcut, enabled: $0.enabled) }
            divider
            section("Show As")
            item("Side Strip", "sidebar.right")
            item("Round Widget", "circle.circle", checked: true)
            divider
            section("The List")
            item("Opens on Hover", "cursorarrow.rays", checked: true)
            item("Always Open", "pin")
            item("Group by Account", "person.2", checked: true)
            divider
            section("Sessions")
            item("Clear Finished Sessions", "checkmark.circle")
            item("Remove All Sessions…", "trash")
            item("Watch Claude Chats (Beta)", "macwindow")
            item("Watch Grok Bot & Muse (Beta)", "macwindow.on.rectangle")
            divider
            ForEach(end, id: \.title) { item($0.title, $0.symbol, shortcut: $0.shortcut, enabled: $0.enabled) }
        }
        .padding(.vertical, 5)
        .frame(width: 330)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(light ? Color(hex: 0xF2F0F6) : Color(hex: 0x2B2833)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(faint.opacity(0.5), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 12, x: 0, y: 6)
    }

    private var divider: some View {
        Rectangle().fill(faint.opacity(0.5)).frame(height: 0.5).padding(.horizontal, 14).padding(.vertical, 5)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(quiet).padding(.horizontal, 14).padding(.vertical, 3)
    }

    private func item(_ title: String, _ symbol: String, shortcut: String = "", enabled: Bool = true, checked: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(checked ? 1 : 0).frame(width: 10)
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 18)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 12)
            Text(shortcut).font(.system(size: 13)).foregroundColor(enabled ? quiet : faint)
        }
        .foregroundColor(enabled ? ink : faint)
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}
