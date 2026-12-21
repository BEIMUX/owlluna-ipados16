import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let rgba = OwlLunaRGBA(hex: hex, alpha: alpha)
        self.init(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
    }

    /// "RRGGBB" (the table and page-style panels), or "RRGGBBAA" as the pen's
    /// tint is stored when a style is applied to a table; a leading "#" is let by.
    convenience init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt32(text, radix: 16) else { return nil }
        self.init(hex: text.count == 8 ? value >> 8 : value)
    }
}
