// SPDX-License-Identifier: GPL-2.0-or-later
// Rewrites a BSP29 file in the wide formats, so the format tests can compare one map in all three layouts.
import Foundation

enum WideBSP: String, CaseIterable {
    case bsp2rmq = "2PSB"
    case bsp2 = "BSP2"

    /// The header lumps a BSP file has, in file order.
    static let lumpCount = 15
    enum Lump {
        static let nodes = 5, faces = 7, clipNodes = 9, leaves = 10, markSurfaces = 11, edges = 12
    }

    /// The BSP29 file `narrow` with every index widened to 32 bits and, for BSP2, every bound to a float.
    func widen(_ narrow: Data) -> Data {
        var lumps: [Data] = (0..<Self.lumpCount).map { index in
            let offset = narrow.int32(at: 4 + 8 * index)
            return narrow.subdata(in: offset..<offset + narrow.int32(at: 8 + 8 * index))
        }
        lumps[Lump.nodes] = records(lumps[Lump.nodes], size: 24) { record, out in
            out.append32(record.int32(at: 0))
            out.append32(record.int16(at: 4))
            out.append32(record.int16(at: 6))
            appendBounds(record, at: 8, to: &out)
            out.append32(record.uint16(at: 20))
            out.append32(record.uint16(at: 22))
        }
        lumps[Lump.faces] = records(lumps[Lump.faces], size: 20) { record, out in
            for field in [0, 2] { out.append32(record.int16(at: field)) }
            out.append32(record.int32(at: 4))
            for field in [8, 10] { out.append32(record.int16(at: field)) }
            out.append(record.subdata(in: 12..<20))
        }
        lumps[Lump.clipNodes] = records(lumps[Lump.clipNodes], size: 8) { record, out in
            out.append32(record.int32(at: 0))
            out.append32(record.int16(at: 4))
            out.append32(record.int16(at: 6))
        }
        lumps[Lump.leaves] = records(lumps[Lump.leaves], size: 28) { record, out in
            out.append(record.subdata(in: 0..<8))
            appendBounds(record, at: 8, to: &out)
            out.append32(record.uint16(at: 20))
            out.append32(record.uint16(at: 22))
            out.append(record.subdata(in: 24..<28))
        }
        lumps[Lump.markSurfaces] = records(lumps[Lump.markSurfaces], size: 2) { record, out in
            out.append32(record.uint16(at: 0))
        }
        lumps[Lump.edges] = records(lumps[Lump.edges], size: 4) { record, out in
            out.append32(record.uint16(at: 0))
            out.append32(record.uint16(at: 2))
        }
        var file = Data(rawValue.utf8)
        var offset = 4 + 8 * Self.lumpCount
        for lump in lumps {
            file.append32(offset)
            file.append32(lump.count)
            offset += (lump.count + 3) & ~3
        }
        for lump in lumps {
            file.append(lump)
            file.append(Data(count: (4 - lump.count % 4) % 4))
        }
        return file
    }

    private func records(_ lump: Data, size: Int, _ widen: (Data, inout Data) -> Void) -> Data {
        var out = Data()
        for start in stride(from: 0, to: lump.count, by: size) {
            widen(lump.subdata(in: start..<start + size), &out)
        }
        return out
    }

    /// Six shorts become six shorts (2PSB) or six floats (BSP2).
    private func appendBounds(_ record: Data, at offset: Int, to out: inout Data) {
        for axis in 0..<6 {
            let value = record.int16(at: offset + 2 * axis)
            switch self {
            case .bsp2rmq: out.overwriteAppending(Int16(value))
            case .bsp2: out.overwriteAppending(Float(value).bitPattern)
            }
        }
    }
}

extension Data {
    func int16(at offset: Int) -> Int {
        Int(Int16(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int16.self) }))
    }

    func uint16(at offset: Int) -> Int {
        Int(UInt16(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) }))
    }

    mutating func append32(_ value: Int) { overwriteAppending(Int32(value)) }

    mutating func overwriteAppending<Value: FixedWidthInteger>(_ value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
