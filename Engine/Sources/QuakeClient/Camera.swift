// SPDX-License-Identifier: GPL-2.0-or-later

/// The viewpoint of one frame (`r_refdef` in WinQuake).
public struct Camera: Sendable, Equatable, Codable {
    public var origin = SIMD3<Float>.zero
    /// Pitch, yaw and roll in degrees.
    public var angles = SIMD3<Float>.zero
    /// Horizontal and vertical field of view in degrees.
    public var fieldOfView = SIMD2<Float>(90, 0)

    public init() {}

    public init(origin: SIMD3<Float>, angles: SIMD3<Float>) {
        self.origin = origin
        self.angles = angles
    }
}
