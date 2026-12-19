import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - BackupZipCodec tests (W12 backup-restore)

private let zipNow = Date(timeIntervalSince1970: 1_700_000_100)

private func expectInvalidZip(_ data: Data) {
    var isInvalidZip = false
    do {
        _ = try BackupZipCodec.read(data)
    } catch BackupError.invalidZip(_) {
        isInvalidZip = true
    } catch {}
    #expect(isInvalidZip)
}

private func firstIndex(of needle: [UInt8], in bytes: [UInt8]) -> Int? {
    guard needle.count <= bytes.count else { return nil }
    for start in 0...(bytes.count - needle.count)
    where Array(bytes[start..<(start + needle.count)]) == needle {
        return start
    }
    return nil
}

@Suite("BackupZipCodec CRC32 (W12)")
struct BackupZipCodecCRC32Tests {

    @Test("CRC32 matches published check values")
    func crc32Vectors() {
        #expect(BackupZipCodec.crc32(Data()) == 0)
        #expect(BackupZipCodec.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(
            BackupZipCodec.crc32(Data("The quick brown fox jumps over the lazy dog".utf8))
                == 0x414F_A339)
    }
}

@Suite("BackupZipCodec round-trip (W12)")
struct BackupZipCodecRoundTripTests {

    @Test("Entries round-trip byte-identical regardless of input order")
    func roundTrip() throws {
        let binary = Data((0...255).map { UInt8($0) })
        let entries = [
            BackupZipCodec.Entry(name: "z-last.json", data: Data("unicode Café 🎬".utf8)),
            BackupZipCodec.Entry(name: "a-first.bin", data: binary),
            BackupZipCodec.Entry(name: "m-empty", data: Data()),
            BackupZipCodec.Entry(name: "m-large", data: Data(repeating: 0xAB, count: 100_000)),
        ]
        let written = try BackupZipCodec.write(entries: entries, modifiedAt: zipNow)
        let readBack = try BackupZipCodec.read(written)

        #expect(readBack.map(\.name) == ["a-first.bin", "m-empty", "m-large", "z-last.json"])
        let byName = Dictionary(uniqueKeysWithValues: readBack.map { ($0.name, $0.data) })
        #expect(byName["a-first.bin"] == binary)
        #expect(byName["z-last.json"] == Data("unicode Café 🎬".utf8))
        #expect(byName["m-empty"] == Data())
        #expect(byName["m-large"] == Data(repeating: 0xAB, count: 100_000))
    }

    @Test("Writing is deterministic: same input order and date give identical bytes")
    func deterministic() throws {
        let entries = [
            BackupZipCodec.Entry(name: "b", data: Data("two".utf8)),
            BackupZipCodec.Entry(name: "a", data: Data("one".utf8)),
        ]
        let first = try BackupZipCodec.write(entries: entries, modifiedAt: zipNow)
        let second = try BackupZipCodec.write(
            entries: Array(entries.reversed()), modifiedAt: zipNow)
        #expect(first == second)
    }

    @Test("Empty archive is a valid zip with only an end record")
    func emptyArchive() throws {
        let written = try BackupZipCodec.write(entries: [], modifiedAt: zipNow)
        #expect(try BackupZipCodec.read(written).isEmpty)
        #expect(written.count == 22)
    }

    @Test("Layout pins: local headers are store-only and the central directory agrees")
    func layoutPins() throws {
        let data = try BackupZipCodec.write(
            entries: [
                BackupZipCodec.Entry(name: "b.txt", data: Data("hi".utf8)),
                BackupZipCodec.Entry(name: "a.txt", data: Data()),
            ],
            modifiedAt: zipNow)
        let bytes = [UInt8](data)

        // First local header (entries are sorted, so a.txt comes first).
        #expect(Array(bytes[0..<4]) == [0x50, 0x4B, 0x03, 0x04])
        #expect(Array(bytes[8..<10]) == [0, 0])  // compression method = store
        #expect(Array(bytes[30..<35]) == Array("a.txt".utf8))
        // Central directory signature present.
        #expect(firstIndex(of: [0x50, 0x4B, 0x01, 0x02], in: bytes) != nil)
        // End of central directory: 2 entries at +10 from the record start.
        let eocd = bytes.count - 22
        #expect(Array(bytes[eocd..<(eocd + 4)]) == [0x50, 0x4B, 0x05, 0x06])
        #expect(UInt16(bytes[eocd + 10]) | UInt16(bytes[eocd + 11]) << 8 == 2)
    }

    @Test("Writer rejects duplicate and path-traversing entry names")
    func writerRejectsBadNames() {
        #expect(throws: BackupError.duplicateEntry("a.json")) {
            _ = try BackupZipCodec.write(
                entries: [
                    BackupZipCodec.Entry(name: "a.json", data: Data()),
                    BackupZipCodec.Entry(name: "a.json", data: Data("x".utf8)),
                ],
                modifiedAt: zipNow)
        }
        for badName in ["../evil.json", "sub/dir.json", ""] {
            var isInvalid = false
            do {
                _ = try BackupZipCodec.write(
                    entries: [BackupZipCodec.Entry(name: badName, data: Data())],
                    modifiedAt: zipNow)
            } catch BackupError.invalidZip(_) {
                isInvalid = true
            } catch {}
            #expect(isInvalid, "name \(badName) must be rejected")
        }
    }
}

@Suite("BackupZipCodec invalid inputs (W12)")
struct BackupZipCodecInvalidTests {

    @Test("Garbage and truncated archives are rejected")
    func garbageAndTruncated() throws {
        expectInvalidZip(Data("this is not a zip archive at all".utf8))
        expectInvalidZip(Data())

        let written = try BackupZipCodec.write(
            entries: [BackupZipCodec.Entry(name: "a.json", data: Data("payload".utf8))],
            modifiedAt: zipNow)
        expectInvalidZip(Data(written.dropLast(8)))
        expectInvalidZip(Data(written.prefix(10)))
    }

    @Test("A flipped payload byte fails the CRC check")
    func crcMismatch() throws {
        var bytes = [UInt8](
            try BackupZipCodec.write(
                entries: [BackupZipCodec.Entry(name: "a.json", data: Data("payload-data".utf8))],
                modifiedAt: zipNow))
        bytes[30 + 6 + 2] ^= 0xFF  // inside the first entry's payload

        var caught: BackupError?
        do {
            _ = try BackupZipCodec.read(Data(bytes))
        } catch let error as BackupError {
            caught = error
        }
        #expect(caught == .crcMismatch("a.json"))
    }

    @Test("Compressed (non-store) entries are rejected")
    func unsupportedCompression() throws {
        var bytes = [UInt8](
            try BackupZipCodec.write(
                entries: [
                    BackupZipCodec.Entry(name: "a.json", data: Data("payload-data".utf8)),
                    BackupZipCodec.Entry(name: "b.json", data: Data("more".utf8)),
                ],
                modifiedAt: zipNow))
        // Local header method (offset 8) and first central record method (+10).
        bytes[8] = 8
        if let central = firstIndex(of: [0x50, 0x4B, 0x01, 0x02], in: bytes) {
            bytes[central + 10] = 8
        }

        var caughtURL = false
        do {
            _ = try BackupZipCodec.read(Data(bytes))
        } catch BackupError.unsupportedCompression(_) {
            caughtURL = true
        } catch {}
        #expect(caughtURL)
    }
}
