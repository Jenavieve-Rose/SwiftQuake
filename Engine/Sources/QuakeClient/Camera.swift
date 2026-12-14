// SPDX-License-Identifier: GPL-2.0-or-later

/// The viewpoint a frame is drawn from.
///
/// A camera holds what WinQuake keeps in `r_refdef`: where the eye is, which way it looks and how
/// wide it sees. The client's view calculator places one every frame from the player's entity, the
/// view height, bobbing and kicks, and stores it in ``RenderFrame/camera``. Tests and still pictures
/// make one by hand.
///
/// ```swift
/// let camera = Camera(origin: SIMD3(-72, -48, 48), angles: SIMD3(10, 18, 0))
/// let still = try frame.level(seenFrom: camera)
/// ```
public struct Camera: Sendable, Equatable, Codable {
    /// The position of the eye, in world units.
    public var origin = SIMD3<Float>.zero

    /// The direction the eye looks in: pitch in `x`, yaw in `y` and roll in `z`, in degrees.
    ///
    /// A positive pitch looks down. ``AngleMath/axes(of:)`` turns the angles into vectors.
    public var angles = SIMD3<Float>.zero

    /// The field of view in degrees: horizontal in `x` and vertical in `y`.
    ///
    /// The view calculator sets `x` to 90 and works `y` out from the height of the view. A camera
    /// made with an initializer has 0 in `y`. The renderers read only `x`.
    public var fieldOfView = SIMD2<Float>(90, 0)

    /// Creates a camera at the world's origin that looks along +x with a 90 degree field of view.
    public init() {}

    /// Creates a camera at `origin` that looks along `angles`, with a 90 degree field of view.
    ///
    /// ```swift
    /// let camera = Camera(origin: SIMD3(0, 0, 32), angles: .zero)
    /// ```
    ///
    /// - Parameters:
    ///   - origin: The position of the eye, in world units.
    ///   - angles: The pitch, yaw and roll, in degrees.
    public init(origin: SIMD3<Float>, angles: SIMD3<Float>) {
        self.origin = origin
        self.angles = angles
    }
}
