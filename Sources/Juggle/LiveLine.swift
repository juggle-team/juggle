import AppKit
import SwiftUI

extension Metrics {
    /// The text column of a row: the list less its grid (gutters, insets, the icon and its gap).
    static let rowText: CGFloat = listWidth - 2 * gutter - 2 * inner - symbol - symbolGap
    /// A pinned row's: less its pin mark.
    static let pinnedRowText: CGFloat = rowText - 14
    /// The "needs you" card's: the row's, less the Jump button and its gaps.
    static let cardText: CGFloat = rowText - 56 - 2 * symbolGap
    /// The text column of a notice card next to the round widget.
    static let toastText: CGFloat = toastWidth - 2 * margin - symbol - symbolGap
    /// A notice beside the strip: its widest, and its side padding.
    static let calloutWidest: CGFloat = 300
    static let calloutPadding: CGFloat = 16
}

/// How a live text is fitted into its line. SwiftUI's own truncation puts its "…" anywhere (after a "*" or
/// a "-", against the "?"), so the view measures with the line's fonts and cuts the text itself: back to
/// the last letter or digit, then "…", then the ask's "?"; a file name in the middle, so its extension stays.
///
/// A line is measured whole, as one string with a run per part in that part's weight. SwiftUI lays each part
/// out a touch wider than AppKit measures it (about a point a part, `LiveLineLayoutTests` checks it against
/// SwiftUI itself); scaling the whole line for that over-counts a long line by more than a word.
enum LiveFit {
    static let size: CGFloat = 11

    /// A part of a line: its words and their weight.
    struct Run {
        let text: String
        let weight: NSFont.Weight
        init(_ text: String, _ weight: NSFont.Weight) {
            self.text = text
            self.weight = weight
        }
    }

    /// What SwiftUI adds to each part over AppKit's measure.
    private static let perPart: CGFloat = 1.5

    /// The width SwiftUI gives these parts set one after the other at 11 pt.
    static func width(_ runs: [Run]) -> CGFloat {
        let line = NSMutableAttributedString()
        var parts = 0
        for run in runs where !run.text.isEmpty {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: run.weight)
            line.append(NSAttributedString(string: run.text, attributes: [.font: font]))
            parts += 1
        }
        guard parts > 0 else { return 0 }
        return ceil(line.size().width + perPart * CGFloat(parts))
    }

    /// The width SwiftUI gives `s` at 11 pt in one weight.
    static func width(_ s: String, weight: NSFont.Weight) -> CGFloat { width([Run(s, weight)]) }

    static func leadWeight(_ live: LiveText) -> NSFont.Weight { live.kind == .activity ? .medium : .semibold }
    static func objectWeight(_ live: LiveText) -> NSFont.Weight { live.kind == .activity ? .regular : .medium }

    /// The object as shown when nothing more is cut (a store's cut gets its "…"), with its suffix.
    static func fullObject(_ live: LiveText) -> String {
        (live.cut ? (LiveText.endOfCut(live.object[...]) ?? "") : live.object) + live.suffix
    }

    /// The live text's parts as drawn with `object` (nil: in full), then `rest` in the regular weight (the
    /// " · 2m · api" after it on a row).
    static func runs(_ live: LiveText, object: String? = nil, rest: String = "") -> [Run] {
        let shown = object ?? fullObject(live)
        let gap = live.lead.isEmpty || shown.isEmpty ? "" : " "
        return [Run(live.lead, leadWeight(live)), Run(gap + shown, objectWeight(live)), Run(rest, .regular)]
    }

    static func leadWidth(_ live: LiveText) -> CGFloat {
        live.lead.isEmpty ? 0 : width(live.lead, weight: leadWeight(live))
    }

    /// The whole live text's width, uncut.
    static func width(_ live: LiveText) -> CGFloat { width(runs(live)) }

    /// The object (with its "…" and suffix) cut so the line (lead, object, then `rest`) fits `room`; nil when not
    /// one letter of it fits.
    static func object(_ live: LiveText, fitting room: CGFloat, rest: String = "") -> String? {
        let full = fullObject(live)
        func fits(_ object: String) -> Bool { width(runs(live, object: object, rest: rest)) <= room }
        if fits(full) { return full }
        if live.middle {
            let chars = Array(live.object)
            var head = Array(chars.prefix(chars.count / 2)), tail = Array(chars.suffix(chars.count - chars.count / 2))
            while !head.isEmpty, tail.count > 1 {
                let s = String(head) + "…" + String(tail) + live.suffix
                if fits(s) { return s }
                // (The end holds the extension: it gives up its letters last.)
                if head.count >= tail.count || tail.count <= 8 { head.removeLast() } else { tail.removeFirst() }
            }
            return nil
        }
        let object = Array(live.object)
        var n = object.count
        while n > 0 {
            if let end = LiveText.endOfCut(String(object.prefix(n))[...]), fits(end + live.suffix) { return end + live.suffix }
            n -= 1
        }
        return nil
    }

    /// The least of a title the "needs you" card keeps beside an ask before it shows only the ask's gist.
    static let titleFloor: CGFloat = 72

    /// Whether the card's line (title · ask, `width` wide) shows the whole ask: the title keeps at least
    /// `titleFloor`, or all it needs when it is shorter.
    static func keepsWholeAsk(title: String, live: LiveText, width: CGFloat = Metrics.cardText) -> Bool {
        let ask = self.width([Run(" · ", .regular)] + runs(live))
        return width - ask >= min(self.width(title, weight: .regular), titleFloor)
    }
}

