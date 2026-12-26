import Foundation
import AudioDSP

public struct AudioAssetRecord:Codable,Equatable,Identifiable,Sendable {
    /// 61: `.stem` = a stem the iPhone separated (group T): its file lives in the stem library, not the project folder,
    /// and portable files leave it out unless the musician includes stems.
    public enum Origin:String,Codable,Sendable{case microphone,syntheticFixture,plugin,stem
        /// 70 · A studio version made by ACE-Step 1.5 on fal.ai (the AI label reads it).
        case studio
        /// 71 · Printed from «Лента», the four-head tape loop (recorded on this phone).
        case tape}
    public var origin:Origin;public var recordedAt:Date?;public var inputLatencySeconds:Double?;public var tempoBPM:Double?
    public var id:UUID
    public var sha256:String;public var byteCount:Int;public var sampleRate:Double;public var duration:Double
    /// 60: 1 or 2 interleaved channels; nil = 1 (every 54/59 take).
    public var channels:Int?
    /// 60: the sample format; nil = Float32 (54/59 CAF), `.pcm24` for build-60 takes.
    public var encoding:AudioEncoding?
    /// 61: which stem a `.stem` record is (source sha256, model, kind); nil for every other record.
    public var stem:StemRef?
    public var relativePath:String{"Assets/"+id.uuidString+".caf"}
    /// 60: a build-60 take (stereo, Int24 or long): it streams from disk and makes the song schema 17.
    public var isAudio2:Bool{channels != nil || encoding != nil}
    public init(id:UUID=UUID(),sha256:String,byteCount:Int,sampleRate:Double,duration:Double,origin:Origin = .microphone,recordedAt:Date?=nil,inputLatencySeconds:Double?=nil,tempoBPM:Double?=nil){self.origin=origin;self.recordedAt=recordedAt;self.inputLatencySeconds=inputLatencySeconds;self.tempoBPM=tempoBPM;self.id=id;self.sha256=sha256;self.byteCount=byteCount;self.sampleRate=sampleRate;self.duration=duration}
    /// 59: takes are recorded up to 120 s (audio takes since 54, voice takes from 59); a quarter
    /// second of margin. Was 30.25 s, which refused every audio take longer than 30 s.
    public static let maximumDuration=120.25
    /// 60: build-60 takes: up to 10 minutes and 180 MB each (architect A1.1).
    public static let audio2MaximumDuration=600.25
    public static let audio2MaximumBytes=180_000_000
    /// 61: a stem (Int16 stereo 48 kHz CAF): 10 minutes is 115 MB (architect A1.2).
    public static let stemMaximumBytes=128_000_000
    public func validate()throws {
        guard recordedAt==nil || recordedAt!.timeIntervalSinceReferenceDate.isFinite,inputLatencySeconds==nil || (inputLatencySeconds!.isFinite && (0...2).contains(inputLatencySeconds!)),tempoBPM==nil || (tempoBPM!.isFinite && (40...240).contains(tempoBPM!))else{throw MusicError.invalidProject}
        let isStem=origin == .stem || stem != nil
        let maximumBytes=isStem ? Self.stemMaximumBytes:isAudio2 ? Self.audio2MaximumBytes:32_000_000,longest=isAudio2 || isStem ? Self.audio2MaximumDuration:Self.maximumDuration
        // 61: a stem record names its stem, and only a stem record does.
        if isStem{guard origin == .stem,let stem else{throw MusicError.invalidProject};try stem.validate()}
        guard sha256.utf8.count==64,sha256.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),(64...maximumBytes).contains(byteCount),sampleRate.isFinite,[44100.0,48000.0].contains(sampleRate),duration.isFinite,(0.05...longest).contains(duration)else{throw MusicError.invalidProject}
        if let channels{guard (1...2).contains(channels)else{throw MusicError.invalidProject}}
    }
}
/// 60 · The sample format of a stored take (`AudioAssetRecord.encoding`).
/// 61: `.pcm16` for stems (Int16 CAF, group T).
public enum AudioEncoding:String,Codable,CaseIterable,Sendable{case float32,pcm24,pcm16}
public enum AssetIntegrity {
    public static func sha256(_ data:Data)throws->String {
        guard data.count<=40_000_000 else{throw ExportError.archiveTooLarge}
        var output=[CChar](repeating:0,count:65)
        let success=data.withUnsafeBytes{bytes in lg_sha256(bytes.baseAddress?.assumingMemoryBound(to:UInt8.self),Int32(data.count),&output)}
        guard success==1 else{throw ExportError.invalidArchive}
        return String(decoding:output.prefix(64).map{UInt8(bitPattern:$0)},as:UTF8.self)
    }
    public static func validate(_ data:Data,record:AudioAssetRecord)throws {
        try record.validate()
        guard data.count==record.byteCount,try sha256(data)==record.sha256,Array(data.prefix(4))==Array("caff".utf8)else{throw ExportError.invalidArchive}
        let bytes=[UInt8](data)
        func integer(_ position:Int,_ count:Int)throws->UInt64{guard position>=0,position+count<=bytes.count else{throw ExportError.invalidArchive};return bytes[position..<position+count].reduce(0){($0<<8)|UInt64($1)}}
        guard try integer(4,2)==1 else{throw ExportError.invalidArchive}
        // 61: the record's own format (a stem is Int16 stereo); a 54 take is mono Float32, 4 bytes a frame, as before.
        let channels=UInt64(record.channels ?? 1),bits:UInt64=record.encoding == .pcm16 ? 16:record.encoding == .pcm24 ? 24:32,frameBytes=channels*bits/8
        var cursor=8,foundFormat=false,foundData=false,steps=0
        while cursor+12<=bytes.count,steps<64 {
            let name=String(bytes:bytes[cursor..<cursor+4],encoding:.ascii),rawSize=try integer(cursor+4,8)
            let size=(rawSize==UInt64.max && name=="data") ? UInt64(bytes.count-cursor-12):rawSize
            guard size<=UInt64(bytes.count-cursor-12)else{throw ExportError.invalidArchive}
            let start=cursor+12
            if name=="desc"{guard size==32 else{throw ExportError.invalidArchive};let rate=Double(bitPattern:try integer(start,8));guard abs(rate-record.sampleRate)<0.5,Array(bytes[start+8..<start+12])==Array("lpcm".utf8),try integer(start+24,4)==channels,try integer(start+28,4)==bits else{throw ExportError.invalidArchive};foundFormat=true}
            if name=="data"{guard size>=4,(size-4)%frameBytes==0 else{throw ExportError.invalidArchive};let duration=Double(size-4)/(record.sampleRate*Double(frameBytes));guard abs(duration-record.duration)<0.1 else{throw ExportError.invalidArchive};foundData=true}
            cursor=start+Int(size);steps+=1
        }
        guard foundFormat,foundData,cursor==bytes.count else{throw ExportError.invalidArchive}
    }
}

