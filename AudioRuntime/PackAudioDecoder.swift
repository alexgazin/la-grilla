import AudioToolbox
import Foundation
import MusicDomain

/// 59 · Decodes a pack instrument's AAC (`.m4a`; any format ExtAudioFile opens) to interleaved
/// Int16 at the file's own rate and channel count, for `PackInstaller` to write into the `.lgs3`
/// cache with the kernel's `lg_pack_write_*`. ExtAudioFile honours the m4a's encoder delay and
/// padding, so frame 0 is the first real sample and `PackZone.start` positions are exact. Runs on
/// the installer's background task, never on the audio thread.
struct AudioToolboxPackDecoder: PackAudioDecoding {
    func open(_ url: URL) throws -> any PackAudioReader { try ExtAudioPackReader(url: url) }
}

final class ExtAudioPackReader: PackAudioReader {
    let rate: Int
    let channels: Int
    private var file: ExtAudioFileRef?

    init(url: URL) throws {
        var reference: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &reference) == noErr, let reference else { throw PackInstallError.decode(url.lastPathComponent) }
        file = reference
        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(reference, kExtAudioFileProperty_FileDataFormat, &size, &source) == noErr,
              source.mChannelsPerFrame == 1 || source.mChannelsPerFrame == 2, source.mSampleRate > 0 else {
            ExtAudioFileDispose(reference); file = nil
            throw PackInstallError.decode(url.lastPathComponent)
        }
        channels = Int(source.mChannelsPerFrame)
        rate = Int(source.mSampleRate.rounded())
        let bytesPerFrame = UInt32(2 * channels)
        var client = AudioStreamBasicDescription(mSampleRate: source.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                 mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0)
        guard ExtAudioFileSetProperty(reference, kExtAudioFileProperty_ClientDataFormat,
                                      UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client) == noErr else {
            ExtAudioFileDispose(reference); file = nil
            throw PackInstallError.decode(url.lastPathComponent)
        }
    }

    deinit { if let file { ExtAudioFileDispose(file) } }

    func seek(to frame: Int64) throws {
        guard let file, ExtAudioFileSeek(file, frame) == noErr else { throw PackInstallError.decode("seek") }
    }

    func read(into buffer: UnsafeMutablePointer<Int16>, frames: Int) throws -> Int {
        guard let file, frames > 0 else { return 0 }
        var count = UInt32(frames)
        var list = AudioBufferList(mNumberBuffers: 1,
                                   mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(frames * channels * 2),
                                                         mData: UnsafeMutableRawPointer(buffer)))
        guard ExtAudioFileRead(file, &count, &list) == noErr else { throw PackInstallError.decode("read") }
        return Int(count)
    }
}
