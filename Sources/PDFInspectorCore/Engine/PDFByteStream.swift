// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import zlib

public enum FlateError: Error {
    case decompressionFailed
    case compressionFailed
}

/// Pure-Swift zlib stream wrapper (`FlateDecode` / `FlateEncode`) plus PNG/TIFF predictor reversal.
public enum Flate {
    public static func decode(_ input: [UInt8]) throws -> [UInt8] {
        if input.isEmpty { return [] }
        var stream = z_stream()
        let initStatus = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { throw FlateError.decompressionFailed }
        defer { inflateEnd(&stream) }

        var output = [UInt8]()
        output.reserveCapacity(max(256, input.count * 3))
        let chunkSize = 16_384
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(input.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBytes { outBuf in
                    stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: chunk[0..<produced])
                }
                if status == Z_STREAM_END {
                    break
                }
                if status != Z_OK {
                    if status == Z_BUF_ERROR && stream.avail_in == 0 {
                        break
                    }
                    throw FlateError.decompressionFailed
                }
                if stream.avail_in == 0 && produced == 0 {
                    break
                }
            }
        }
        return output
    }

    public static func encode(_ input: [UInt8]) throws -> [UInt8] {
        var stream = z_stream()
        let initStatus = deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { throw FlateError.compressionFailed }
        defer { deflateEnd(&stream) }

        let bound = Int(deflateBound(&stream, uLong(input.count))) + 64
        let capacity = max(bound, 64)
        var output = [UInt8](repeating: 0, count: capacity)
        let inputCount = input.count

        var destLen = 0
        var failed = false
        input.withUnsafeBytes { rawBuf in
            output.withUnsafeMutableBytes { outBuf in
                if let srcBase = rawBuf.bindMemory(to: Bytef.self).baseAddress {
                    stream.next_in = UnsafeMutablePointer(mutating: srcBase)
                    stream.avail_in = uInt(inputCount)
                } else {
                    stream.next_in = nil
                    stream.avail_in = 0
                }
                stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(capacity)
                let status = deflate(&stream, Z_FINISH)
                if status == Z_STREAM_END {
                    destLen = Int(stream.total_out)
                } else {
                    failed = true
                }
            }
        }
        if failed {
            throw FlateError.compressionFailed
        }
        return Array(output[0..<destLen])
    }

    /// Reverses TIFF/PNG row predictors (Predictor 2 or 10..15) for cross-reference and image streams.
    public static func undoPredictor(
        _ data: [UInt8],
        predictor: Int,
        columns: Int,
        colors: Int = 1,
        bitsPerComponent: Int = 8
    ) -> [UInt8] {
        if predictor <= 1 || columns <= 0 || colors <= 0 || bitsPerComponent <= 0 {
            return data
        }
        let bytesPerPixel = max(1, (colors * bitsPerComponent + 7) / 8)
        let rowBytes = max(1, (columns * colors * bitsPerComponent + 7) / 8)

        if predictor == 2 {
            var out = data
            var pos = 0
            while pos + rowBytes <= out.count {
                for i in bytesPerPixel..<rowBytes {
                    out[pos + i] = UInt8((Int(out[pos + i]) + Int(out[pos + i - bytesPerPixel])) & 0xFF)
                }
                pos += rowBytes
            }
            return out
        }

        if predictor >= 10 && predictor <= 15 {
            let stride = rowBytes + 1
            var out = [UInt8]()
            out.reserveCapacity(data.count)
            var prevRow = [UInt8](repeating: 0, count: rowBytes)
            var curRow = [UInt8](repeating: 0, count: rowBytes)
            var pos = 0
            while pos + stride <= data.count {
                let filterType = data[pos]
                pos += 1
                for i in 0..<rowBytes {
                    let raw = Int(data[pos + i])
                    let left = i >= bytesPerPixel ? Int(curRow[i - bytesPerPixel]) : 0
                    let up = Int(prevRow[i])
                    let upLeft = i >= bytesPerPixel ? Int(prevRow[i - bytesPerPixel]) : 0
                    let value: Int
                    switch filterType {
                    case 0: value = raw
                    case 1: value = raw + left
                    case 2: value = raw + up
                    case 3: value = raw + ((left + up) >> 1)
                    case 4:
                        let p = left + up - upLeft
                        let pa = abs(p - left)
                        let pb = abs(p - up)
                        let pc = abs(p - upLeft)
                        let pr = (pa <= pb && pa <= pc) ? left : (pb <= pc ? up : upLeft)
                        value = raw + pr
                    default: value = raw
                    }
                    curRow[i] = UInt8(value & 0xFF)
                }
                out.append(contentsOf: curRow)
                swap(&prevRow, &curRow)
                pos += rowBytes
            }
            return out
        }
        return data
    }

    /// Decodes ASCIIHexDecode streams (ending at `>`).
    public static func decodeASCIIHex(_ input: [UInt8]) -> [UInt8] {
        var hex: [UInt8] = []
        for b in input {
            if b == 0x3E { break } // '>'
            if (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66) {
                hex.append(b)
            }
        }
        if hex.count % 2 == 1 { hex.append(0x30) }
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var i = 0
        while i + 1 < hex.count {
            let hi = nibble(hex[i])
            let lo = nibble(hex[i + 1])
            out.append((hi << 4) | lo)
            i += 2
        }
        return out
    }

    /// Decodes ASCII85Decode streams (`~>` terminated).
    public static func decodeASCII85(_ input: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var group: [UInt32] = []
        var i = 0
        while i < input.count {
            let b = input[i]
            i += 1
            if b == 0x7E { break } // '~'
            if b <= 0x20 { continue }
            if b == 0x7A && group.isEmpty { // 'z'
                out.append(contentsOf: [0, 0, 0, 0])
                continue
            }
            guard b >= 0x21 && b <= 0x75 else { continue }
            group.append(UInt32(b - 0x21))
            if group.count == 5 {
                var val: UInt32 = 0
                for digit in group { val = val * 85 + digit }
                out.append(UInt8((val >> 24) & 0xFF))
                out.append(UInt8((val >> 16) & 0xFF))
                out.append(UInt8((val >> 8) & 0xFF))
                out.append(UInt8(val & 0xFF))
                group.removeAll(keepingCapacity: true)
            }
        }
        if group.count > 1 {
            let orig = group.count
            while group.count < 5 { group.append(84) }
            var val: UInt32 = 0
            for digit in group { val = val * 85 + digit }
            let bytes = [
                UInt8((val >> 24) & 0xFF),
                UInt8((val >> 16) & 0xFF),
                UInt8((val >> 8) & 0xFF),
                UInt8(val & 0xFF),
            ]
            out.append(contentsOf: bytes.prefix(orig - 1))
        }
        return out
    }

    private static func nibble(_ b: UInt8) -> UInt8 {
        if b >= 0x30 && b <= 0x39 { return b - 0x30 }
        if b >= 0x41 && b <= 0x46 { return b - 0x41 + 10 }
        return b - 0x61 + 10
    }
}

