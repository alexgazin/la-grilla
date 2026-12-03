import Foundation

/// Build 44: one velocity for the built-in keybed. The live note, the recorded
/// phrase and the WAV export use the same value, so level differences can only
/// come from the project's own track fader and master.
///
/// 58: the handpan map plays the strength of the touch instead (`HandpanTouch`) while
/// "Touch strength" is on; the live note and the recorded phrase still share that value.
public enum KeyboardPerformance {
    public static let velocity = 100
    /// 58: a VoiceOver activation of a handpan field (no finger position to read).
    public static let accessibleVelocity = 88

    /// The velocity a played key sends and records: the touch's when "Touch strength" is on and
    /// the surface reads one, else the fixed `velocity` (as in 57).
    public static func velocity(touch: Int?, touchStrength: Bool) -> Int {
        guard touchStrength, let touch else { return velocity }
        return min(127, max(1, touch))
    }
}

/// 58 (A12) · Strength from where the finger lands on a handpan field: louder and brighter near
/// the centre. The curve is quadratic in the distance from the centre, 112 in the middle and 44
/// at the rim; a ring at 55 % of the radius marks the sweet spot.
public enum HandpanTouch {
    public static let centre = 112
    public static let edge = 44
    /// Radius of the sweet-spot ring, as a share of the field's radius.
    public static let sweetSpot = 0.55
    /// The VoiceOver actions "Soft" and "Strong".
    public static let soft = 60
    public static let strong = 112

    /// 44 + 68 · (1 − (d / r)²): `distance` is the share of the radius (0 centre, 1 rim; beyond
    /// the rim counts as the rim).
    public static func velocity(distance: Double) -> Int {
        let share = distance.isFinite ? min(1, max(0, distance)) : 1
        return Int((Double(edge) + Double(centre - edge) * (1 - share * share)).rounded())
    }

    /// The velocity of a touch at (`x`, `y`) inside an elliptic field of `width` × `height`
    /// whose top-left corner is at the origin.
    public static func velocity(x: Double, y: Double, width: Double, height: Double) -> Int {
        velocity(distance: distance(x: x, y: y, width: width, height: height))
    }

    /// The normalised elliptic distance of (`x`, `y`) from the field's centre: 0 centre, 1 rim.
    public static func distance(x: Double, y: Double, width: Double, height: Double) -> Double {
        guard width > 0, height > 0 else { return 1 }
        let dx = (x - width / 2) / (width / 2), dy = (y - height / 2) / (height / 2)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// How strongly a played field fills with mint: 35 % at the rim's strength, 100 % at the
    /// centre's, following the velocity.
    public static func fill(velocity: Int) -> Double {
        let share = Double(min(centre, max(edge, velocity)) - edge) / Double(centre - edge)
        return 0.35 + 0.65 * share
    }
}
