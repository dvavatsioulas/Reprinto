// Reads CUPS job control files (/var/spool/cups/cNNNNN).
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import Foundation

/// A CUPS control file is one binary IPP message (RFC 8010) that holds the job's attributes:
/// its name, owner, printer, times and page counts. Only the first value of each attribute is kept.
struct ControlFile {
    private(set) var strings: [String: String] = [:]
    private(set) var integers: [String: Int] = [:]

    init?(data: Data) {
        let bytes = [UInt8](data)
        var index = 8 // version (2), operation or status (2), request id (4)
        guard bytes.count > index else { return nil }

        func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, index + count <= bytes.count else { return nil }
            defer { index += count }
            return bytes[index..<index + count]
        }
        func length() -> Int? { take(2).map { Int($0.first!) << 8 | Int($0.last!) } }

        var name = ""
        while let tag = take(1)?.first {
            if tag == 0x03 { break } // end of attributes
            if tag < 0x10 { continue } // a new attribute group
            guard let nameLength = length(), let nameBytes = take(nameLength),
                  let valueLength = length(), let value = take(valueLength) else { return nil }
            // A name of length 0 is an extra value of the last attribute, or part of a collection.
            guard nameLength > 0 else { continue }
            name = String(decoding: nameBytes, as: UTF8.self)
            switch tag {
            case 0x21, 0x23: // integer, enum
                guard value.count == 4 else { break }
                integers[name] = Int(Int32(bitPattern: value.reduce(0) { $0 << 8 | UInt32($1) }))
            case 0x35, 0x36: // text or name with language: language, then text, each with a length
                let raw = Array(value)
                guard raw.count >= 2 else { break }
                let languageEnd = 2 + (Int(raw[0]) << 8 | Int(raw[1]))
                guard raw.count >= languageEnd + 2 else { break }
                let text = raw[(languageEnd + 2)...]
                strings[name] = String(decoding: text, as: UTF8.self)
            case 0x41...0x49: // text, name, keyword, uri, charset, language, mime type
                strings[name] = String(decoding: value, as: UTF8.self)
            default:
                break
            }
        }
        guard !strings.isEmpty || !integers.isEmpty else { return nil }
    }
}
