import Foundation

/// Converts the stylus's force into an eraser diameter in page points
/// (C06). The diameter is exactly the spec's formula
///     d = min + (max − min) × p^γ
/// with `p` the normalised pressure 0...1 and γ adjustable (1 by
/// default): min 0.1, max 100.1, γ 1 gives 0.1 / 50.1 / 100.1 at
/// p 0 / 0.5 / 1. Min and max are set as a pair in the eraser panel.
enum OwlPressureProfile {
    static let minimum: CGFloat = 0.1

    enum Input { case pressure, speed, native }

    /// Decide once at touch-down. A finger in Pencil-only mode belongs to
    /// the scroll view even when speed-based sizing is enabled.
    static func input(pencil: Bool, fingersDraw: Bool, speedMode: Bool,
                      force: CGFloat, limit: CGFloat, estimating: Bool) -> Input {
        if !pencil { return fingersDraw && speedMode ? .speed : .native }
        if limit.isFinite && limit > 1 {
            return .pressure
        }
        _ = force
        _ = estimating
        return speedMode ? .speed : .native
    }

    static func bounds(width: Double, minimum: Double, gamma: Double,
                       ceiling: Double) -> (width: Double, minimum: Double, gamma: Double) {
        let maximum = min(max(width.isFinite ? width : 16, 0.1), max(0.1, ceiling))
        let low = min(max(minimum.isFinite ? minimum : 0.1, 0.1), maximum, 160)
        return (maximum, low, min(max(gamma.isFinite ? gamma : 1, 0.2), 4))
    }

    /// The pure formula, in Double so the acceptance numbers are exact.
    static func diameter(minimum: Double, maximum: Double, gamma: Double, pressure p: Double) -> Double {
        let low = min(max(minimum.isFinite ? minimum : 0.1, 0.01), 400)
        let high = min(max(maximum.isFinite ? maximum : low, low), 480)
        let exponent = min(max(gamma.isFinite ? gamma : 1, 0.2), 4)
        let pressure = min(max(p.isFinite ? p : 0, 0), 1)
        return low + (high - low) * pow(pressure, exponent)
    }

    /// Hardware force normalised to 0...1: a dead zone for tentative
    /// contact, then a continuous sweep saturating before the absolute
    /// hardware limit so heavy use doesn't demand an unnatural press.
    static func normalised(force: CGFloat, limit: CGFloat) -> CGFloat {
        guard force.isFinite, force >= 0, limit.isFinite, limit > 1 else { return 0 }
        return min(1, max(0, (force / limit - 0.02) / 0.78))
    }

    /// The diameter for the eraser in hand at this touch. `base` is the
    /// maximum the canvas was configured with; the min/γ pair and the
    /// speed mode come from the toolbox's eraser, so panel changes apply
    /// to the very next stroke without reconfiguring the canvas.
    static func width(base: CGFloat, force: CGFloat, limit: CGFloat,
                      minimumWidth: Double = 0.1, gamma: Double = 1) -> CGFloat {
        guard base.isFinite, base > 0 else { return 1 }
        guard force.isFinite, limit.isFinite, limit > 1 else { return base }
        let p = normalised(force: force, limit: limit)
        return CGFloat(diameter(minimum: min(minimumWidth, Double(base)),
                                maximum: Double(base),
                                gamma: gamma,
                                pressure: Double(p)))
    }

    /// Speed mode for input without pressure (C06): the diameter grows
    /// with sweep speed between the same min/max pair, reaching the
    /// maximum around 1400 page points a second. A still touch erases at
    /// the minimum, so precise work stays possible.
    static func width(base: CGFloat, speed: CGFloat,
                      minimumWidth: Double = 0.1, gamma: Double = 1) -> CGFloat {
        guard base.isFinite, base > 0 else { return 1 }
        let p = min(max(speed.isFinite ? speed / 1400 : 0, 0), 1)
        return CGFloat(diameter(minimum: min(minimumWidth, Double(base)),
                                maximum: Double(base),
                                gamma: gamma,
                                pressure: Double(p)))
    }
}
