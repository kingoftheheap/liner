import AudioToolbox
import Foundation

/// Writes MP3 packets after a Xing/Info header, which gives players the right length.
enum MP3Writer {
    static func write(_ part: SplitPart, sources: [SplitSource], to url: URL) throws {
        let name = url.lastPathComponent
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let out = try? FileHandle(forWritingTo: url)
        else { throw SplitError.writeFailed(name) }
        defer { try? out.close() }

        var header: [UInt8] = []
        var offsets: [Int] = [] // where each packet starts, after the header
        var bytesWritten = 0
        var sizes = Set<Int>()
        for piece in part.packets {
            try AudioFile(reading: sources[piece.source].url).read(piece.range) { bytes, packets in
                if header.isEmpty {
                    header = try emptyHeader(like: Array(bytes.prefix(4)), name: name)
                    try out.write(contentsOf: header)
                }
                for packet in packets {
                    offsets.append(bytesWritten)
                    bytesWritten += Int(packet.mDataByteSize)
                    sizes.insert(Int(packet.mDataByteSize))
                }
                try out.write(contentsOf: Data(bytes))
            }
        }
        guard !offsets.isEmpty else { throw SplitError.writeFailed(name) }

        // Constant bitrate frames differ by at most the one padding byte.
        let constant = (sizes.max() ?? 0) - (sizes.min() ?? 0) <= 1
        var info = Array((constant ? "Info" : "Xing").utf8) + bigEndian(7)
        info += bigEndian(UInt32(clamping: offsets.count))
        info += bigEndian(UInt32(clamping: bytesWritten + header.count))
        info += (0 ..< 100).map { percent in
            let offset = offsets[offsets.count * percent / 100]
            return UInt8(clamping: offset * 256 / max(1, bytesWritten))
        }
        let at = 4 + sideInfoSize(header)
        guard at + info.count <= header.count else { throw SplitError.writeFailed(name) }
        header.replaceSubrange(at ..< at + info.count, with: info)
        try out.seek(toOffset: 0)
        try out.write(contentsOf: header)
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }

    private static func isMPEG1(_ header: [UInt8]) -> Bool {
        header[1] >> 3 & 3 == 3
    }

    private static func sideInfoSize(_ header: [UInt8]) -> Int {
        let mono = header[3] >> 6 == 3
        return isMPEG1(header) ? (mono ? 17 : 32) : (mono ? 9 : 17)
    }

    /// A silent frame with the stream's own version, sample rate and channel mode.
    private static func emptyHeader(like first: [UInt8], name: String) throws -> [UInt8] {
        guard first.count == 4, first[0] == 0xFF, first[1] & 0xE0 == 0xE0 else {
            throw SplitError.unsupportedFormat(name)
        }
        let rates: [UInt8: [Int]] = [3: [44100, 48000, 32000], 2: [22050, 24000, 16000],
                                     0: [11025, 12000, 8000]]
        let rateIndex = Int(first[2] >> 2 & 3)
        guard let row = rates[first[1] >> 3 & 3], rateIndex < 3 else {
            throw SplitError.unsupportedFormat(name)
        }
        let mpeg1 = isMPEG1(first)
        // 128 kbit/s (MPEG-1) or 64 kbit/s (MPEG-2): room for the header at every sample rate.
        let size = mpeg1 ? 144 * 128_000 / row[rateIndex] : 72 * 64000 / row[rateIndex]
        var frame = [UInt8](repeating: 0, count: size)
        frame[0] = 0xFF
        frame[1] = first[1] | 1 // no checksum
        frame[2] = (mpeg1 ? 9 : 8) << 4 | (first[2] & 0x0C)
        frame[3] = first[3]
        return frame
    }
}
