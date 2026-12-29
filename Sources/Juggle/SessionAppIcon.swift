import AppKit
import SwiftUI

extension Session {
    var iconBundle: String? {
        if let agentApp { return agentApp.bundle }
        if isOpenAI { return ChatGPTWatcher.bundleID }
        switch kind {
        case .desktop: return DesktopWatcher.bundleID
        case .web: return "com.google.Chrome"
        case .code:
            if !appBundle.isEmpty { return appBundle }
            if isEditor { return sourceLabel == "Cursor" ? AgentApp.cursor.bundle : "com.microsoft.VSCode" }
            return nil
        }
    }
}

/// Use the installed artwork, including custom icons, without bundling copies.
@MainActor enum SessionAppIcon {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for session: Session) -> NSImage? {
        guard let bundle = session.iconBundle else { return nil }
        if let image = cache.object(forKey: bundle as NSString) { return image }
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let image = workspace.icon(forFile: url.path)
        cache.setObject(image, forKey: bundle as NSString)
        return image
    }
}

/// Keep the native app visible even in the collapsed strip. The top-right corner
/// is reserved for the unread dot, and the lower-right badge carries the state.
struct SessionIcon: View {
    let session: Session
    var lifted = false

    var body: some View {
        if let icon = SessionAppIcon.image(for: session) {
            Image(nsImage: icon)
                .resizable()
                .renderingMode(.original)
                .interpolation(.high)
                .scaledToFit()
                .frame(width: Metrics.symbol, height: Metrics.symbol)
                .opacity(lifted || session.status != .done || session.unseen ? 1 : 0.82)
                .overlay(alignment: .bottomTrailing) { badge }
                .accessibilityHidden(true)
        } else {
            StatusDot(status: session.status, unseen: session.unseen, failed: session.failed,
                      lifted: lifted, openAI: session.isOpenAI, agent: session.agentApp != nil)
        }
    }

    private var mark: (name: String, color: Color) {
        switch session.status {
        case .waiting: return ("questionmark", Theme.violet)
        case .thinking: return ("ellipsis", Color(hex: 0x087DAA))
        case .done where session.failed: return ("exclamationmark", Color(hex: 0xCC413C))
        case .done: return ("checkmark", Color(hex: 0x24855E))
        case .ready: return ("bubble.left.fill", Color(hex: 0x49546A))
        case .unknown: return ("minus", Color(hex: 0x60636D))
        }
    }

    private var badge: some View {
        let size: CGFloat = session.status == .waiting ? 17 : 14
        return Image(systemName: mark.name)
            .font(.system(size: session.status == .waiting ? 11 : 8, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(mark.color, in: Circle())
            .overlay(Circle().stroke(Color(hex: 0x17181F), lineWidth: 1.5))
            .offset(x: 1, y: 1)
    }
}
