import SwiftUI
import MusicDomain

/// 61 · The four meters of mastering 2.0 (design §5.4): song loudness, the loudest moment, the quiet-to-loud range and
/// width and mono. Horizontal LED segments (DESIGN_SYSTEM_RU §7) on an opaque panel 168 pt tall: a caption in plain
/// words on the left, the value in monospaced digits on the right. Values come from the measurement or, while the
/// song plays, from a 30 Hz snapshot of the kernel's meter (never from the audio thread). Each meter is one
/// accessibility element whose value is words; the peak holds 1 s. Functional drawing, no glass.
struct LoudnessMeterStack: View {
    /// What the meters show; nil fields read "—".
    struct Values: Equatable {
        var loudnessLUFS: Double?
        var targetLUFS: Double
        var peakDBTP: Double?
        var rangeLU: Double?
        var correlation: Double?
        /// The loudness is short-term (live) rather than integrated (measured).
        var live = false
    }

    let values: Values

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            loudness
            peak
            range
            width
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
    }

    private var loudness: some View {
        let value = values.loudnessLUFS
        let label = value.map { MasterCopy.format("%@ LUFS", MasterNumber.decibels($0)) } ?? "—"
        let over = value.map { $0 > values.targetLUFS + 0.5 } ?? false
        return MeterRow(caption: MasterCopy.text("Song loudness"), value: label,
                        fraction: value.map { MeterScale.fraction($0, from: -30, to: -5) },
                        mark: MeterScale.fraction(values.targetLUFS, from: -30, to: -5), markColor: .mint, hotFrom: nil,
                        accessibilityValue: loudnessWords(value, over: over))
            .accessibilityIdentifier("master.meter.loudness")
    }

    private var peak: some View {
        let value = values.peakDBTP
        let label = value.map { MasterCopy.format("%@ dBTP", MasterNumber.decibels($0)) } ?? "—"
        return MeterRow(caption: MasterCopy.text("Loudest moment"), value: label,
                        fraction: value.map { MeterScale.fraction($0, from: -20, to: 3) },
                        mark: MeterScale.fraction(-1, from: -20, to: 3), markColor: .studioText, hotFrom: MeterScale.fraction(-1, from: -20, to: 3),
                        accessibilityValue: value.map { MasterCopy.format("%@ dBTP", MasterNumber.decibels($0)) } ?? measureFirst)
            .accessibilityIdentifier("master.meter.peak")
    }

    private var range: some View {
        let value = values.rangeLU
        let words = value.map { MasterCopy.format("%@ LU · %@", MasterNumber.oneDecimal($0), MasterCopy.text(dynamicsKey($0))) }
        return MeterRow(caption: MasterCopy.text("Quiet-to-loud range"), value: words ?? "—",
                        fraction: value.map { MeterScale.fraction($0, from: 0, to: 20) }, mark: nil, markColor: .mint, hotFrom: nil,
                        accessibilityValue: words ?? measureFirst)
            .accessibilityIdentifier("master.meter.range")
    }

    private var width: some View {
        let value = values.correlation
        // Width as a percentage of an uncorrelated stereo image: 0 % is mono, above 100 % the sides cancel.
        let words = value.map { correlation in
            MasterCopy.format("%@%% · %@", String(Int((max(0, min(2, 1 - correlation)) * 100).rounded())),
                              MasterCopy.text(correlation >= 0 ? "holds up in mono" : "some of it disappears in mono"))
        }
        return MeterRow(caption: MasterCopy.text("Width and mono"), value: words ?? "—",
                        fraction: value.map { MeterScale.fraction($0, from: -1, to: 1) },
                        mark: MeterScale.fraction(0, from: -1, to: 1), markColor: .studioText, hotFrom: nil,
                        accessibilityValue: words ?? measureFirst)
            .accessibilityIdentifier("master.meter.width")
    }

    private var measureFirst: String { MasterCopy.text("Tap “Measure the whole song”") }

    private func dynamicsKey(_ range: Double) -> String {
        range < 4 ? "dense" : range <= 10 ? "lively" : "very dynamic; quiet parts get lost in a car"
    }

    private func loudnessWords(_ value: Double?, over: Bool) -> String {
        guard let value else { return measureFirst }
        let base = MasterCopy.format("Song loudness, minus %@ LUFS, target minus %@", MasterNumber.oneDecimal(abs(value)),
                                     MasterNumber.oneDecimal(abs(values.targetLUFS)))
        return over ? base + ", " + MasterCopy.text("louder than the target") : base
    }
}

/// Numbers the mastering screens show: one decimal in the reader's locale with a true minus sign ("−11,2").
enum MasterNumber {
    static func oneDecimal(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale.current
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minusSign = "−"
        return formatter.string(from: NSNumber(value: value.isFinite ? value : 0)) ?? String(format: "%.1f", value)
    }
    /// A level in dB with its sign ("−14,1"); "+2,8" when asked for a change.
    static func decibels(_ value: Double, signed: Bool = false) -> String {
        let text = oneDecimal(value)
        return signed && value >= 0.05 ? "+" + text : text
    }
}

enum MeterScale {
    static func fraction(_ value: Double, from low: Double, to high: Double) -> Double {
        guard value.isFinite else { return 0 }
        return max(0, min(1, (value - low) / (high - low)))
    }
}

/// One LED meter: caption, value, 24 segments, an optional target mark and a hot zone (the peak above −1 dBTP shows its
/// last segments in coral). The peak holds 1 s once it has risen.
private struct MeterRow: View {
    let caption: String
    let value: String
    let fraction: Double?
    let mark: Double?
    let markColor: Color
    let hotFrom: Double?
    let accessibilityValue: String
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var held: Double = 0
    @State private var heldAt = Date.distantPast

    private static let segments = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: caption).font(.footnote).foregroundStyle(Color.muted)
                Spacer(minLength: 8)
                Text(verbatim: value).font(.footnote.monospacedDigit()).foregroundStyle(Color.studioText)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            leds
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: caption))
        .accessibilityValue(Text(verbatim: accessibilityValue))
        .accessibilityAddTraits(.updatesFrequently)
        .onChange(of: fraction) { _, now in hold(now) }
    }

    private var leds: some View {
        let lit = Int(((fraction ?? 0) * Double(Self.segments)).rounded())
        let heldSegment = Int((held * Double(Self.segments)).rounded())
        return HStack(spacing: 2) {
            ForEach(0..<Self.segments, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color(index, lit: index < lit || (index == heldSegment - 1 && heldSegment > lit)))
                    .frame(height: 8)
            }
        }
        .overlay(alignment: .leading) { markLine }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var markLine: some View {
        if let mark {
            GeometryReader { proxy in
                Rectangle().fill(markColor).frame(width: 2, height: 14)
                    .offset(x: max(0, min(proxy.size.width - 2, proxy.size.width * mark - 1)), y: -3)
            }
            .frame(height: 8)
        }
    }

    private func color(_ index: Int, lit: Bool) -> Color {
        let hot = hotFrom.map { Double(index) / Double(Self.segments) >= $0 } ?? false
        guard lit else { return Color.raised.opacity(contrast == .increased ? 1 : 0.8) }
        return hot ? Color.record : Color.mint
    }

    private func hold(_ now: Double?) {
        let value = now ?? 0
        if value >= held || Date().timeIntervalSince(heldAt) > 1 { held = value; heldAt = Date() }
    }
}
