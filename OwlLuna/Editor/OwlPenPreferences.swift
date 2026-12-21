import Foundation

/// Numeric entry is independent of slider travel and of the locale's decimal glyph.
/// Widths and percentages are small values, so grouping separators aren't accepted.
enum OwlPenNumber {
    static func value(_ text: String, range: ClosedRange<Double>, locale: Locale = .current) -> Double? {
        let decimal = locale.decimalSeparator ?? "."
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = decimal == "." ? source : source.replacingOccurrences(of: decimal, with: ".")
        guard normalized.range(of: #"^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              let value = Double(normalized), range.contains(value) else { return nil }
        return value
    }
}

/// A quick-colour set only defines the visible swatches. Applying a colour to the active pen is a separate action.
struct OwlPenPalette: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var swatches: [UInt32]
}

struct OwlPenPaletteSelection: Codable, Equatable {
    static let defaultID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    static let limit = 48
    private(set) var custom: [OwlPenPalette] = []
    private(set) var selected = OwlPenPaletteSelection.defaultID

    var active: OwlPenPalette? { custom.first { $0.id == selected } }

    mutating func select(_ id: UUID) {
        guard id == Self.defaultID || custom.contains(where: { $0.id == id }) else { return }
        selected = id
    }

    enum PaletteError: LocalizedError {
        case name, empty, malformed(String), tooMany

        var errorDescription: String? {
            switch self {
            case .name: "请输入色盘名称。"
            case .empty: "至少需要一种颜色。"
            case .malformed(let token): "「\(token)」不是有效颜色。请使用 #RRGGBB。"
            case .tooMany: "每个色盘最多保存 48 种颜色。"
            }
        }
    }

    static func hex(_ swatch: UInt32) -> String { String(format: "#%06X", swatch >> 8) }

    static func parse(_ list: String) throws -> [UInt32] {
        let split = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;，；、"))
        let tokens = list.components(separatedBy: split).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { throw PaletteError.empty }
        var seen = Set<UInt32>()
        var swatches: [UInt32] = []
        for token in tokens {
            let value = token.hasPrefix("#") ? String(token.dropFirst()) : token
            guard value.utf8.count == 6, value.utf8.allSatisfy({
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }), let rgb = UInt32(value, radix: 16) else { throw PaletteError.malformed(token) }
            let tint = rgb << 8 | 0xFF
            if seen.insert(tint).inserted { swatches.append(tint) }
            if swatches.count > limit { throw PaletteError.tooMany }
        }
        return swatches
    }

    /// Validate all swatches before publishing changes; a bad entry never partially replaces the palette.
    @discardableResult
    mutating func save(id: UUID? = nil, name: String, list: String) throws -> UUID {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw PaletteError.name }
        let swatches = try Self.parse(list)
        if let id, let index = custom.firstIndex(where: { $0.id == id }) {
            custom[index].name = cleanName
            custom[index].swatches = swatches
            selected = id
            return id
        }
        let palette = OwlPenPalette(id: UUID(), name: cleanName, swatches: swatches)
        custom.append(palette)
        selected = palette.id
        return palette.id
    }

    mutating func delete(_ id: UUID) {
        custom.removeAll { $0.id == id }
        if selected == id { selected = Self.defaultID }
    }

    /// One colour collection a step up or down the strip list; the colours
    /// and the selection stay as they are.
    mutating func renamePalette(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = custom.firstIndex(where: { $0.id == id }) else { return }
        custom[index].name = clean
    }

    mutating func movePalette(_ id: UUID, by step: Int) {
        guard step == -1 || step == 1, let from = custom.firstIndex(where: { $0.id == id }),
              custom.indices.contains(from + step) else { return }
        custom.swapAt(from, from + step)
    }

    /// Reorder / remove / add a swatch of one named collection, whichever
    /// collection is selected: the strips all show their colours, so each
    /// strip is edited in place. False when nothing changed; a collection
    /// keeps at least one colour and at most `limit`.
    @discardableResult
    mutating func editSwatches(of id: UUID, _ edit: (inout [UInt32]) -> Void) -> Bool {
        guard let index = custom.firstIndex(where: { $0.id == id }) else { return false }
        var swatches = custom[index].swatches
        let before = swatches
        edit(&swatches)
        var seen = Set<UInt32>()
        swatches = swatches.filter { seen.insert($0).inserted }
        guard !swatches.isEmpty, swatches.count <= Self.limit, swatches != before else { return false }
        custom[index].swatches = swatches
        return true
    }

    /// The swatches on show: the chosen palette's, or the caller's built-in set while no palette is chosen.
    func swatches(fallback: [UInt32]) -> [UInt32] { active?.swatches ?? fallback }

    /// Reorders or removes one swatch of the palette on show. Editing the built-in set first copies it into a
    /// palette of the user's own, so the built-in colours themselves never change. False when nothing moved:
    /// a palette keeps at least one colour, as `save` requires.
    @discardableResult
    mutating func editSwatches(fallback: [UInt32], _ edit: (inout [UInt32]) -> Void) -> Bool {
        var swatches = swatches(fallback: fallback)
        let before = swatches
        edit(&swatches)
        var seen = Set<UInt32>()
        swatches = swatches.filter { seen.insert($0).inserted }
        guard !swatches.isEmpty, swatches.count <= Self.limit, swatches != before else { return false }
        if let index = custom.firstIndex(where: { $0.id == selected }) {
            custom[index].swatches = swatches
        } else {
            let palette = OwlPenPalette(id: UUID(), name: "我的色盘", swatches: swatches)
            custom.append(palette)
            selected = palette.id
        }
        return true
    }

    /// Where a dragged swatch lands: `rows` rows from where it started, kept inside the list.
    static func dropIndex(from start: Int, rows: Int, count: Int) -> Int {
        min(max(start + rows, 0), max(count - 1, 0))
    }
}

