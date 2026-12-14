// SPDX-License-Identifier: GPL-2.0-or-later
// Vertex transformation and projection follow id Software's WinQuake r_alias.c (R_AliasTransformFinalVert,
// R_AliasTransformAndProjectFinalVerts, R_AliasProjectFinalVert, R_AliasPrepareUnclippedPoints,
// R_AliasPreparePoints).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// Projects every vertex of a pose and draws its triangles without clipping.
    ///
    /// This is the unclipped path: the transform already scales x and y to the screen and z to 31 bits of
    /// inverse depth. It is used when ``aliasAcceptance(_:pose:)`` found the model wholly in view. When the
    /// setup subdivides, the vertices are also drawn as points first.
    ///
    /// - Parameters:
    ///   - model: The alias model, supplying the triangles and skin coordinates.
    ///   - pose: The frame's vertices, in the model's packed coordinates.
    func drawUnclippedAlias(_ model: AliasModel, pose: AliasModel.Pose) {
        let setup = aliasState.setup
        for index in 0..<model.vertexCount {
            let packed = pose.vertices[index]
            let point = SIMD3<Float>(packed.position)
            let camera = Self.apply(setup.transform, to: point)
            let inverse = Float(1.0 / Double(camera.z))
            var vertex = skinVertex(model.textureCoordinates[index])
            vertex.depth = Int32(saturating: inverse)
            vertex.x = Int32(saturating: camera.x * inverse + projection.xCenter)
            vertex.y = Int32(saturating: camera.y * inverse + projection.yCenter)
            vertex.light = vertexLight(packed.normalIndex, setup: setup)
            aliasState.finalVertices[index] = vertex
        }
        if setup.subdivides {
            aliasState.rasterizer.drawPoints(
                aliasState.finalVertices[0..<model.vertexCount], setup: setup, view: projection.rect,
                into: &bandDraws)
        }
        for triangle in model.triangles {
            drawAliasTriangle(
                aliasState.finalVertices[triangle.vertexIndices.x], aliasState.finalVertices[triangle.vertexIndices.y],
                aliasState.finalVertices[triangle.vertexIndices.z], facesFront: triangle.facesFront)
        }
    }

    /// Projects the vertices of a pose and draws, skips or clips each triangle.
    ///
    /// This is the clipped path. Vertices past the near plane are projected and flagged with the sides of
    /// the view they lie beyond. A triangle whose three vertices share a side is skipped, one with no
    /// flagged vertex is drawn as it is, and any other goes to ``clipAliasTriangle(_:)``.
    ///
    /// - Parameters:
    ///   - model: The alias model, supplying the triangles and skin coordinates.
    ///   - pose: The frame's vertices, in the model's packed coordinates.
    func drawClippedAlias(_ model: AliasModel, pose: AliasModel.Pose) {
        let setup = aliasState.setup
        for index in 0..<model.vertexCount {
            let packed = pose.vertices[index]
            let camera = Self.apply(setup.transform, to: SIMD3<Float>(packed.position))
            aliasState.viewVertices[index] = camera
            var vertex = aliasState.finalVertices[index]
            let skin = skinVertex(model.textureCoordinates[index])
            vertex.s = skin.s
            vertex.t = skin.t
            vertex.flags = skin.flags
            vertex.light = vertexLight(packed.normalIndex, setup: setup)
            if camera.z < Self.aliasNearPlane {
                vertex.flags.insert(.near)
            } else {
                project(&vertex, camera: camera, setup: setup)
                vertex.flags.formUnion(screenClipFlags(vertex))
            }
            aliasState.finalVertices[index] = vertex
        }
        for triangle in model.triangles {
            let indices = triangle.vertexIndices
            let first = aliasState.finalVertices[indices.x]
            let second = aliasState.finalVertices[indices.y]
            let third = aliasState.finalVertices[indices.z]
            let shared = first.flags.intersection(second.flags).intersection(third.flags)
            if !shared.intersection(.anySide).isEmpty { continue }
            let combined = first.flags.union(second.flags).union(third.flags)
            if combined.intersection(.anySide).isEmpty {
                drawAliasTriangle(first, second, third, facesFront: triangle.facesFront)
            } else {
                clipAliasTriangle(triangle)
            }
        }
    }

    /// Draws one triangle with D_PolysetDraw's work: subdivision or the span rasterizer, as the setup chose.
    ///
    /// - Parameters:
    ///   - first: The triangle's first vertex, in screen coordinates.
    ///   - second: The triangle's second vertex.
    ///   - third: The triangle's third vertex.
    ///   - facesFront: Whether the triangle is on the front of the model's skin, as the model's
    ///     triangle record says.
    func drawAliasTriangle(_ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, facesFront: Bool) {
        if aliasState.setup.subdivides {
            aliasState.rasterizer.drawSubdivided(
                first, second, third, facesFront: facesFront, setup: aliasState.setup, into: &bandDraws)
        } else {
            aliasState.rasterizer.drawSpans(
                first, second, third, facesFront: facesFront, setup: aliasState.setup, into: &bandDraws)
        }
    }

    /// Projects a camera-space point onto the vertex's screen position and depth, as R_AliasProjectFinalVert does.
    ///
    /// This is the perspective divide for the clipped path. The depth is the inverse of the camera's `z`,
    /// scaled by the setup's inverse-depth scale.
    ///
    /// - Parameters:
    ///   - vertex: The vertex whose `x`, `y` and `depth` are set.
    ///   - camera: The point in camera space, in front of the near plane.
    ///   - setup: The draw's setup, supplying the inverse-depth scale.
    func project(_ vertex: inout FinalVertex, camera: SIMD3<Float>, setup: AliasDrawSetup) {
        let inverse = Float(1.0 / Double(camera.z))
        vertex.depth = Int32(saturating: inverse * setup.inverseDepthScale)
        vertex.x = Int32(saturating: camera.x * projection.xScale * inverse + projection.xCenter)
        vertex.y = Int32(saturating: camera.y * projection.yScale * inverse + projection.yCenter)
    }

    /// Returns the sides of the alias view rectangle a projected vertex lies beyond.
    ///
    /// - Parameter vertex: A vertex with its screen position set.
    /// - Returns: The flags for the left, top, right and bottom sides it is beyond; empty when inside.
    func screenClipFlags(_ vertex: FinalVertex) -> AliasClipFlags {
        let rect = projection.rect
        var flags: AliasClipFlags = []
        if vertex.x < Int32(rect.x) { flags.insert(.left) }
        if vertex.y < Int32(rect.y) { flags.insert(.top) }
        if vertex.x > Int32(rect.right) { flags.insert(.right) }
        if vertex.y > Int32(rect.bottom) { flags.insert(.bottom) }
        return flags
    }

    /// Returns a vertex holding a skin coordinate and the seam marker.
    ///
    /// The skin coordinates are in 16.16 fixed point (Mod_LoadAliasModel shifts them at load).
    ///
    /// - Parameter coordinate: The vertex's coordinate on the skin.
    /// - Returns: A vertex with only `s`, `t` and the seam flag set.
    private func skinVertex(_ coordinate: AliasModel.TextureCoordinate) -> FinalVertex {
        var vertex = FinalVertex()
        vertex.s = Int32(truncatingIfNeeded: coordinate.s) << 16
        vertex.t = Int32(truncatingIfNeeded: coordinate.t) << 16
        vertex.flags = coordinate.isOnSeam ? .onSeam : []
        return vertex
    }

    /// Returns a vertex's light value from Lambert shading against the fixed light direction.
    ///
    /// Only the dark side is shaded: a normal facing the light gets the ambient light unchanged.
    ///
    /// - Parameters:
    ///   - normalIndex: The vertex's index into the table of precomputed normals.
    ///   - setup: The draw's setup, supplying the ambient light, shade and light direction.
    /// - Returns: The light value to store in the vertex.
    @inline(__always)
    private func vertexLight(_ normalIndex: UInt8, setup: AliasDrawSetup) -> Int32 {
        AliasVertexShading.light(
            normal: VertexNormals.table[Int(normalIndex)], ambient: setup.ambient, shade: setup.shade,
            lightVector: setup.lightVector)
    }
}
