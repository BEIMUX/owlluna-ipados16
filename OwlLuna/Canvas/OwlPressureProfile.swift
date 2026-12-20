import Foundation

/// Converts the stylus's force into a width in page points. The width shown
/// in the eraser panel is the ceiling; unsupported input uses that preset.
enum OwlPressureProfile {
    static let minimum: CGFloat = 0.1

    static func width(base: CGFloat, force: CGFloat, limit: CGFloat) -> CGFloat {
        guard base.isFinite, base > 0 else { return 1 }
        guard force.isFinite, force >= 0, limit.isFinite, limit > 1 else { return base }
        let low = min(minimum, base)
        // Dead zone for tentative contact, then a continuous sweep. Saturate
        // before the absolute hardware limit so heavy use doesn't demand
        // an unnatural amount of pressure on the stylus.
        let normal = min(1, max(0, (force / limit - 0.02) / 0.78))
        return low + (base - low) * normal
    }
}
