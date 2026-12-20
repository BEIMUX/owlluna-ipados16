import Foundation

@main
struct OwlPenPreferencesTests {
    static func main() throws {
        let chinese = Locale(identifier: "zh-Hans-CN")
        let french = Locale(identifier: "fr-FR")
        precondition(OwlPenNumber.value(" 0 ", range: 0...100, locale: chinese) == 0)
        precondition(OwlPenNumber.value(".125", range: 0...100, locale: chinese) == 0.125)
        precondition(OwlPenNumber.value("12.750", range: 0...100, locale: chinese) == 12.75)
        precondition(OwlPenNumber.value("75", range: 10...100, locale: chinese) == 75)
        precondition(OwlPenNumber.value("12,75", range: 10...100, locale: french) == 12.75)
        precondition(OwlPenNumber.value("9.999", range: 10...100, locale: chinese) == nil)
        precondition(OwlPenNumber.value("100.1", range: 10...100, locale: chinese) == nil)
        for bad in ["-1", "a1", "75%", "Inf", "1e2", "1.2.3", "1\n2", "60,50", ""] {
            precondition(OwlPenNumber.value(bad, range: 0...100, locale: chinese) == nil)
        }

        var palettes = OwlPenPaletteSelection()
        precondition(palettes.active == nil && palettes.selected == OwlPenPaletteSelection.defaultID)
        let green = try palettes.save(name: "  植物  ", list: "#fe0040，008045\nFe0040")
        precondition(palettes.active?.name == "植物")
        precondition(palettes.active?.swatches == [0xFE0040FF, 0x008045FF])
        let blue = try palettes.save(name: "蓝色", list: "#002fff; #00CCEE")
        precondition(palettes.active?.swatches == [0x002FFFFF, 0x00CCEEFF])
        palettes.select(green)
        precondition(palettes.active?.id == green)
        let beforeInvalidEdit = palettes
        do {
            _ = try palettes.save(id: green, name: "坏的", list: "#0FF000\nbad")
            preconditionFailure("Partially invalid batch must fail atomically")
        } catch OwlPenPaletteSelection.PaletteError.malformed(_) {}
        precondition(palettes == beforeInvalidEdit)
        let same = try palettes.save(id: green, name: "墨绿", list: "1B2230")
        precondition(same == green && palettes.custom.count == 2)
        precondition(palettes.active?.swatches == [0x1B2230FF])
        let loaded = try JSONDecoder().decode(OwlPenPaletteSelection.self, from: JSONEncoder().encode(palettes))
        precondition(loaded == palettes)
        palettes.delete(blue)
        precondition(palettes.selected == green)
        palettes.delete(green)
        precondition(palettes.active == nil && palettes.selected == OwlPenPaletteSelection.defaultID)
        let tooMany = (0...OwlPenPaletteSelection.limit).map { String(format: "%06X", $0) }.joined(separator: ",")
        do {
            _ = try OwlPenPaletteSelection.parse(tooMany)
            preconditionFailure("More than 48 swatches must not be accepted")
        } catch OwlPenPaletteSelection.PaletteError.tooMany {}
        precondition(OwlPenPaletteSelection.hex(0x002FFFFF) == "#002FFF")

        // Dragging swatches: editing the built-in set copies it into a palette of the user's own.
        var edited = OwlPenPaletteSelection()
        let fallback: [UInt32] = [0xFF0000FF, 0x00FF00FF, 0x0000FFFF]
        precondition(edited.editSwatches(fallback: fallback) { list in
            list.remove(at: 0)
            list.insert(0xFF0000FF, at: 2)
        })
        precondition(edited.active?.swatches == [0x00FF00FF, 0x0000FFFF, 0xFF0000FF])
        // Dragging out removes, but a palette keeps at least one colour.
        precondition(edited.editSwatches(fallback: fallback) { $0.removeAll { $0 == 0x00FF00FF } })
        precondition(edited.active?.swatches == [0x0000FFFF, 0xFF0000FF])
        precondition(edited.editSwatches(fallback: fallback) { $0.removeAll { $0 == 0x0000FFFF } })
        precondition(!edited.editSwatches(fallback: fallback) { $0.removeAll() })
        precondition(edited.active?.swatches == [0xFF0000FF])
        precondition(OwlPenPaletteSelection.dropIndex(from: 1, rows: 5, count: 3) == 2)
        precondition(OwlPenPaletteSelection.dropIndex(from: 1, rows: -5, count: 3) == 0)

        // Colour detail math round-trips.
        precondition(OwlColourMath.rgb(of: 0x1B2230FF) == (0x1B, 0x22, 0x30))
        precondition(OwlColourMath.tint(red: 27, green: 34, blue: 48) == 0x1B2230FF)
        precondition(OwlColourMath.tint(hex: "#fe0040") == 0xFE0040FF)
        precondition(OwlColourMath.tint(hex: "FE004") == nil)
        precondition(OwlColourMath.tint(hex: "GGGGGG") == nil)
        for tint: UInt32 in [0xFF0000FF, 0x00FF00FF, 0x0000FFFF, 0xE8B023FF, 0x808080FF, 0x000000FF, 0xFFFFFFF0 | 0x0F] {
            let hsv = OwlColourMath.hsv(of: tint)
            let back = OwlColourMath.tint(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value)
            let a = OwlColourMath.rgb(of: tint), b = OwlColourMath.rgb(of: back)
            precondition(abs(a.red - b.red) <= 1 && abs(a.green - b.green) <= 1 && abs(a.blue - b.blue) <= 1,
                         "HSV round trip drifted for \(OwlPenPaletteSelection.hex(tint))")
        }
        print("Exact pen numeric entry, locale parsing, palette edits and colour math passed.")
    }
}
