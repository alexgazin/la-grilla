import AVFoundation
import CoreText
import CoreVideo
import Foundation

// MARK: - 72 · «Лента»: a vertical video of a performance
//
// 1080×1920 at 30 frames a second: the tape's ring with the phrase round it, the four heads where they were at that
// moment (recorded 30 times a second while playing), a glow that follows the loudness, the preset's name and
// "Made with La Grilla". Frames are drawn offline into H.264 and joined with the recorded sound into an MP4.

enum TapeVideoExporter {
    enum Failure: Error { case writer, pixels }
    static let width = 1080, height = 1920
    static let heads: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.47, 0.36), (1, 0.78, 0.32), (0.32, 0.86, 0.8), (0.66, 0.56, 1)]

    static func encode(audio: URL, frames timeline: [TapeVideoFrame], waveform: [Float], title: String, to url: URL, fps: Int = 30,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: audio)
        let seconds = try await asset.load(.duration).seconds
        let count = max(1, Int(seconds * Double(fps)))
        let silent = url.deletingLastPathComponent().appendingPathComponent("tape-frames-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: silent) }
        let writer = try AVAssetWriter(outputURL: silent, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writer }
        writer.startSession(atSourceTime: .zero)
        guard let background = backgroundImage(waveform: waveform, title: title) else { throw Failure.pixels }
        var cursor = 0
        var trails: [[CGPoint]] = Array(repeating: [], count: 4)
        for frame in 0..<count {
            try Task.checkCancellation()
            let time = Double(frame) / Double(fps)
            while cursor + 1 < timeline.count, timeline[cursor + 1].seconds <= time { cursor += 1 }
            let moment = timeline.isEmpty ? TapeVideoFrame(seconds: time, positions: [0, 0, 0, 0], level: 0, recording: false) : timeline[cursor]
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(4)) }
            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? Failure.writer }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let pixels = buffer else { throw Failure.pixels }
            CVPixelBufferLockBaseAddress(pixels, [])
            let drawn: Bool = {
                guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
                context.draw(background, in: CGRect(x: 0, y: 0, width: width, height: height))
                drawHeads(moment, trails: &trails, time: time, in: context)
                drawProgress(time / max(0.01, seconds), in: context)
                return true
            }()
            CVPixelBufferUnlockBaseAddress(pixels, [])
            guard drawn else { throw Failure.pixels }
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            if frame % 15 == 0 { progress(Double(frame) / Double(count) * 0.9) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writer }
        try? FileManager.default.removeItem(at: url)
        try await VideoExporter.mux(video: silent, audio: asset, to: url)
        progress(1)
    }

    // MARK: Drawing (CoreGraphics: y grows upwards)

    private static let center = CGPoint(x: Double(width) / 2, y: Double(height) * 0.56)
    private static let radius = 400.0

    private static func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    private static func backgroundImage(waveform: [Float], title: String) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colour(0.1, 0.07, 0.09), colour(0.03, 0.03, 0.05)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: Double(height)), end: .zero, options: [])
        // The reel: a soft disc, the tape round it, the phrase drawn as spokes.
        context.setFillColor(colour(0.12, 0.11, 0.13))
        context.fillEllipse(in: CGRect(x: center.x - radius - 70, y: center.y - radius - 70, width: (radius + 70) * 2, height: (radius + 70) * 2))
        context.setStrokeColor(colour(0.93, 0.84, 0.7, 0.18)); context.setLineWidth(3)
        context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        let bins = max(1, waveform.count)
        context.setLineCap(.round)
        for (index, value) in waveform.enumerated() {
            let angle = Double(index) / Double(bins) * 2 * .pi - .pi / 2
            let inner = radius - 18 - Double(value) * 120, outer = radius - 18 + Double(value) * 40
            context.setStrokeColor(colour(0.93, 0.84, 0.7, 0.35 + CGFloat(value) * 0.5)); context.setLineWidth(5)
            context.move(to: point(inner, -angle)); context.addLine(to: point(outer, -angle)); context.strokePath()
        }
        for lane in 0..<4 {
            let (r, g, b) = heads[lane]
            context.setStrokeColor(colour(r, g, b, 0.14)); context.setLineWidth(10)
            let laneRadius = radius + 40 + Double(lane) * 24
            context.strokeEllipse(in: CGRect(x: center.x - laneRadius, y: center.y - laneRadius, width: laneRadius * 2, height: laneRadius * 2))
        }
        text(title, size: 64, bold: true, colour: colour(0.95, 0.93, 0.9), y: 170, in: context)
        text("La Grilla · Tape", size: 40, bold: false, colour: colour(0.62, 0.6, 0.62), y: 250, in: context)
        text("Made with La Grilla", size: 36, bold: false, colour: colour(0.62, 0.6, 0.62), y: Double(height) - 150, in: context)
        return context.makeImage()
    }

    private static func point(_ r: Double, _ angle: Double) -> CGPoint { CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle)) }

    private static func drawHeads(_ moment: TapeVideoFrame, trails: inout [[CGPoint]], time: Double, in context: CGContext) {
        // A glow in the middle that breathes with the loudness.
        let glow = CGFloat(min(1, moment.level * 1.6))
        let core = moment.recording ? colour(1, 0.25, 0.3, 0.25 + glow * 0.5) : colour(0.93, 0.84, 0.7, 0.12 + glow * 0.4)
        context.setFillColor(core)
        let size = 150 + Double(glow) * 90
        context.fillEllipse(in: CGRect(x: center.x - size, y: center.y - size, width: size * 2, height: size * 2))
        for lane in 0..<min(4, moment.positions.count) {
            let (r, g, b) = heads[lane]
            let angle = -(moment.positions[lane] * 2 * .pi - .pi / 2)
            let at = point(radius + 40 + Double(lane) * 24, angle)
            trails[lane].append(at)
            if trails[lane].count > 10 { trails[lane].removeFirst() }
            for (index, past) in trails[lane].enumerated() {
                let alpha = CGFloat(index + 1) / CGFloat(trails[lane].count) * 0.35
                context.setFillColor(colour(r, g, b, alpha))
                context.fillEllipse(in: CGRect(x: past.x - 9, y: past.y - 9, width: 18, height: 18))
            }
            context.setFillColor(colour(r, g, b, 0.35))
            context.fillEllipse(in: CGRect(x: at.x - 30, y: at.y - 30, width: 60, height: 60))
            context.setFillColor(colour(r, g, b))
            context.fillEllipse(in: CGRect(x: at.x - 15, y: at.y - 15, width: 30, height: 30))
        }
    }

    private static func drawProgress(_ fraction: Double, in context: CGContext) {
        let left = 120.0, right = Double(width) - 120, y = 300.0
        context.setFillColor(colour(1, 1, 1, 0.12))
        context.fill(CGRect(x: left, y: y, width: right - left, height: 6))
        context.setFillColor(colour(0.93, 0.84, 0.7))
        context.fill(CGRect(x: left, y: y, width: (right - left) * min(1, max(0, fraction)), height: 6))
    }

    private static func text(_ string: String, size: CGFloat, bold: Bool, colour fill: CGColor, y: Double, in context: CGContext) {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                         NSAttributedString.Key(kCTForegroundColorAttributeName as String): fill]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes) as CFAttributedString)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        context.textPosition = CGPoint(x: (Double(width) - bounds.width) / 2, y: Double(height) - y - Double(size))
        CTLineDraw(line, context)
    }
}
