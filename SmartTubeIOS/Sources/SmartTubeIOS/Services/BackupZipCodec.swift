import Foundation

// Store-only ZIP writer/reader for TufeinTube backup archives (W12).
// Extracted from BackupService.swift to keep both files within the repo's
// SwiftLint file-length limit; see BackupService.swift for the v1 format.

// MARK: - Minimal ZIP writer/reader (store-only, CRC32)

/// Hand-rolled ZIP codec: store-only entries, local headers + central
/// directory + end record. Reading verifies the central directory, entry
/// CRC32s/sizes, and rejects compressed, duplicate or traversing entries.
enum BackupZipCodec {

    struct Entry: Equatable, Sendable {
        let name: String
        let data: Data
    }

    private static let localSignature: UInt32 = 0x0403_4B50
    private static let centralSignature: UInt32 = 0x0201_4B50
    private static let endSignature: UInt32 = 0x0605_4B50
    private static let versionNeeded: UInt16 = 20
    private static let utf8Flag: UInt16 = 0x0800

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = value & 1 != 0 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()

    static func write(entries: [Entry], modifiedAt: Date) throws -> Data {
        var seen = Set<String>()
        for entry in entries {
            try validateEntryName(entry.name)
            guard seen.insert(entry.name).inserted else {
                throw BackupError.duplicateEntry(entry.name)
            }
            guard entry.data.count <= Int(UInt32.max) else {
                throw BackupError.invalidZip("Entry \u{201C}\(entry.name)\u{201D} is too large.")
            }
        }
        guard entries.count <= Int(UInt16.max) else {
            throw BackupError.invalidZip("Too many entries in backup archive.")
        }
        let (time, date) = dosDateTime(modifiedAt)
        var bytes: [UInt8] = []
        var centrals: [[UInt8]] = []
        for entry in entries.sorted(by: { $0.name < $1.name }) {
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(bytes.count)
            let nameLength = UInt16(nameBytes.count)
            let local = ZipBytes()
            local.u32(localSignature).u16(versionNeeded).u16(utf8Flag).u16(0).u16(time).u16(date)
                .u32(crc).u32(size).u32(size).u16(nameLength).u16(0)
            bytes += local.bytes + nameBytes + entry.data
            let central = ZipBytes()
            central.u32(centralSignature).u16(versionNeeded).u16(versionNeeded).u16(utf8Flag)
                .u16(0).u16(time).u16(date).u32(crc).u32(size).u32(size).u16(nameLength)
                .u16(0).u16(0).u16(0).u16(0).u32(0).u32(offset)
            centrals.append(central.bytes + nameBytes)
        }
        let centralOffset = UInt32(bytes.count)
        for record in centrals { bytes += record }
        let end = ZipBytes()
        end.u32(endSignature).u16(0).u16(0).u16(UInt16(centrals.count)).u16(UInt16(centrals.count))
            .u32(UInt32(bytes.count) - centralOffset).u32(centralOffset).u16(0)
        bytes += end.bytes
        return Data(bytes)
    }

