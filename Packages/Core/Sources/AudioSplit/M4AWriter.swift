import AudioToolbox
import Foundation

/// Writes AAC packets into a new M4A/M4B file.
enum M4AWriter {
    static func write(_ part: SplitPart, sources: [SplitSource], to url: URL) throws {
        let name = url.lastPathComponent
        let out = try AudioFile(
            writingM4A: url,
            like: AudioFile(reading: sources[part.sourceIndex].url)
        )
        var position: Int64 = 0
        func copy(_ range: Range<Int64>, _ file: AudioFile) throws {
            try file.read(range) { bytes, sizes in
                var count = UInt32(sizes.count)
                guard let base = bytes.baseAddress,
                      AudioFileWritePackets(
                          out.id,
                          false,
                          UInt32(bytes.count),
                          sizes,
                          position,
                          &count,
                          base
                      ) == noErr, count == sizes.count
                else { throw SplitError.writeFailed(name) }
                position += Int64(count)
            }
        }
        // AAC needs the packet before the first one to decode it, so that packet is added
        // and marked as not for playing.
        var preroll: Int64 = 0
        for (index, piece) in part.packets.enumerated() {
            let file = try AudioFile(reading: sources[piece.source].url)
            if index == 0, piece.range.lowerBound > 0 {
                preroll = 1
                try copy(piece.range.lowerBound - 1 ..< piece.range.lowerBound, file)
            }
            try copy(piece.range, file)
        }
        let perPacket = Int64(sources[part.sourceIndex].framesPerPacket)
        var table = AudioFilePacketTableInfo(
            mNumberValidFrames: (position - preroll) * perPacket,
            mPrimingFrames: Int32(preroll * perPacket), mRemainderFrames: 0
        )
        guard AudioFileSetProperty(out.id, kAudioFilePropertyPacketTableInfo,
                                   UInt32(MemoryLayout.size(ofValue: table)), &table) == noErr,
            out.close()
        else { throw SplitError.writeFailed(name) }
    }
}
