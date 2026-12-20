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
        print("Exact pen numeric entry, locale parsing, and atomic palette edits / migration passed.")
    }
}