    static func read(_ data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw BackupError.invalidZip("The file is too small to be a zip archive.")
        }
        let eocd = try findEndRecord(in: bytes)
        guard try u16(in: bytes, at: eocd + 4) == 0, try u16(in: bytes, at: eocd + 6) == 0 else {
            throw BackupError.invalidZip("Multi-disk zip archives are not supported.")
        }
        let total = Int(try u16(in: bytes, at: eocd + 10))
        let centralSize = Int(try u32(in: bytes, at: eocd + 12))
        let centralOffset = Int(try u32(in: bytes, at: eocd + 16))
        guard centralOffset + centralSize <= eocd else {
            throw BackupError.invalidZip("Central directory extends past the archive end.")
        }
        var entries: [Entry] = []
        var seen = Set<String>()
        var cursor = centralOffset
        for _ in 0..<total {
            let parsed = try readCentralEntry(in: bytes, at: cursor, seen: &seen)
            entries.append(parsed.entry)
            cursor = parsed.nextOffset
        }
        guard cursor == centralOffset + centralSize else {
            throw BackupError.invalidZip("Central directory size does not match its contents.")
        }
        return entries
    }

    private static func readCentralEntry(
        in bytes: [UInt8], at offset: Int, seen: inout Set<String>
    ) throws -> (entry: Entry, nextOffset: Int) {
        guard try u32(in: bytes, at: offset) == centralSignature else {
            throw BackupError.invalidZip("Central directory is corrupted.")
        }
        let name = try readName(in: bytes, at: offset, nameLengthAt: 28, dataStartAt: 46)
        try validateEntryName(name)
        guard seen.insert(name).inserted else { throw BackupError.duplicateEntry(name) }
        guard try u16(in: bytes, at: offset + 10) == 0 else {
            throw BackupError.unsupportedCompression(name)
        }
        let compressedSize = Int(try u32(in: bytes, at: offset + 20))
        let uncompressedSize = Int(try u32(in: bytes, at: offset + 24))
        let nextOffset =
            offset + 46 + Int(try u16(in: bytes, at: offset + 28))
            + Int(try u16(in: bytes, at: offset + 30)) + Int(try u16(in: bytes, at: offset + 32))
        let payload = try readLocalPayload(
            in: bytes, at: Int(try u32(in: bytes, at: offset + 42)), expectedName: name,
            compressedSize: compressedSize, uncompressedSize: uncompressedSize)
        guard crc32(Data(payload)) == (try u32(in: bytes, at: offset + 16)) else {
            throw BackupError.crcMismatch(name)
        }
        return (Entry(name: name, data: Data(payload)), nextOffset)
    }

    private static func readLocalPayload(
        in bytes: [UInt8], at offset: Int, expectedName: String, compressedSize: Int,
        uncompressedSize: Int
    ) throws -> [UInt8] {
        guard compressedSize == uncompressedSize else {
            throw BackupError.invalidZip("Entry \u{201C}\(expectedName)\u{201D} has inconsistent stored sizes.")
        }
        guard try u32(in: bytes, at: offset) == localSignature else {
            throw BackupError.invalidZip("Local file header for \u{201C}\(expectedName)\u{201D} is corrupted.")
        }
        guard try readName(in: bytes, at: offset, nameLengthAt: 26, dataStartAt: 30) == expectedName else {
            throw BackupError.invalidZip("Local and central names differ for \u{201C}\(expectedName)\u{201D}.")
        }
        let start = offset + 30 + Int(try u16(in: bytes, at: offset + 26)) + Int(try u16(in: bytes, at: offset + 28))
        guard start >= 0, start + compressedSize <= bytes.count else {
            throw BackupError.invalidZip("Entry \u{201C}\(expectedName)\u{201D} extends past the archive end.")
        }
        return Array(bytes[start..<(start + compressedSize)])
    }

    private static func readName(
        in bytes: [UInt8], at offset: Int, nameLengthAt: Int, dataStartAt: Int
    ) throws -> String {
        let length = Int(try u16(in: bytes, at: offset + nameLengthAt))
        let start = offset + dataStartAt
        guard start >= 0, start + length <= bytes.count,
            let name = String(bytes: bytes[start..<(start + length)], encoding: .utf8)
        else { throw BackupError.invalidZip("An entry name is corrupted.") }
        return name
    }

    private static func findEndRecord(in bytes: [UInt8]) throws -> Int {
        var offset = bytes.count - 22
        let floor = max(0, bytes.count - 22 - 65_535)
        while offset >= floor {
            if u32OrNil(in: bytes, at: offset) == endSignature,
                let comment = u16OrNil(in: bytes, at: offset + 20),
                offset + 22 + Int(comment) == bytes.count
            {
                return offset
            }
            offset -= 1
        }
        throw BackupError.invalidZip("No end-of-central-directory record was found.")
    }

    private static func validateEntryName(_ name: String) throws {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
            name != ".", name != "..", name.utf8.count <= Int(UInt16.max)
        else {
            throw BackupError.invalidZip("Entry name \u{201C}\(name)\u{201D} is not a plain file name.")
        }
    }

    private static func u16(in bytes: [UInt8], at offset: Int) throws -> UInt16 {
        guard let value = u16OrNil(in: bytes, at: offset) else {
            throw BackupError.invalidZip("Archive is truncated.")
        }
        return value
    }

    private static func u16OrNil(in bytes: [UInt8], at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func u32(in bytes: [UInt8], at offset: Int) throws -> UInt32 {
        guard let value = u32OrNil(in: bytes, at: offset) else {
            throw BackupError.invalidZip("Archive is truncated.")
        }
        return value
    }

    private static func u32OrNil(in bytes: [UInt8], at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = min(2107, max(1980, components.year ?? 1980))
        let dosDate = UInt16(
            (year - 1980) << 9 | min(12, max(1, components.month ?? 1)) << 5 | min(31, max(1, components.day ?? 1)))
        let dosTime = UInt16(
            min(23, max(0, components.hour ?? 0)) << 11 | min(59, max(0, components.minute ?? 0)) << 5
                | min(29, max(0, (components.second ?? 0) / 2)))
        return (dosTime, dosDate)
    }

    private final class ZipBytes {
        private(set) var bytes: [UInt8] = []

        @discardableResult
        func u16(_ value: UInt16) -> Self {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8(value >> 8))
            return self
        }

        @discardableResult
        func u32(_ value: UInt32) -> Self {
            u16(UInt16(value & 0xFFFF)).u16(UInt16(value >> 16))
            return self
        }
    }
}
