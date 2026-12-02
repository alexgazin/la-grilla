import Foundation
import MusicDomain

/// 60 · `LoopForge render`: a stratified sample of loops (evenly spaced in each family) rendered
/// through `OfflineRenderer` with the built-in sounds, as a loop plays in the browser's preview
/// (C major or A minor at the loop's middle tempo). Peak ≤ −1 dBFS, and integrated loudness within
/// ±6 dB of the family's median (a silent, broken or clipping loop fails). The share within ±1.5 dB
/// (the architect's target) is reported: calm and dense versions of a figure are meant to differ by
/// about 3 dB, so the loops keep their dynamics instead of being normalised.
enum RenderCheck {
    static let tolerance = 6.0
    static let target = 1.5

    struct Report { var text: String; var passed: Bool }
    struct Result { let id: String; let family: LoopFamily; let peakDBFS: Double; let lufs: Double }

    static func run(_ library: LoopLibrary, count: Int) async -> Report {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loopforge-render-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var results: [Result] = []
        var lines: [String] = []
        let perFamily = max(1, count / LoopFamily.allCases.count)
        for family in LoopFamily.allCases {
            let loops = library.loops.filter { $0.family == family }
            guard !loops.isEmpty else { continue }
            let picks = (0..<min(perFamily, loops.count)).map { loops[$0 * loops.count / min(perFamily, loops.count)] }
            for entry in picks {
                guard let project = LoopLibrary.audition(entry, project: Project(name: "Song", bars: 4), fit: false) else { lines.append("\(entry.id): did not build"); continue }
                let url = folder.appendingPathComponent(entry.id + ".wav")
                do {
                    let receipt = try await OfflineRenderer.render(project, to: url, settings: WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 0.5, dither: false))
                    let channels = try samples(Data(contentsOf: url))
                    let measured = LoudnessMeter.measure(channels: channels, rate: receipt.sampleRate)
                    results.append(Result(id: entry.id, family: family, peakDBFS: measured.samplePeakDBFS, lufs: measured.integratedLUFS))
                } catch { lines.append("\(entry.id): \(error)") }
            }
        }
        var passed = lines.isEmpty
        for family in LoopFamily.allCases {
            let rows = results.filter { $0.family == family && $0.lufs.isFinite && $0.lufs > -70 }
            guard !rows.isEmpty else { continue }
            let median = rows.map(\.lufs).sorted()[rows.count / 2]
            let loud = rows.filter { abs($0.lufs - median) > tolerance }
            let close = rows.filter { abs($0.lufs - median) <= target }
            let hot = rows.filter { $0.peakDBFS > -1 }
            let spread = (rows.map(\.lufs).min() ?? 0, rows.map(\.lufs).max() ?? 0)
            lines.append(String(format: "%@: %d loops, median %.1f LUFS (%.1f…%.1f), %d within ±1.5 dB, peak max %.1f dBFS; %d outside ±6 dB, %d over −1 dBFS",
                                family.rawValue, rows.count, median, spread.0, spread.1, close.count, rows.map(\.peakDBFS).max() ?? -200, loud.count, hot.count))
            for row in (hot + loud).prefix(8) { lines.append(String(format: "  %@ %.1f LUFS, peak %.1f dBFS", row.id, row.lufs, row.peakDBFS)) }
            if !loud.isEmpty || !hot.isEmpty { passed = false }
        }
        return Report(text: "LoopForge render: \(results.count) loops\n" + lines.joined(separator: "\n"), passed: passed)
    }

    /// The channels of a PCM WAV (16 or 24 bit) as floats.
    static func samples(_ data: Data) throws -> [[Float]] {
        let bytes = [UInt8](data)
        func u32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        var offset = 12, channels = 2, bits = 24
        while offset + 8 <= bytes.count {
            let id = String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self), size = u32(offset + 4)
            if id == "fmt " { channels = u16(offset + 10); bits = u16(offset + 22) }
            if id == "data" {
                let width = bits / 8, frames = min(size, bytes.count - offset - 8) / (width * channels)
                var result = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channels)
                var at = offset + 8
                for frame in 0..<frames {
                    for channel in 0..<channels {
                        let value: Int
                        if width == 3 { let raw = Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16; value = raw >= 1 << 23 ? raw - (1 << 24) : raw; result[channel][frame] = Float(value) / Float(1 << 23) }
                        else { let raw = u16(at); value = raw >= 1 << 15 ? raw - (1 << 16) : raw; result[channel][frame] = Float(value) / Float(1 << 15) }
                        at += width
                    }
                }
                return result
            }
            offset += 8 + size + (size % 2)
        }
        throw MusicError.invalidProject
    }
}
