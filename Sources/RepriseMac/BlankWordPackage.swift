import Foundation

/// Builds a minimal, deterministic WordprocessingML package using uncompressed ZIP entries.
enum BlankWordPackage {
    private static let parts: [(name: String, xml: String)] = [
        (
            "[Content_Types].xml",
            #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
                + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#
                + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
                + #"<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>"#
                + "</Types>"
        ),
        (
            "_rels/.rels",
            #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
                + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
                + #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>"#
                + "</Relationships>"
        ),
        (
            "word/document.xml",
            #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
                + #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
                + "<w:body><w:p/></w:body></w:document>"
        ),
    ]

    static func data() -> Data {
        var archive = Data()
        var directory = Data()

        for part in parts {
            let name = Data(part.name.utf8)
            let body = Data(part.xml.utf8)
            let offset = UInt32(archive.count)

            // Shared by the local and central headers. The date is fixed at 1980-01-01.
            var fields = Data()
            fields.append(integers: [20, 0, 0, 0, 0x0021] as [UInt16])
            fields.append(integers: [crc32(body), UInt32(body.count), UInt32(body.count)] as [UInt32])
            fields.append(integers: [UInt16(name.count), 0] as [UInt16])

            archive.append(integers: [0x0403_4B50] as [UInt32])
            archive.append(fields)
            archive.append(name)
            archive.append(body)

            directory.append(integers: [0x0201_4B50] as [UInt32])
            directory.append(integers: [20] as [UInt16])
            directory.append(fields)
            // Comment length, disk number and internal attributes.
            directory.append(integers: [0, 0, 0] as [UInt16])
            // External attributes and local header offset.
            directory.append(integers: [0, offset] as [UInt32])
            directory.append(name)
        }

        let start = UInt32(archive.count)
        let count = UInt16(parts.count)
        archive.append(directory)
        archive.append(integers: [0x0605_4B50] as [UInt32])
        archive.append(integers: [0, 0, count, count] as [UInt16])
        archive.append(integers: [UInt32(directory.count), start] as [UInt32])
        archive.append(integers: [0] as [UInt16])
        return archive
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(integers: [T]) {
        for integer in integers {
            let bytes = Swift.withUnsafeBytes(of: integer.littleEndian) { Array($0) }
            append(contentsOf: bytes)
        }
    }
}
