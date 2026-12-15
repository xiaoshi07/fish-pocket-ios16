import Foundation
import zlib

/// One small file added to a ZIP that is already written, in place: it goes where the central
/// directory was, and the directory, one entry longer, follows it. Stored, not compressed, with a
/// UTF-8 name. Plain Foundation, so `scripts/test-swift-units.sh` checks it on the Mac.
enum ZipAppend {
    /// False, leaving the file as it was, when it is not a ZIP this can add to: ZIP64 (fields at
    /// their maximum), split over disks, something between the directory and its end, or no ZIP.
    @discardableResult
    static func add(_ name: String, contents: Data, to url: URL, date: Date = Date()) -> Bool {
        guard let handle = try? FileHandle(forUpdating: url) else { return false }
        defer { try? handle.close() }
        do {
            guard let end = try End(reading: handle) else { return false }
            try handle.seek(toOffset: UInt64(end.directoryOffset))
            guard let directory = try handle.read(upToCount: Int(end.directorySize)),
                  directory.count == Int(end.directorySize) else { return false }

            let name = Data(name.utf8)
            let crc = contents.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }
            let (time, day) = dosTime(date)
            guard name.count < 0xFFFF, contents.count < 0xFFFF_FFFF else { return false }

            var local = Data()
            local.append32(0x0403_4B50)
            local.append16(20)                 // version needed: 2.0
            local.append16(0x0800)             // the name is UTF-8
            local.append16(0)                  // stored
            local.append16(time)
            local.append16(day)
            local.append32(crc)
            local.append32(UInt32(contents.count))
            local.append32(UInt32(contents.count))
            local.append16(UInt16(name.count))
            local.append16(0)                  // extra
            local.append(name)
            local.append(contents)

            var entry = Data()
            entry.append32(0x0201_4B50)
            entry.append16(0x0314)             // made by: Unix, 2.0 (so the mode below is read)
            entry.append16(20)
            entry.append16(0x0800)
            entry.append16(0)
            entry.append16(time)
            entry.append16(day)
            entry.append32(crc)
            entry.append32(UInt32(contents.count))
            entry.append32(UInt32(contents.count))
            entry.append16(UInt16(name.count))
            entry.append16(0)                  // extra
            entry.append16(0)                  // comment
            entry.append16(0)                  // disk
            entry.append16(0)                  // internal attributes
            entry.append32(0o100644 << 16)     // a plain file, rw-r--r--
            entry.append32(end.directoryOffset)
            entry.append(name)

            let offset = UInt64(end.directoryOffset) + UInt64(local.count)
            let size = UInt64(end.directorySize) + UInt64(entry.count)
            guard offset < 0xFFFF_FFFF, size < 0xFFFF_FFFF else { return false }
            var tail = Data()
            tail.append32(0x0605_4B50)
            tail.append16(0)
            tail.append16(0)
            tail.append16(end.entries + 1)
            tail.append16(end.entries + 1)
            tail.append32(UInt32(size))
            tail.append32(UInt32(offset))
            tail.append16(UInt16(end.comment.count))
            tail.append(end.comment)

            try handle.seek(toOffset: UInt64(end.directoryOffset))
            try handle.write(contentsOf: local + directory + entry + tail)
            try handle.truncate(atOffset: try handle.offset())
            return true
        } catch {
            return false
        }
    }

    /// The time and the day as a ZIP keeps them (MS-DOS), in the phone's time zone.
    private static func dosTime(_ date: Date) -> (UInt16, UInt16) {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let time = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
        let day = min(127, max(0, (parts.year ?? 1980) - 1980)) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
        return (UInt16(time), UInt16(day))
    }

    /// A ZIP's end of central directory record: where its directory is, and how many entries.
    private struct End {
        let entries: UInt16
        let directorySize: UInt32
        let directoryOffset: UInt32
        let comment: Data

        init?(reading handle: FileHandle) throws {
            let length = try handle.seekToEnd()
            let window = min(length, 22 + 0xFFFF)
            try handle.seek(toOffset: length - window)
            guard let tail = try handle.read(upToCount: Int(window)), tail.count >= 22 else { return nil }
            let bytes = [UInt8](tail)
            guard let start = stride(from: bytes.count - 22, through: 0, by: -1).first(where: {
                bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4B && bytes[$0 + 2] == 0x05 && bytes[$0 + 3] == 0x06
            }) else { return nil }
            func u16(_ at: Int) -> UInt16 { UInt16(bytes[start + at]) | UInt16(bytes[start + at + 1]) << 8 }
            func u32(_ at: Int) -> UInt32 { UInt32(u16(at)) | UInt32(u16(at + 2)) << 16 }
            let commentLength = Int(u16(20))
            guard u16(4) == 0, u16(6) == 0, u16(8) == u16(10), start + 22 + commentLength <= bytes.count else { return nil }
            entries = u16(10)
            directorySize = u32(12)
            directoryOffset = u32(16)
            comment = Data(bytes[(start + 22)..<(start + 22 + commentLength)])
            let at = length - window + UInt64(start)
            guard entries < 0xFFFE, directorySize != 0xFFFF_FFFF, directoryOffset != 0xFFFF_FFFF,
                  UInt64(directoryOffset) + UInt64(directorySize) == at else { return nil }
        }
    }
}

private extension Data {
    mutating func append16(_ value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
