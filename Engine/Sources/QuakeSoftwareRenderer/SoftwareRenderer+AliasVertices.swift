// SPDX-License-Identifier: GPL-2.0-or-later
// Vertex transformation and projection follow id Software's WinQuake r_alias.c (R_AliasTransformFinalVert,
// R_AliasTransformAndProjectFinalVerts, R_AliasProjectFinalVert, R_AliasPrepareUnclippedPoints,
// R_AliasPreparePoints).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// The unclipped path: the transform already scales x and y to the screen and z to 31 bits of inverse depth.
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
                into: &framebuffer)
        }
        for triangle in model.triangles {
            drawAliasTriangle(
                aliasState.finalVertices[triangle.vertexIndices.x], aliasState.finalVertices[triangle.vertexIndices.y],
                aliasState.finalVertices[triangle.vertexIndices.z], facesFront: triangle.facesFront)
        }
    }

    /// The clipped path: project what lies past the near plane, then draw, skip or clip each triangle.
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

    /// D_PolysetDraw for one triangle: subdivision or the span rasterizer, as the setup chose.
    func drawAliasTriangle(_ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, facesFront: Bool) {
        if aliasState.setup.subdivides {
            aliasState.rasterizer.drawSubdivided(
                first, second, third, facesFront: facesFront, setup: aliasState.setup, into: &framebuffer)
        } else {
            aliasState.rasterizer.drawSpans(
                first, second, third, facesFront: facesFront, setup: aliasState.setup, into: &framebuffer)
        }
    }

    /// R_AliasProjectFinalVert: perspective divide for the clipped path.
    func project(_ vertex: inout FinalVertex, camera: SIMD3<Float>, setup: AliasDrawSetup) {
        let inverse = Float(1.0 / Double(camera.z))
        vertex.depth = Int32(saturating: inverse * setup.inverseDepthScale)
        vertex.x = Int32(saturating: camera.x * projection.xScale * inverse + projection.xCenter)
        vertex.y = Int32(saturating: camera.y * projection.yScale * inverse + projection.yCenter)
    }

    /// The sides of the alias view rectangle a projected vertex lies beyond.
    func screenClipFlags(_ vertex: FinalVertex) -> AliasClipFlags {
        let rect = projection.rect
        var flags: AliasClipFlags = []
        if vertex.x < Int32(rect.x) { flags.insert(.left) }
        if vertex.y < Int32(rect.y) { flags.insert(.top) }
        if vertex.x > Int32(rect.right) { flags.insert(.right) }
        if vertex.y > Int32(rect.bottom) { flags.insert(.bottom) }
        return flags
    }

    // Skin coordinates in 16.16 (Mod_LoadAliasModel shifts them at load) and the seam marker.
    private func skinVertex(_ coordinate: AliasModel.TextureCoordinate) -> FinalVertex {
        var vertex = FinalVertex()
        vertex.s = Int32(truncatingIfNeeded: coordinate.s) << 16
        vertex.t = Int32(truncatingIfNeeded: coordinate.t) << 16
        vertex.flags = coordinate.isOnSeam ? .onSeam : []
        return vertex
    }

    // Lambert shading against the fixed light direction; only the dark side is shaded.
    @inline(__always)
    private func vertexLight(_ normalIndex: UInt8, setup: AliasDrawSetup) -> Int32 {
        let normal = VertexNormals.table[Int(normalIndex)]
        let cosine = CMath.dot(normal, setup.lightVector)
        var light = setup.ambient
        if cosine < 0 {
            light &+= Int32(saturating: setup.shade * cosine)
            if light < 0 { light = 0 }
        }
        return light
    }
}
