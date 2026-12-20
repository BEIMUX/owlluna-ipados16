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
}