/// One colour as numbers, for the detail view's RGB / HSV sliders and fields. Channels are 0...255,
/// hue 0..<360, saturation and value 0...100. A tint packs RRGGBBAA, as everywhere else.
enum OwlColourMath {
    static func rgb(of tint: UInt32) -> (red: Int, green: Int, blue: Int) {
        (Int(tint >> 24 & 0xFF), Int(tint >> 16 & 0xFF), Int(tint >> 8 & 0xFF))
    }

    static func tint(red: Int, green: Int, blue: Int) -> UInt32 {
        let clamp = { UInt32(min(max($0, 0), 255)) }
        return clamp(red) << 24 | clamp(green) << 16 | clamp(blue) << 8 | 0xFF
    }

    static func hsv(of tint: UInt32) -> (hue: Double, saturation: Double, value: Double) {
        let (r, g, b) = rgb(of: tint)
        let red = Double(r) / 255, green = Double(g) / 255, blue = Double(b) / 255
        let high = max(red, green, blue), low = min(red, green, blue), span = high - low
        var hue = 0.0
        if span > 0 {
            switch high {
            case red: hue = 60 * ((green - blue) / span).truncatingRemainder(dividingBy: 6)
            case green: hue = 60 * ((blue - red) / span + 2)
            default: hue = 60 * ((red - green) / span + 4)
            }
            if hue < 0 { hue += 360 }
        }
        return (hue, high == 0 ? 0 : span / high * 100, high * 100)
    }

    static func tint(hue: Double, saturation: Double, value: Double) -> UInt32 {
        let wrapped = hue.truncatingRemainder(dividingBy: 360)
        let hue = wrapped < 0 ? wrapped + 360 : wrapped
        let saturation = min(max(saturation, 0), 100) / 100
        let brightness = min(max(value, 0), 100) / 100
        let chroma = brightness * saturation
        let second = chroma * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
        let match = brightness - chroma
        let (red, green, blue): (Double, Double, Double) = switch hue {
        case ..<60: (chroma, second, 0)
        case ..<120: (second, chroma, 0)
        case ..<180: (0, chroma, second)
        case ..<240: (0, second, chroma)
        case ..<300: (second, 0, chroma)
        default: (chroma, 0, second)
        }
        return tint(red: Int(((red + match) * 255).rounded()),
                    green: Int(((green + match) * 255).rounded()),
                    blue: Int(((blue + match) * 255).rounded()))
    }

    /// A typed "#RRGGBB" (the # may be left off), or nil.
    static func tint(hex text: String) -> UInt32? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard value.utf8.count == 6, let rgb = UInt32(value, radix: 16),
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        return rgb << 8 | 0xFF
    }
}