/// A live text drawn: the lead in its state's colour, then the object (grey for an activity; for an ask the
/// whole of it is violet, so it reads as one thing against the grey context). `object` is the object as
/// fitted; nil: in full. `gistOnly`: only its shortest form.
struct LiveTextView: View {
    let live: LiveText
    var object: String?
    var gistOnly = false

    var body: some View {
        let leadColour = live.kind == .activity ? Ink.working.colour : Ink.ask.colour
        let objectColour = live.kind == .activity ? Ink.quiet.colour : Ink.ask.colour
        HStack(spacing: 0) {
            if gistOnly {
                Text(live.gist).fontWeight(LiveFit.leadWeight(live) == .semibold ? .semibold : .medium).foregroundColor(leadColour)
            } else {
                if !live.lead.isEmpty {
                    Text(live.lead).fontWeight(live.kind == .activity ? .medium : .semibold).foregroundColor(leadColour)
                }
                let shown = object ?? LiveFit.fullObject(live)
                if !shown.isEmpty {
                    Text((live.lead.isEmpty ? "" : " ") + shown)
                        .fontWeight(live.kind == .activity ? .regular : .medium)
                        .foregroundColor(objectColour)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// A session's second line with what it asks or does (spec §1.3): the live text, then how long and where.
/// It gives up the project first, then the origin, then cuts the live text; the time never goes.
struct LiveSecondLine: View {
    let session: Session
    let live: LiveText
    var origin: String?
    var width: CGFloat

    /// How the line is fitted: the object to show (nil: in full), or only the gist, and what follows it.
    struct Layout: Equatable {
        var object: String?
        var gistOnly = false
        var rest: String
    }

    /// The line fitted to `width`, given what may follow the live text, most first (the last is the least it
    /// keeps: the time).
    static func layout(_ live: LiveText, rests: [String], width: CGFloat) -> Layout {
        if let fits = rests.first(where: { LiveFit.width(LiveFit.runs(live, rest: $0)) <= width }) {
            return Layout(object: nil, rest: fits)
        }
        let tail = rests.last ?? ""
        if let object = LiveFit.object(live, fitting: width, rest: tail) { return Layout(object: object, rest: tail) }
        return Layout(object: nil, gistOnly: true, rest: tail)
    }

    var body: some View {
        let fitted = Self.layout(live, rests: [rest(origin: true, project: true), rest(origin: true, project: false),
                                               rest(origin: false, project: false)], width: width)
        // The whole line changes as one, by a short crossfade (none with Reduce Motion): the old line fades out
        // where it is and the new one fades in over it, so nothing slides and nothing moves after the fade.
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                LiveTextView(live: live, object: fitted.object, gistOnly: fitted.gistOnly)
                Text(fitted.rest).foregroundColor(Ink.quiet.colour).lineLimit(1).fixedSize()
            }
            .id(live)
            .transition(PanelController.reduceMotion ? .identity : .opacity.animation(.easeInOut(duration: 0.18)))
        }
        .font(.system(size: LiveFit.size))
        .monospacedDigit()
    }

    private func rest(origin showOrigin: Bool, project: Bool) -> String {
        var parts = [session.elapsed(at: Date())]
        if showOrigin, let origin, !origin.isEmpty { parts.append(origin) }
        if project, !session.project.isEmpty { parts.append(session.project) }
        return " · " + parts.joined(separator: " · ")
    }
}

extension Session {
    /// The tooltip of a row: its title, the same line its row shows (never anything raw), and where it lives.
    func tooltip(origin: String?) -> String {
        var lines = [shownTitle]
        if let live = liveLine { lines.append(live.text) }
        let place = [project, origin ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        if !place.isEmpty { lines.append(place) }
        return lines.joined(separator: "\n")
    }

    /// What VoiceOver says of it: "Migrate billing, needs you: Allow Bash: npm test, 2 minutes".
    func spoken(word: String) -> String {
        guard let live = liveLine else { return "\(shownTitle), \(word)" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.allowedUnits = [.day, .hour, .minute]
        f.maximumUnitCount = 1
        let since = f.string(from: max(60, Date().timeIntervalSince(self.since))) ?? ""
        return "\(shownTitle), \(status.label.lowercased()): \(live.spoken), \(since)"
    }
}
