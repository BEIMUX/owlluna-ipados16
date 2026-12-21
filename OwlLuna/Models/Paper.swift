import Foundation
import CoreGraphics

enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank, narrowRuled, wideRuled, grid, dotted, cornell, music
    case engineering, isometric, checklist, penmanship, dayPlanner, weekPlanner, storyboard

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: String(localized: "Blank")
        case .narrowRuled: String(localized: "Narrow Ruled")
        case .wideRuled: String(localized: "Wide Ruled")
        case .grid: String(localized: "Grid")
        case .dotted: String(localized: "Dotted")
        case .cornell: String(localized: "Cornell")
        case .music: String(localized: "Music Staff")
        case .engineering: String(localized: "Engineering")
        case .isometric: String(localized: "Isometric")
        case .checklist: String(localized: "Checklist")
        case .penmanship: String(localized: "Penmanship")
        case .dayPlanner: String(localized: "Day Planner")
        case .weekPlanner: String(localized: "Week Planner")
        case .storyboard: String(localized: "Storyboard")
        }
    }

    var family: PaperFamily { PaperFamily.allCases.first { $0.templates.contains(self) } ?? .writing }
}

/// How paper is grouped wherever it's listed.
enum PaperFamily: String, CaseIterable, Identifiable {
    case writing, grids, planning, creative

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .writing: String(localized: "Writing")
        case .grids: String(localized: "Grids")
        case .planning: String(localized: "Planning")
        case .creative: String(localized: "Creative")
        }
    }

    var templates: [PaperTemplate] {
        switch self {
        case .writing: [.blank, .narrowRuled, .wideRuled, .penmanship, .checklist]
        case .grids: [.grid, .engineering, .dotted, .isometric]
        case .planning: [.cornell, .dayPlanner, .weekPlanner]
        case .creative: [.music, .storyboard]
        }
    }
}

enum PaperColor: String, Codable, CaseIterable, Identifiable {
    case white, ivory, yellow, kraft, sage, blush, gray, charcoal, chalkboard

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white: String(localized: "White")
        case .ivory: String(localized: "Ivory")
        case .yellow: String(localized: "Legal Pad")
        case .gray: String(localized: "Gray")
        case .charcoal: String(localized: "Charcoal")
        case .kraft: String(localized: "Kraft")
        case .sage: String(localized: "Sage")
        case .blush: String(localized: "Blush")
        case .chalkboard: String(localized: "Chalkboard")
        }
    }

    var rgb: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .white: (1, 1, 1)
        case .ivory: (0.992, 0.976, 0.925)
        case .yellow: (1, 0.973, 0.765)
        case .gray: (0.925, 0.929, 0.937)
        case .charcoal: (0.165, 0.169, 0.184)
        case .kraft: (0.851, 0.769, 0.627)
        case .sage: (0.867, 0.898, 0.843)
        case .blush: (0.965, 0.894, 0.878)
        case .chalkboard: (0.169, 0.243, 0.212)
        }
    }

    var isDark: Bool { self == .charcoal || self == .chalkboard }
}

enum PageSize: String, Codable, CaseIterable, Identifiable {
    case letter, a4, a5, widescreen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .letter: String(localized: "US Letter")
        case .a4: String(localized: "A4")
        case .a5: String(localized: "A5")
        case .widescreen: String(localized: "Widescreen")
        }
    }

    var points: CGSize {
        switch self {
        case .letter: CGSize(width: 612, height: 792)
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .a5: CGSize(width: 419.53, height: 595.28)
        case .widescreen: CGSize(width: 960, height: 540)
        }
    }

    /// The same sheet turned: portrait has the short side across, landscape the long side.
    /// Widescreen's stored points are already landscape, so turning it gives 540×960.
    func points(landscape: Bool) -> CGSize {
        let short = min(points.width, points.height), long = max(points.width, points.height)
        return landscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
    }

    /// The named size and orientation a page's points already are, if they are one.
    static func matching(_ size: CGSize) -> (size: PageSize, landscape: Bool)? {
        for candidate in allCases {
            if candidate.points(landscape: false) == size { return (candidate, false) }
            if candidate.points(landscape: true) == size { return (candidate, true) }
        }
        return nil
    }
}

/// A page's own paper style beyond its template and colour (ZoomNotes Page
/// Settings), kept in the page's extra keys so older builds keep it untouched.
/// A line setting that was never touched stays nil, and the template's own
/// ruling is drawn exactly as before; only what the reader set is honoured.
struct OwlPageStyle: Equatable, Sendable {
    /// "none", "paper" (纸纹), "linen" (布纹) or "grid" (细格纹).
    var texture = "none"
    /// The gap between the template's rules, in page points.
    var lineSpacing: Double?
    /// The ruling's weight, 1 being the template's own.
    var lineWidth: Double?
    /// The ruling's colour as "RRGGBB".
    var lineColourHex: String?
    /// Margin guide inset in page points, drawn dashed inside the page edge.
    var margin: Double?
    /// Surround (desktop/frame) colour as "RRGGBB", drawn as the band
    /// framing the page in the editor, thumbnails and exports.
    var surroundHex: String?

    init() {}

    init(extra: [String: JSONValue]) {
        if let texture = extra["owlTexture"]?.stringValue,
           ["paper", "linen", "grid"].contains(texture) {
            self.texture = texture
        }
        if let spacing = extra["owlLineSpacing"]?.doubleValue, spacing.isFinite {
            lineSpacing = min(max(spacing, 8), 120)
        }
        if let width = extra["owlLineWidth"]?.doubleValue, width.isFinite {
            lineWidth = min(max(width, 0.25), 6)
        }
        lineColourHex = extra["owlLineColour"]?.stringValue
        if let margin = extra["owlMargin"]?.doubleValue, margin.isFinite, margin > 0 {
            self.margin = min(margin, 240)
        }
        surroundHex = extra["owlSurroundColour"]?.stringValue
    }

    var isEmpty: Bool {
        texture == "none" && lineSpacing == nil && lineWidth == nil && lineColourHex == nil
            && margin == nil && surroundHex == nil
    }

    /// What a slot or thumbnail is keyed by, so a style change is redrawn;
    /// empty (and so unchanged from older builds) when nothing was set.
    var key: String {
        guard !isEmpty else { return "" }
        let spacing = lineSpacing.map { String($0) } ?? "-"
        let width = lineWidth.map { String($0) } ?? "-"
        let marginText = margin.map { String($0) } ?? "-"
        return "|s:\(texture),\(spacing),\(width),\(lineColourHex ?? "-"),\(marginText),\(surroundHex ?? "-")"
    }
}

extension NotebookPage {
    var owlPageStyle: OwlPageStyle { OwlPageStyle(extra: extra) }
}
