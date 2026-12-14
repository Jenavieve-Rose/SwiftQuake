// SPDX-License-Identifier: GPL-2.0-or-later

/// What drew a pixel of the Metal renderer's 3D view, written beside its palette index.
///
/// The kind sits in the top byte and a number in the low 24 bits, so a test or a debugger can tell which
/// face, entity or panel covers any pixel. 0 means nothing was drawn there.
///
/// The frame planner makes the values and passes their ``rawValue`` to the shaders, which write it to the
/// object target. ``MetalRenderer/readTargets()`` returns that target in a ``TargetSnapshot``, and
/// ``TargetSnapshot/object(x:y:)`` turns each pixel back into an `ObjectID`.
///
/// ```swift
/// let snapshot = try renderer.readTargets()
/// let object = snapshot.object(x: 160, y: 100)
/// if object.kind == .particle { print("particle \(object.number)") }
/// ```
public struct ObjectID: Sendable, Hashable, CustomStringConvertible {
    /// The sort of thing that drew a pixel, stored in the top byte of an ``ObjectID``.
    ///
    /// Raw value 0 isn't a kind: it means nothing was drawn (see ``ObjectID/none``).
    public enum Kind: UInt32, Sendable {
        /// A face of the world map, numbered as in the map (inline brush entities included).
        case worldFace = 1

        /// A face of a brush model loaded from its own `.bsp` file, such as an ammo box.
        case modelFace = 2

        /// An alias model, by entity number.
        case aliasModel = 3

        /// A sprite, by entity number.
        case sprite = 4

        /// A particle, numbered by its position in the frame's list of particles.
        case particle = 5

        /// The weapon model the player holds, always numbered 0.
        case viewWeapon = 6

        /// A panel of the calibration room.
        case calibrationPanel = 7
    }

    /// The bits of ``rawValue`` that hold the number: the low 24.
    static let numberMask: UInt32 = 0x00FF_FFFF
    /// How far the kind is shifted left in ``rawValue``, which puts it in the top byte.
    static let kindShift: UInt32 = 24

    /// The packed value the shaders write: the kind in the top byte and the number in the low 24 bits.
    public let rawValue: UInt32

    /// Creates an identifier from a value read back from the object target.
    ///
    /// - Parameter rawValue: The packed value, as ``rawValue`` returns it.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// Creates an identifier for the `number`th thing of a kind.
    ///
    /// The number is held between 0 and 16,777,215, the largest that fits in 24 bits. That is far beyond any
    /// BSP2 map's faces or the extended profile's 32,000 entities. A number past it reads as the largest,
    /// rather than wrapping onto another object's number, and a negative one reads as 0.
    ///
    /// ```swift
    /// let id = ObjectID(.particle, 12)
    /// // id.kind == .particle, id.number == 12
    /// ```
    ///
    /// - Parameters:
    ///   - kind: The sort of thing that draws the pixel.
    ///   - number: Which one of that kind, such as an entity number or a face number.
    public init(_ kind: Kind, _ number: Int) {
        rawValue = kind.rawValue << Self.kindShift | UInt32(clamping: min(max(number, 0), Int(Self.numberMask)))
    }

    /// Nothing drawn.
    public static let none = ObjectID(rawValue: 0)

    /// The sort of thing that drew the pixel, or `nil` for ``none`` and for an unknown kind byte.
    public var kind: Kind? { Kind(rawValue: rawValue >> Self.kindShift) }
    /// Which one of its kind drew the pixel, from the low 24 bits of ``rawValue``.
    public var number: Int { Int(rawValue & Self.numberMask) }

    public var description: String {
        guard let kind else { return "none" }
        return "\(kind) \(number)"
    }
}
