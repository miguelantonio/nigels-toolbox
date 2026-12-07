import Foundation
import Compression

/// Lightweight, 100% local, zero-dependency PKWARE ZIP 2.0 reader and writer.
/// Uses Apple's native `Compression` framework (`COMPRESSION_ZLIB`, which implements raw RFC 1951 DEFLATE)
/// and a fast lookup-table IEEE 802.3 CRC-32 calculator to read and write `.docx` (OOXML) and `.zip` archives on-device.
public enum MinimalZIPArchive {

    public struct Entry: Sendable {
        public let path: String
        public let data: Data
        public let preferStored: Bool

        public init(path: String, data: Data, preferStored: Bool = false) {
            self.path = path
            self.data = data
            self.preferStored = preferStored
        }
    }

    // MARK: - Reading Entries From Existing ZIP / DOCX Archives

    /// Extracts and decompresses a single file entry (such as `"word/document.xml"`) from a `.docx` or `.zip` buffer.
    public static func extractEntry(named targetPath: String, from archiveData: Data) -> Data? {
        guard archiveData.count >= 22 else { return nil }

        // Scan backward from end of file to locate End of Central Directory (EOCD) signature 0x06054b50
        let minSearchOffset = max(0, archiveData.count - 65_558)
        var eocdOffset: Int?
        var scan = archiveData.count - 22
        while scan >= minSearchOffset {
            if readUInt32LE(archiveData, at: scan) == 0x0605_4b50 {
                eocdOffset = scan
                break
            }
            scan -= 1
        }

        guard let eocd = eocdOffset, eocd + 22 <= archiveData.count else {
            return nil
        }

        let totalEntries = Int(readUInt16LE(archiveData, at: eocd + 10))
        let centralDirOffset = Int(readUInt32LE(archiveData, at: eocd + 16))
        guard centralDirOffset >= 0, centralDirOffset < archiveData.count else {
            return nil
        }

        var cursor = centralDirOffset
        let normalizedTarget = targetPath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        for _ in 0..<totalEntries {
            guard cursor + 46 <= archiveData.count,
                  readUInt32LE(archiveData, at: cursor) == 0x0201_4b50 else {
                break
            }

            let compressionMethod = readUInt16LE(archiveData, at: cursor + 10)
            let compressedSize = Int(readUInt32LE(archiveData, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(archiveData, at: cursor + 24))
            let nameLength = Int(readUInt16LE(archiveData, at: cursor + 28))
            let extraLength = Int(readUInt16LE(archiveData, at: cursor + 30))
            let commentLength = Int(readUInt16LE(archiveData, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(archiveData, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= archiveData.count else { break }

            let entryName = String(decoding: archiveData[nameStart..<nameEnd], as: UTF8.self)
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            cursor = nameEnd + extraLength + commentLength

            guard entryName.caseInsensitiveCompare(normalizedTarget) == .orderedSame else { continue }

            // Jump to Local File Header (0x04034b50) to find exact payload start
            guard localHeaderOffset + 30 <= archiveData.count,
                  readUInt32LE(archiveData, at: localHeaderOffset) == 0x0403_4b50 else {
                return nil
            }
            let localNameLen = Int(readUInt16LE(archiveData, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(archiveData, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= archiveData.count else {
                return nil
            }

            let slice = archiveData.subdata(in: payloadStart..<payloadEnd)
            switch compressionMethod {
            case 0:
                return slice
            case 8:
                return inflateRawDeflate(slice, expectedUncompressedSize: uncompressedSize)
            default:
                return nil
            }
        }

        return nil
    }

    // MARK: - Creating Valid ZIP / DOCX Archives

    /// Builds a standards-compliant PKWARE ZIP 2.0 archive in memory (or ready to write atomically to disk).
    public static func createArchive(entries: [Entry]) -> Data {
        struct CentralRecord {
            let pathBytes: [UInt8]
            let method: UInt16
            let crc: UInt32
            let compressedSize: UInt32
            let uncompressedSize: UInt32
            let localHeaderOffset: UInt32
        }

        var output = Data()
        var centralRecords: [CentralRecord] = []
        centralRecords.reserveCapacity(entries.count)

        let (dosTime, dosDate) = currentDOSTimestamp()

        for entry in entries {
            let cleanPath = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let pathBytes = Array(cleanPath.utf8)
            let rawData = entry.data
            let crc = crc32IEEE(rawData)
            let uncompressedSize = UInt32(clamping: rawData.count)

            let payload: Data
            let method: UInt16
            if !entry.preferStored,
               rawData.count > 48,
               let deflated = deflateRaw(rawData),
               deflated.count < rawData.count {
                payload = deflated
                method = 8 // Deflate (RFC 1951)
            } else {
                payload = rawData
                method = 0 // Stored
            }

            let compressedSize = UInt32(clamping: payload.count)
            let localOffset = UInt32(clamping: output.count)

            // Local File Header (30 bytes + filename)
            appendUInt32LE(&output, 0x0403_4b50)
            appendUInt16LE(&output, 20)          // Version needed: 2.0
            appendUInt16LE(&output, 0x0800)      // Bit 11: UTF-8 filename
            appendUInt16LE(&output, method)
            appendUInt16LE(&output, dosTime)
            appendUInt16LE(&output, dosDate)
            appendUInt32LE(&output, crc)
            appendUInt32LE(&output, compressedSize)
            appendUInt32LE(&output, uncompressedSize)
            appendUInt16LE(&output, UInt16(pathBytes.count))
            appendUInt16LE(&output, 0)           // Extra field length
            output.append(contentsOf: pathBytes)
            output.append(payload)

            centralRecords.append(
                CentralRecord(
                    pathBytes: pathBytes,
                    method: method,
                    crc: crc,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localOffset
                )
            )
        }

        let centralDirectoryStart = UInt32(clamping: output.count)

        for record in centralRecords {
            appendUInt32LE(&output, 0x0201_4b50) // Central Directory File Header signature
            appendUInt16LE(&output, 20)          // Version made by
            appendUInt16LE(&output, 20)          // Version needed
            appendUInt16LE(&output, 0x0800)      // UTF-8 bit
            appendUInt16LE(&output, record.method)
            appendUInt16LE(&output, dosTime)
            appendUInt16LE(&output, dosDate)
            appendUInt32LE(&output, record.crc)
            appendUInt32LE(&output, record.compressedSize)
            appendUInt32LE(&output, record.uncompressedSize)
            appendUInt16LE(&output, UInt16(record.pathBytes.count))
            appendUInt16LE(&output, 0)           // Extra length
            appendUInt16LE(&output, 0)           // Comment length
            appendUInt16LE(&output, 0)           // Disk number start
            appendUInt16LE(&output, 0)           // Internal file attributes
            appendUInt32LE(&output, 0)           // External file attributes
            appendUInt32LE(&output, record.localHeaderOffset)
            output.append(contentsOf: record.pathBytes)
        }

        let centralDirectorySize = UInt32(clamping: output.count) - centralDirectoryStart
        let entryCount16 = UInt16(clamping: centralRecords.count)

        // End of Central Directory Record (22 bytes)
        appendUInt32LE(&output, 0x0605_4b50)
        appendUInt16LE(&output, 0)               // Disk number
        appendUInt16LE(&output, 0)               // Central dir start disk
        appendUInt16LE(&output, entryCount16)
        appendUInt16LE(&output, entryCount16)
        appendUInt32LE(&output, centralDirectorySize)
        appendUInt32LE(&output, centralDirectoryStart)
        appendUInt16LE(&output, 0)               // Archive comment length

        return output
    }

    // MARK: - Raw RFC 1951 DEFLATE via Apple Compression Framework

    private static func deflateRaw(_ uncompressed: Data) -> Data? {
        guard !uncompressed.isEmpty else { return Data() }
        let dstCapacity = uncompressed.count + 512
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCapacity)
        defer { dstBuffer.deallocate() }

        let written: Int = uncompressed.withUnsafeBytes { srcRaw in
            guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(
                dstBuffer,
                dstCapacity,
                srcBase,
                uncompressed.count,
                nil,
                COMPRESSION_ZLIB
            )
        }

        guard written > 0 else { return nil }
        return Data(bytes: dstBuffer, count: written)
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedUncompressedSize: Int) -> Data? {
        if expectedUncompressedSize == 0 && compressed.isEmpty {
            return Data()
        }

        var capacity = max(expectedUncompressedSize + 256, compressed.count * 4, 4_096)
        let maxAllowedCapacity = 256 * 1_024 * 1_024 // 256 MB safety ceiling

        while capacity <= maxAllowedCapacity {
            let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
            let decodedBytes: Int = compressed.withUnsafeBytes { srcRaw in
                guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBuffer,
                    capacity,
                    srcBase,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }

            if decodedBytes > 0 && decodedBytes < capacity {
                let result = Data(bytes: dstBuffer, count: decodedBytes)
                dstBuffer.deallocate()
                return result
            }
            dstBuffer.deallocate()

            if decodedBytes == 0 {
                return nil
            }
            capacity *= 2
        }

        return nil
    }

    // MARK: - IEEE 802.3 CRC-32 & Binary Helpers

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB8_8320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    public static func crc32IEEE(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { rawBuffer in
            for byte in rawBuffer {
                let index = Int((crc ^ UInt32(byte)) & 0xFF)
                crc = crcTable[index] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1]) << 8
        return b0 | b1
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func currentDOSTimestamp() -> (time: UInt16, date: UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let year = max(0, min(127, (comps.year ?? 2026) - 1980))
        let month = max(1, min(12, comps.month ?? 1))
        let day = max(1, min(31, comps.day ?? 1))
        let hour = max(0, min(23, comps.hour ?? 0))
        let minute = max(0, min(59, comps.minute ?? 0))
        let second = max(0, min(59, comps.second ?? 0)) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}