/// Builds minimal, valid single-page PDF byte documents for tests and the built-in sample generator.
public struct PDFBuilder {
    public struct PageSpec {
        public var width: Float
        public var height: Float
        public var content: String
        public var extraObjects: [(id: Int, body: String)]
        public var resources: String

        public init(
            width: Float = 612,
            height: Float = 792,
            content: String,
            extraObjects: [(id: Int, body: String)] = [],
            resources: String = "<< /Font << /F1 5 0 R >> >>"
        ) {
            self.width = width
            self.height = height
            self.content = content
            self.extraObjects = extraObjects
            self.resources = resources
        }
    }

    public static func buildSinglePage(
        content: String,
        resources: String = "<< /Font << /F1 5 0 R >> >>",
        mediaBox: (Float, Float, Float, Float) = (612, 792, 0, 0),
        extraObjects: [(id: Int, body: String)] = []
    ) -> Data {
        let contentBytes = Array(content.utf8)
        let width = mediaBox.0
        let height = mediaBox.1
        let minX = mediaBox.2
        let minY = mediaBox.3

        var objects: [(Int, String)] = [
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            (3, "<< /Type /Page /Parent 2 0 R /MediaBox [\(Int(minX)) \(Int(minY)) \(Int(width)) \(Int(height))] /Resources \(resources) /Contents 4 0 R >>"),
            (4, "<< /Length \(contentBytes.count) >>\nstream\n\(content)endstream"),
            (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
        ]
        for extra in extraObjects where !objects.contains(where: { $0.0 == extra.id }) {
            objects.append((extra.id, extra.body))
        }
        objects.sort { $0.0 < $1.0 }

        let maxId = objects.map(\.0).max() ?? 5
        var data = Data("%PDF-1.4\n".utf8)
        var offsets = [Int](repeating: 0, count: maxId + 1)
        for (id, body) in objects {
            offsets[id] = data.count
            data.append(contentsOf: "\(id) 0 obj\n\(body)\nendobj\n".utf8)
        }
        let xrefOffset = data.count
        data.append(contentsOf: "xref\n0 \(maxId + 1)\n".utf8)
        data.append(contentsOf: "0000000000 65535 f \n".utf8)
        for id in 1...maxId {
            if offsets[id] > 0 {
                data.append(contentsOf: String(format: "%010d 00000 n \n", offsets[id]).utf8)
            } else {
                data.append(contentsOf: "0000000000 65535 f \n".utf8)
            }
        }
        data.append(contentsOf: "trailer\n<< /Size \(maxId + 1) /Root 1 0 R >>\n".utf8)
        data.append(contentsOf: "startxref\n\(xrefOffset)\n%%EOF".utf8)
        return data
    }

    /// Builds a rich multi-page worked sample PDF for interactive inspection and UI tests.
    public static func buildRichSamplePDF() -> Data {
        let page1Content = """
        % Page 1: Header, cards, text, vector shapes
        0.96 0.97 0.98 rg
        36 36 540 720 re
        f
        0.00 0.42 0.36 rg
        48 692 516 52 re
        f
        BT
        /F1 22 Tf
        1 1 1 rg
        64 710 Td
        (PDF Inspector Sample Document) Tj
        ET
        BT
        /F1 12 Tf
        0.15 0.16 0.20 rg
        64 664 Td
        (Inspect elements, edit geometry, recolor fills, retype text, or delete paths.) Tj
        ET
        1 0 0 rg
        64 548 216 84 re
        f
        0.13 0.37 0.65 rg
        300 548 216 84 re
        f
        0.52 0.31 0.00 rg
        64 440 216 84 re
        f
        0.43 0.31 0.64 rg
        300 440 216 84 re
        f
        BT
        /F1 13 Tf
        1 1 1 rg
        80 584 Td
        (Vector Fill A) Tj
        ET
        BT
        /F1 13 Tf
        1 1 1 rg
        316 584 Td
        (Vector Fill B) Tj
        ET
        BT
        /F1 13 Tf
        1 1 1 rg
        80 476 Td
        (Vector Fill C) Tj
        ET
        BT
        /F1 13 Tf
        1 1 1 rg
        316 476 Td
        (Vector Fill D) Tj
        ET
        0.10 0.45 0.38 RG
        4 w
        64 164 m
        516 164 l
        S
        BT
        /F1 16 Tf
        0.12 0.14 0.16 rg
        64 244 Td
        (Second Text Block for Editing) Tj
        ET
        BT
        /F1 11 Tf
        0.40 0.42 0.46 rg
        64 208 Td
        (Rendered at 144 DPI with live content-stream operator mapping.) Tj
        ET
        q
        0.20 0.60 0.85 rg
        64 92 160 44 re
        f
        Q
        """

        let page2Content = """
        % Page 2: Typography and color swatches
        1 1 1 rg
        0 0 612 792 re
        f
        BT
        /F1 20 Tf
        0.00 0.42 0.36 rg
        48 730 Td
        (Page 2: Color Spaces and Paths) Tj
        ET
        BT
        /F1 12 Tf
        0.18 0.19 0.22 rg
        48 700 Td
        (CMYK and RGB fills with multiple nested graphics state blocks.) Tj
        ET
        0 1 1 0 k
        48 560 150 90 re
        f
        1 0 0 0 K
        3 w
        48 430 150 90 re
        S
        BT
        /F1 14 Tf
        0.12 0.14 0.16 rg
        48 380 Td
        (Editable caption on page two) Tj
        ET
        """

        let objects: [(Int, String)] = [
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R 9 0 R] /Count 2 >>"),
            (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"),
            (4, "<< /Length \(page1Content.utf8.count) >>\nstream\n\(page1Content)endstream"),
            (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
            (9, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 10 0 R >>"),
            (10, "<< /Length \(page2Content.utf8.count) >>\nstream\n\(page2Content)endstream"),
        ]

        let maxId = 10
        var data = Data("%PDF-1.4\n".utf8)
        var offsets = [Int](repeating: 0, count: maxId + 1)
        for (id, body) in objects {
            offsets[id] = data.count
            data.append(contentsOf: "\(id) 0 obj\n\(body)\nendobj\n".utf8)
        }
        let xrefOffset = data.count
        data.append(contentsOf: "xref\n0 \(maxId + 1)\n".utf8)
        data.append(contentsOf: "0000000000 65535 f \n".utf8)
        for id in 1...maxId {
            if offsets[id] > 0 {
                data.append(contentsOf: String(format: "%010d 00000 n \n", offsets[id]).utf8)
            } else {
                data.append(contentsOf: "0000000000 65535 f \n".utf8)
            }
        }
        data.append(contentsOf: "trailer\n<< /Size \(maxId + 1) /Root 1 0 R >>\n".utf8)
        data.append(contentsOf: "startxref\n\(xrefOffset)\n%%EOF".utf8)
        return data
    }
}
