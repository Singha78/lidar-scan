import Foundation
import ARKit
import Metal
import simd

/// Export du maillage brut reconstruit par le LiDAR (ARMeshAnchor) au format OBJ.
enum MeshExporter {

    @discardableResult
    static func writeOBJ(anchors: [ARMeshAnchor], to url: URL, title: String) throws -> MeshSummary {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        var buffer = ""
        buffer.reserveCapacity(1 << 20)
        func flush() throws {
            try handle.write(contentsOf: Data(buffer.utf8))
            buffer.removeAll(keepingCapacity: true)
        }

        buffer += "# LiDAR Scan - maillage brut - \(DXFWriter.ascii(title))\n"
        buffer += "# Unites : metres, axe Y vers le haut\n"

        var vertexOffset = 0
        var faceTotal = 0
        var mn = V3(repeating: .greatestFiniteMagnitude)
        var mx = V3(repeating: -.greatestFiniteMagnitude)

        for (ai, anchor) in anchors.enumerated() {
            let geometry = anchor.geometry
            let vertices = geometry.vertices
            let faces = geometry.faces
            buffer += "o bloc_\(ai)\n"

            let vBase = vertices.buffer.contents()
            for i in 0..<vertices.count {
                let ptr = vBase.advanced(by: vertices.offset + vertices.stride * i).assumingMemoryBound(to: Float.self)
                let w = anchor.transform * SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1)
                let p = V3(w.x, w.y, w.z)
                mn = simd_min(mn, p)
                mx = simd_max(mx, p)
                buffer += "v \(f4(p.x)) \(f4(p.y)) \(f4(p.z))\n"
                if buffer.utf8.count > (1 << 20) { try flush() }
            }

            let fBase = faces.buffer.contents()
            let perPrimitive = faces.indexCountPerPrimitive
            for f in 0..<faces.count {
                buffer += "f"
                for k in 0..<perPrimitive {
                    let idx = f * perPrimitive + k
                    let value: Int
                    if faces.bytesPerIndex == 2 {
                        value = Int(fBase.advanced(by: idx * 2).assumingMemoryBound(to: UInt16.self).pointee)
                    } else {
                        value = Int(fBase.advanced(by: idx * 4).assumingMemoryBound(to: UInt32.self).pointee)
                    }
                    buffer += " \(value + vertexOffset + 1)"
                }
                buffer += "\n"
                if buffer.utf8.count > (1 << 20) { try flush() }
            }
            vertexOffset += vertices.count
            faceTotal += faces.count
        }
        try flush()

        let size = mn.x <= mx.x ? [mx.x - mn.x, mx.y - mn.y, mx.z - mn.z] : [0, 0, 0]
        return MeshSummary(vertexCount: vertexOffset, faceCount: faceTotal, size: size)
    }

    static func export(anchors: [ARMeshAnchor], name: String, date: Date, folder: URL) throws -> ScanInfo {
        let summary = try writeOBJ(anchors: anchors, to: folder.appendingPathComponent("maillage.obj"), title: name)
        return ScanInfo(name: name, date: date, kind: .mesh, room: nil, mesh: summary)
    }
}