// MARK: - 60 · Build-60 takes on disk (architect A1.2; group V)

public extension AssetIntegrity {
    /// The SHA-256 of a file of any size, read in 1 MB pieces through the streaming digest
    /// (`lg_sha256_begin/update/end`): a ten-minute stereo take is never read into memory at once.
    static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let state = lg_sha256_begin() else { throw ExportError.invalidArchive }
        var finished = false
        defer { if !finished { var discard = [CChar](repeating: 0, count: 65); _ = lg_sha256_end(state, &discard) } }
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            let ok = chunk.withUnsafeBytes { bytes in lg_sha256_update(state, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(chunk.count)) }
            guard ok == 1 else { throw ExportError.invalidArchive }
        }
        var output = [CChar](repeating: 0, count: 65)
        finished = true
        guard lg_sha256_end(state, &output) == 1 else { throw ExportError.invalidArchive }
        return String(decoding: output.prefix(64).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// A stored take checked without reading it into memory: the size, the CAF header
    /// (`lg_take_check`: rate, channels, sample format, frames against the record) and the streamed
    /// SHA-256. Build-54/59 takes keep their exact in-memory check (`validate(_:record:)`).
    static func validateFile(_ url: URL, record: AudioAssetRecord) throws {
        try record.validate()
        guard record.isAudio2 else { return try validate(Data(contentsOf: url), record: record) }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size == record.byteCount else { throw ExportError.invalidArchive }
        var info = LGTakeInfo()
        guard lg_take_check(url.path, &info) == 1 else { throw ExportError.invalidArchive }
        let channels = record.channels ?? 1
        let encoding = record.encoding ?? .float32
        let bits: Int32 = encoding == .pcm24 ? 24 : encoding == .pcm16 ? 16 : 32
        guard Double(info.rate) == record.sampleRate, Int(info.channels) == channels,
              info.bits == bits, (info.isFloat == 1) == (encoding == .float32),
              abs(Double(info.frames) / record.sampleRate - record.duration) < 0.1 else { throw ExportError.invalidArchive }
        guard try sha256(fileAt: url) == record.sha256 else { throw ExportError.invalidArchive }
    }
}

/// 60 · Room on the iPhone for recording (architect A1.2): a take may start only with its planned
/// size plus 500 MB free, so the song, the system and the next save always have room.
public enum TakeSpace {
    /// Kept free beyond the planned take.
    public static let reserveBytes: Int64 = 500_000_000
    /// Bytes of an Int24 take: 3 bytes a sample per channel, plus the CAF header.
    public static func bytes(seconds: Double, channels: Int, sampleRate: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0, sampleRate.isFinite, sampleRate > 0 else { return 0 }
        return Int64((seconds * sampleRate).rounded(.up)) * Int64(max(1, min(2, channels))) * 3 + 4_096
    }
    /// True when a take of up to `seconds` can be recorded with `freeBytes` available.
    public static func canRecord(seconds: Double, channels: Int, sampleRate: Double, freeBytes: Int64) -> Bool {
        freeBytes - reserveBytes >= bytes(seconds: seconds, channels: channels, sampleRate: sampleRate)
    }
    /// Seconds of recording `freeBytes` allows (after the reserve), at most the 600 s a take may be:
    /// "Room for 41 min of recording · 10 min stereo ≈ 173 MB".
    public static func recordableSeconds(freeBytes: Int64, channels: Int, sampleRate: Double) -> Double {
        let perSecond = Double(max(1, min(2, channels))) * 3 * sampleRate
        guard perSecond > 0 else { return 0 }
        return max(0, Double(freeBytes - reserveBytes - 4_096) / perSecond)
    }
    /// Bytes the volume holding `url` has free for important data (0 when the system cannot say).
    public static func freeBytes(at url: URL) -> Int64 {
        #if os(iOS) || os(macOS)
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage { return important }
        #endif
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]), let capacity = values.volumeAvailableCapacity { return Int64(capacity) }
        return 0
    }
}
