// SPDX-License-Identifier: GPL-2.0-or-later

/// What drew a pixel of the Metal renderer's 3D view, written beside its palette index.
///
/// The kind sits in the top byte and a number in the low 24 bits, so a test or a debugger can tell which
/// face, entity or panel covers any pixel. 0 means nothing was drawn there.
public struct ObjectID: Sendable, Hashable, CustomStringConvertible {
    public enum Kind: UInt32, Sendable {
        /// A face of the world map, numbered as in the map (inline brush entities included).
        case worldFace = 1
        /// A face of a brush model loaded from its own `.bsp` file, such as an ammo box.
        case modelFace = 2
        /// An alias model, by entity number.
        case aliasModel = 3
        case sprite = 4
        case particle = 5
        case viewWeapon = 6
        /// A panel of the calibration room.
        case calibrationPanel = 7
    }

    static let numberMask: UInt32 = 0x00FF_FFFF
    static let kindShift: UInt32 = 24

    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// A number past the 24 bits (16,777,215, far beyond any BSP2 map's faces or the 32,000 entities) reads as
    /// the largest, rather than wrapping onto another object's number.
    public init(_ kind: Kind, _ number: Int) {
        rawValue = kind.rawValue << Self.kindShift | UInt32(clamping: min(max(number, 0), Int(Self.numberMask)))
    }

    /// Nothing drawn.
    public static let none = ObjectID(rawValue: 0)

    public var kind: Kind? { Kind(rawValue: rawValue >> Self.kindShift) }
    public var number: Int { Int(rawValue & Self.numberMask) }

    public var description: String {
        guard let kind else { return "none" }
        return "\(kind) \(number)"
    }
}
