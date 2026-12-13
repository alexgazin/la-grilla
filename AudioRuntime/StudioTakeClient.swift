import AVFoundation
import Foundation
import MusicDomain

// MARK: - 70 · Studio version: the app's side of the La Grilla server's /fal routes
//
// The song goes to the server that already holds the Claude key (`GrillaClaudeServerURL`), with the
// same access code (built into the test IPA, or the musician's own). The fal key never reaches the
// iPhone. A musician who only has their own Claude key and no code cannot use it (the server pays).

enum StudioTakeError: Error, LocalizedError, Equatable {
    case noServer, offline, unauthorized, limit, balance, failed, tooLong, decode
    var errorDescription: String? {
        let key = switch self {
        case .noServer: "Studio version needs the La Grilla server. Settings › Claude › La Grilla server."
        case .offline: "No internet. The song stays as it is."
        case .unauthorized: "The access code was not accepted."
        case .limit: "Today's studio versions are used up. Try again tomorrow."
        case .balance: "The studio balance is used up. Ask the owner to top it up."
        case .failed: "The studio could not make this version. Try again."
        case .tooLong: "Studio version takes songs with notes, up to 6 minutes."
        case .decode: "The studio version could not be opened."
        }
        return StudioCopy.text(key)
    }
}

enum StudioCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Studio", comment: "70 · Studio version") }
}

enum StudioTakeClient {
    /// The server base (no path) and the access code, or nil when there is none.
    static func connection() -> (base: URL, code: String)? {
        let settings = ClaudeSettings.load()
        let own = settings.accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = !own.isEmpty ? own : ClaudeTransport.builtInCode
        var text = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if own.isEmpty || text.isEmpty { text = ClaudeTransport.defaultServer }
        guard !code.isEmpty, !text.isEmpty else { return nil }
        if !text.hasPrefix("https://") { text = "https://" + text.replacingOccurrences(of: "http://", with: "") }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/v1/messages") { text.removeLast("/v1/messages".count) }
        guard let base = URL(string: text) else { return nil }
        return (base, code)
    }

    static var isAvailable: Bool { connection() != nil }

    private static func call(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let (base, code) = connection() else { throw StudioTakeError.noServer }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = 60
        request.setValue(code, forHTTPHeaderField: "x-lagrilla-code")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw StudioTakeError.offline }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401, 403: throw StudioTakeError.unauthorized
        case 402: throw StudioTakeError.balance
        case 429: throw StudioTakeError.limit
        default: throw StudioTakeError.failed
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Puts the rendered song on fal's CDN through a signed slot; returns its URL for the job.
    static func upload(_ file: URL) async throws -> String {
        let slot = try await call("fal/upload", body: ["content_type": "audio/mp4", "file_name": "song.m4a"])
        guard let put = (slot["upload_url"] as? String).flatMap(URL.init(string:)), let fileURL = slot["file_url"] as? String else { throw StudioTakeError.failed }
        var request = URLRequest(url: put)
        request.httpMethod = "PUT"
        request.timeoutInterval = 300
        request.setValue("audio/mp4", forHTTPHeaderField: "content-type")
        do {
            let (_, response) = try await URLSession.shared.upload(for: request, fromFile: file)
            guard ((response as? HTTPURLResponse)?.statusCode ?? 0) < 300 else { throw StudioTakeError.failed }
        } catch let error as StudioTakeError { throw error } catch { throw StudioTakeError.offline }
        return fileURL
    }

    static func start(_ body: [String: Any]) async throws -> String {
        guard let id = try await call("fal/studio", body: body)["id"] as? String else { throw StudioTakeError.failed }
        return id
    }

    enum Poll: Equatable { case waiting(position: Int?), done(URL) }

    static func poll(_ id: String) async throws -> Poll {
        let answer = try await call("fal/result/" + id)
        switch answer["status"] as? String {
        case "done":
            guard let url = (answer["audio_url"] as? String).flatMap(URL.init(string:)) else { throw StudioTakeError.failed }
            return .done(url)
        case "pending": return .waiting(position: answer["position"] as? Int)
        default: throw StudioTakeError.failed
        }
    }

    /// Waits for the job (usually 10–30 s; the first one after a pause can queue for minutes),
    /// reporting the queue position. Gives up after 15 minutes.
    static func wait(_ id: String, update: @MainActor (Int?) -> Void) async throws -> URL {
        let started = Date()
        while Date().timeIntervalSince(started) < 900 {
            try Task.checkCancellation()
            switch try await poll(id) {
            case .done(let url): return url
            case .waiting(let position): await update(position)
            }
            try await Task.sleep(for: .seconds(3))
        }
        throw StudioTakeError.failed
    }

    /// Downloads the result and writes it as a build-60 take: CAF Int24 stereo at 48 kHz.
    static func download(_ remote: URL, folder: URL) async throws -> TakeFileInfo {
        let raw: URL
        do {
            let (temporary, response) = try await URLSession.shared.download(from: remote)
            guard ((response as? HTTPURLResponse)?.statusCode ?? 0) < 300 else { throw StudioTakeError.failed }
            raw = folder.appendingPathComponent("studio-source." + (remote.pathExtension.isEmpty ? "flac" : remote.pathExtension))
            try? FileManager.default.removeItem(at: raw)
            try FileManager.default.moveItem(at: temporary, to: raw)
        } catch let error as StudioTakeError { throw error } catch { throw StudioTakeError.offline }
        let target = folder.appendingPathComponent("studio-\(UUID().uuidString).caf")
        return try await Task.detached(priority: .userInitiated) { try convert(raw, to: target) }.value
    }

    nonisolated static func convert(_ source: URL, to target: URL) throws -> TakeFileInfo {
        guard let input = try? AVAudioFile(forReading: source),
              let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
              let converter = AVAudioConverter(from: input.processingFormat, to: format) else { throw StudioTakeError.decode }
        let limit = Int64(AudioAssetRecord.audio2MaximumDuration * 48_000)
        let writer = try CAFInt24Writer(url: target, rate: 48_000, channels: 2, maximumFrames: limit)
        let chunk: AVAudioFrameCount = 8192
        var finished = false
        while !finished {
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw StudioTakeError.decode }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { count, state in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: count),
                      (try? input.read(into: buffer, frameCount: count)) != nil, buffer.frameLength > 0 else { state.pointee = .endOfStream; return nil }
                state.pointee = .haveData
                return buffer
            }
            if status == .error || error != nil { writer.cancel(); throw StudioTakeError.decode }
            if output.frameLength > 0, let channels = output.floatChannelData {
                // A mono result plays on both sides.
                let right = format.channelCount > 1 ? channels[1] : channels[0]
                try writer.append(planar: [UnsafePointer(channels[0]), UnsafePointer(right)], count: Int(output.frameLength))
            }
            finished = status == .endOfStream || (status == .inputRanDry && output.frameLength == 0)
        }
        return try writer.finish()
    }
}
