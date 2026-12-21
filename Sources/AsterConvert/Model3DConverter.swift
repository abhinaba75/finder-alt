import Foundation
import simd
import ModelIO
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AsterCore

/// Built-in 3D model preview images and mesh conversion for OBJ, STL and PLY
/// through ModelIO. Unsupported formats carry an exact disabled reason in the
/// route planner and are never downloaded or run.
enum Model3DConverter {
    struct Triangle {
        var a: SIMD3<Double>
        var b: SIMD3<Double>
        var c: SIMD3<Double>
    }

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        progress(0.1, "Reading model…")
        let triangles = try loadTriangles(source: source)
        guard !triangles.isEmpty else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The model has no readable mesh faces.")
        }
        if isCancelled() { throw EngineError.cancelled }
        switch targetFormatID {
        case "png", "jpeg":
            progress(0.4, "Drawing preview…")
            try renderPreview(triangles: triangles, target: targetFormatID, output: output)
        case "obj":
            progress(0.5, "Writing OBJ…")
            try writeOBJ(triangles: triangles, output: output)
        case "stl":
            progress(0.5, "Writing STL…")
            try writeSTL(triangles: triangles, output: output)
        case "ply":
            progress(0.5, "Writing PLY…")
            try writePLY(triangles: triangles, output: output)
        default:
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Model conversion to \(targetFormatID) is not supported.")
        }
        progress(0.9, "Writing output…")
    }

    // MARK: - Loading

    private static func loadTriangles(source: URL) throws -> [Triangle] {
        let asset = MDLAsset(url: source)
        let meshes = asset.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }
        var triangles: [Triangle] = []
        for mesh in meshes {
            guard let attribute = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
            let count = mesh.vertexCount
            guard count > 0 else { continue }
            var positions: [SIMD3<Double>] = []
            positions.reserveCapacity(count)
            for index in 0..<count {
                let pointer = attribute.dataStart.advanced(by: index * attribute.stride).assumingMemoryBound(to: Float.self)
                positions.append(SIMD3<Double>(Double(pointer[0]), Double(pointer[1]), Double(pointer[2])))
            }
            let submeshes = (mesh.submeshes as? [MDLSubmesh]) ?? []
            for submesh in submeshes {
                let indexCount = submesh.indexCount
                guard indexCount >= 3 else { continue }
                let map = submesh.indexBuffer.map()
                switch submesh.indexType {
                case .uint16:
                    let indices = map.bytes.assumingMemoryBound(to: UInt16.self)
                    var i = 0
                    while i + 2 < indexCount {
                        let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
                        if a < positions.count, b < positions.count, c < positions.count {
                            triangles.append(Triangle(a: positions[a], b: positions[b], c: positions[c]))
                        }
                        i += 3
                    }
                case .uint32:
                    let indices = map.bytes.assumingMemoryBound(to: UInt32.self)
                    var i = 0
                    while i + 2 < indexCount {
                        let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
                        if a < positions.count, b < positions.count, c < positions.count {
                            triangles.append(Triangle(a: positions[a], b: positions[b], c: positions[c]))
                        }
                        i += 3
                    }
                default:
                    break
                }
            }
        }
        return triangles
    }

    // MARK: - Preview

    private static func rotated(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let yaw = 0.65
        let pitch = 0.35
        let x1 = point.x * cos(yaw) + point.z * sin(yaw)
        let z1 = -point.x * sin(yaw) + point.z * cos(yaw)
        let y2 = point.y * cos(pitch) - z1 * sin(pitch)
        let z2 = point.y * sin(pitch) + z1 * cos(pitch)
        return SIMD3<Double>(x1, y2, z2)
    }

    private static func renderPreview(triangles: [Triangle], target: String, output: URL) throws {
        let width = 800
        let height = 600
        let rotatedTriangles = triangles.map { tri in
            (rotated(tri.a), rotated(tri.b), rotated(tri.c))
        }
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for (a, b, c) in rotatedTriangles {
            for point in [a, b, c] {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                minY = min(minY, point.y)
                maxY = max(maxY, point.y)
            }
        }
        let spanX = max(1e-6, maxX - minX)
        let spanY = max(1e-6, maxY - minY)
        let margin: Double = 40
        let scale = min((Double(width) - 2 * margin) / spanX, (Double(height) - 2 * margin) / spanY)
        let offsetX = (Double(width) - spanX * scale) / 2
        let offsetY = (Double(height) - spanY * scale) / 2
        func project(_ point: SIMD3<Double>) -> CGPoint {
            CGPoint(x: offsetX + (point.x - minX) * scale, y: offsetY + (point.y - minY) * scale)
        }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The preview image could not be created.")
        }
        context.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let sorted = rotatedTriangles.sorted { lhs, rhs in
            let lz = (lhs.0.z + lhs.1.z + lhs.2.z) / 3
            let rz = (rhs.0.z + rhs.1.z + rhs.2.z) / 3
            return lz < rz
        }
        let zRange = max(1e-6, (sorted.last.map { ($0.0.z + $0.1.z + $0.2.z) / 3 } ?? 0) - (sorted.first.map { ($0.0.z + $0.1.z + $0.2.z) / 3 } ?? 0))
        let zMin = sorted.first.map { ($0.0.z + $0.1.z + $0.2.z) / 3 } ?? 0
        for (a, b, c) in sorted {
            let depth = (((a.z + b.z + c.z) / 3) - zMin) / zRange
            let shade = 0.45 + 0.35 * depth
            context.setFillColor(CGColor(red: shade, green: shade, blue: shade + 0.03, alpha: 1))
            context.setStrokeColor(CGColor(red: shade * 0.65, green: shade * 0.65, blue: shade * 0.65, alpha: 1))
            context.setLineWidth(0.5)
            context.beginPath()
            context.move(to: project(a))
            context.addLine(to: project(b))
            context.addLine(to: project(c))
            context.closePath()
            context.drawPath(using: .fillStroke)
        }
        guard let image = context.makeImage() else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The preview image could not be created.")
        }
        let type = target == "png" ? UTType.png.identifier : UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type as CFString, 1, nil) else {
            throw EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The preview image could not be written.")
        }
        let properties: CFDictionary? = target == "jpeg"
            ? ([kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            : nil
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The preview image could not be written.")
        }
    }

    // MARK: - Writers

    private static func writeOBJ(triangles: [Triangle], output: URL) throws {
        var lines: [String] = ["# Aster model conversion"]
        var vertexIndex = 1
        for triangle in triangles {
            for point in [triangle.a, triangle.b, triangle.c] {
                lines.append(String(format: "v %.6f %.6f %.6f", point.x, point.y, point.z))
            }
            lines.append("f \(vertexIndex) \(vertexIndex + 1) \(vertexIndex + 2)")
            vertexIndex += 3
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: output, options: .atomic)
    }

    private static func writeSTL(triangles: [Triangle], output: URL) throws {
        var data = Data(repeating: 0, count: 80)
        var count = UInt32(triangles.count).littleEndian
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        func appendFloat(_ value: Double) {
            var little = Float(value).bitPattern.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        for triangle in triangles {
            let normal = simd_normalize(simd_cross(triangle.b - triangle.a, triangle.c - triangle.a))
            if normal.x.isFinite && normal.y.isFinite && normal.z.isFinite {
                appendFloat(normal.x); appendFloat(normal.y); appendFloat(normal.z)
            } else {
                appendFloat(0); appendFloat(0); appendFloat(0)
            }
            for point in [triangle.a, triangle.b, triangle.c] {
                appendFloat(point.x); appendFloat(point.y); appendFloat(point.z)
            }
            data.append(contentsOf: [0, 0])
        }
        try data.write(to: output, options: .atomic)
    }

    private static func writePLY(triangles: [Triangle], output: URL) throws {
        var lines: [String] = [
            "ply",
            "format ascii 1.0",
            "element vertex \(triangles.count * 3)",
            "property float x",
            "property float y",
            "property float z",
            "element face \(triangles.count)",
            "property list uchar int vertex_indices",
            "end_header"
        ]
        for triangle in triangles {
            for point in [triangle.a, triangle.b, triangle.c] {
                lines.append(String(format: "%.6f %.6f %.6f", point.x, point.y, point.z))
            }
        }
        var index = 0
        for _ in triangles {
            lines.append("3 \(index) \(index + 1) \(index + 2)")
            index += 3
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: output, options: .atomic)
    }
}
