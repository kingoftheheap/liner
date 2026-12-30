import AudioToolbox
import Foundation

/// Why a split was refused or stopped. The app words these (`SplitErrorMessage`).
public enum SplitError: Error, Equatable {
    case unreadable(String)
    case unsupportedFormat(String)
    case mixedFormats
    /// The files' total length minus the chapter list's.
    case lengthMismatch(differenceMs: Int)
    case noChapterLengths
    case sourceChanged(String)
    case notEnoughSpace
    case writeFailed(String)
    case checkFailed(String)
}

/// One original file's format and packet layout. Opened read-only, never written.
public struct SplitSource: Sendable, Equatable {
    public enum Format: Sendable, Equatable { case mp3, aac }

    public let url: URL
    let format: Format
    let sampleRate: Double
    let channels: UInt32
    let framesPerPacket: Int
    /// Encoder frames before the first real sample.
    let priming: Int
    /// Packets holding real audio; the encoder's own start and end packets are outside.
    let packets: Range<Int64>
    let byteCount: Int64
    let modified: Date?

    /// Length of the audio that is copied.
    public var seconds: Double {
        Double(packets.count * framesPerPacket) / sampleRate
    }

    public init(url: URL) throws {
        let name = url.lastPathComponent
        let file = try AudioFile(reading: url)
        let format = file.format
        switch format.mFormatID {
        case kAudioFormatMPEGLayer3: self.format = .mp3
        case kAudioFormatMPEG4AAC where !file.hasOtherAACLayer && format.mFramesPerPacket == 1024:
            self.format = .aac
        default: throw SplitError.unsupportedFormat(name)
        }
        guard format.mSampleRate > 0, format.mFramesPerPacket > 0 else {
            throw SplitError.unreadable(name)
        }
        let count = self.format == .mp3 ? try file.countPackets() : file.packetCount
        let table = file.packetTable
        let perPacket = Int(format.mFramesPerPacket)
        let priming = max(0, Int(table?.mPrimingFrames ?? 0))
        let remainder = max(0, Int(table?.mRemainderFrames ?? 0))
        let first = Int64(priming / perPacket)
        let end = count - Int64(remainder / perPacket)
        guard first < end else { throw SplitError.unreadable(name) }
        self.url = url
        sampleRate = format.mSampleRate
        channels = format.mChannelsPerFrame
        framesPerPacket = perPacket
        self.priming = priming
        packets = first ..< end
        (byteCount, modified) = Self.stamp(url)
    }

    static func stamp(_ url: URL) -> (Int64, Date?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return ((attributes?[.size] as? NSNumber)?.int64Value ?? -1,
                attributes?[.modificationDate] as? Date)
    }

    func matches(_ other: SplitSource) -> Bool {
        format == other.format && sampleRate == other.sampleRate && channels == other.channels
            && framesPerPacket == other.framesPerPacket
    }
}

/// Small owner for an `AudioFileID`.
final class AudioFile {
    let id: AudioFileID
    /// The file's name, for read errors.
    let name: String
    private var isOpen = true

    init(reading url: URL) throws {
        name = url.lastPathComponent
        var id: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &id) == noErr, let id else {
            throw SplitError.unreadable(name)
        }
        self.id = id
    }

    init(writingM4A url: URL, like source: AudioFile) throws {
        var format = source.format
        var id: AudioFileID?
        guard AudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &format, [], &id) == noErr,
              let id
        else { throw SplitError.writeFailed(url.lastPathComponent) }
        self.id = id
        name = url.lastPathComponent
        var size: UInt32 = 0
        if AudioFileGetPropertyInfo(source.id, kAudioFilePropertyMagicCookieData, &size, nil) ==
            noErr,
           size > 0
        {
            var cookie = [UInt8](repeating: 0, count: Int(size))
            AudioFileGetProperty(source.id, kAudioFilePropertyMagicCookieData, &size, &cookie)
            AudioFileSetProperty(id, kAudioFilePropertyMagicCookieData, size, cookie)
        }
    }

    func close() -> Bool {
        guard isOpen else { return true }
        isOpen = false
        return AudioFileClose(id) == noErr
    }

    deinit { _ = close() }

    private func property<T>(_ key: AudioFilePropertyID, _ initial: T) -> T? {
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioFileGetProperty(id, key, &size, $0)
        }
        return status == noErr ? value : nil
    }

    var format: AudioStreamBasicDescription {
        property(kAudioFilePropertyDataFormat, AudioStreamBasicDescription()) ?? .init()
    }

    /// For a constant-bitrate MP3 this is worked out from the file's size and can be one off;
    /// see `countPackets`.
    var packetCount: Int64 {
        Int64(clamping: property(kAudioFilePropertyAudioDataPacketCount, UInt64(0)) ?? 0)
    }

    var packetTable: AudioFilePacketTableInfo? {
        property(kAudioFilePropertyPacketTableInfo, AudioFilePacketTableInfo())
    }

    /// True for HE-AAC and others that list a second AAC kind besides plain AAC-LC.
    var hasOtherAACLayer: Bool {
        var size: UInt32 = 0
        guard AudioFileGetPropertyInfo(id, kAudioFilePropertyFormatList, &size, nil) == noErr else {
            return false
        }
        let count = Int(size) / MemoryLayout<AudioFormatListItem>.stride
        guard count > 0 else { return false }
        var items = [AudioFormatListItem](repeating: AudioFormatListItem(), count: count)
        AudioFileGetProperty(id, kAudioFilePropertyFormatList, &size, &items)
        // The size asked for first can be larger than the list; the call above corrects it.
        let used = Int(size) / MemoryLayout<AudioFormatListItem>.stride
        return items.prefix(used).contains { $0.mASBD.mFormatID != kAudioFormatMPEG4AAC }
    }

    /// The exact number of packets, found by reading to the end.
    func countPackets() throws -> Int64 {
        let batch: UInt32 = 512, capacity: UInt32 = 2 << 20
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Int(capacity), alignment: 16)
        defer { buffer.deallocate() }
        var sizes = [AudioStreamPacketDescription](repeating: .init(), count: Int(batch))
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            var count = batch, bytes = capacity
            let status = AudioFileReadPacketData(id, false, &bytes, &sizes, total, &count,
                                                 buffer.baseAddress)
            guard status == noErr || status == kAudioFileEndOfFileError else {
                throw SplitError.unreadable(name)
            }
            if count == 0 { return total }
            total += Int64(count)
        }
    }

    /// Calls `body` with the bytes and sizes of the packets in `range`, in batches.
    func read(_ range: Range<Int64>,
              _ body: (UnsafeRawBufferPointer, [AudioStreamPacketDescription]) throws
                  -> Void) throws
    {
        let batch = 512, capacity = 2 << 20
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var next = range.lowerBound
        while next < range.upperBound {
            try Task.checkCancellation()
            var count = UInt32(min(Int64(batch), range.upperBound - next))
            var bytes = UInt32(capacity)
            var sizes = [AudioStreamPacketDescription](repeating: .init(), count: batch)
            let status = AudioFileReadPacketData(id, false, &bytes, &sizes, next, &count,
                                                 buffer.baseAddress)
            guard status == noErr || status == kAudioFileEndOfFileError, count > 0 else {
                throw SplitError.unreadable(name)
            }
            try body(UnsafeRawBufferPointer(rebasing: buffer[0 ..< Int(bytes)]),
                     Array(sizes[0 ..< Int(count)]))
            next += Int64(count)
        }
    }
}
