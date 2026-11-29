import Foundation
import simd

enum MeshMaterial: String, CaseIterable {
    case mur = "Mur"
    case porte = "Porte"
    case fenetre = "Fenetre"
    case ouverture = "Ouverture"
    case sol = "Sol"
    case mobilier = "Mobilier"

    var color: V3 {
        switch self {
        case .mur: return V3(0.88, 0.87, 0.84)
        case .porte: return V3(0.58, 0.38, 0.22)
        case .fenetre: return V3(0.45, 0.72, 0.95)
        case .ouverture: return V3(0.95, 0.62, 0.22)
        case .sol: return V3(0.62, 0.62, 0.60)
        case .mobilier: return V3(0.32, 0.52, 0.82)
        }
    }

    var opacity: Float {
        switch self {
        case .fenetre: return 0.5
        case .ouverture: return 0.35
        default: return 1
        }
    }

    var dxfLayer: String {
        switch self {
        case .mur: return "MURS"
        case .porte: return "PORTES"
        case .fenetre: return "FENETRES"
        case .ouverture: return "OUVERTURES"
        case .sol: return "SOL"
        case .mobilier: return "MOBILIER"
        }
    }

    var dxfColor: Int {
        switch self {
        case .mur: return 7
        case .porte: return 30
        case .fenetre: return 5
        case .ouverture: return 40
        case .sol: return 8
        case .mobilier: return 4
        }
    }
}

struct MeshPart {
    var name: String
    var material: MeshMaterial
    var vertices: [V3] = []
    var triangles: [(Int, Int, Int)] = []
}

/// Construit un modèle 3D simple (murs, ouvertures, sol, mobilier) et l'écrit en OBJ / DXF 3D.
struct MeshBuilder {
    private(set) var parts: [MeshPart] = []

    /// Extrude un contour plan (coordonnées monde) de `thickness` mètres de part et d'autre.
    mutating func addPlanarPrism(name: String, material: MeshMaterial, outline: [V3], thickness: Float) {
        guard outline.count >= 3 else { return }
        let rawN = Geo.newellNormal(outline)
        let len = simd_length(rawN)
        guard len > 1e-6 else { return }
        let n = rawN / len
        let p0 = outline[0]
        var u = V3(repeating: 0)
        for p in outline.dropFirst() {
            let d = p - p0
            let perp = d - n * simd_dot(d, n)
            if simd_length(perp) > 1e-4 { u = simd_normalize(perp); break }
        }
        guard simd_length(u) > 0.5 else { return }
        let v = simd_cross(n, u)
        let pts2 = outline.map { V2(simd_dot($0 - p0, u), simd_dot($0 - p0, v)) }
        let tris = Geo.triangulate(pts2)
        let h = thickness / 2
        let count = outline.count

        var part = MeshPart(name: name, material: material)
        part.vertices = outline.map { $0 - n * h } + outline.map { $0 + n * h }
        for (a, b, c) in tris {
            part.triangles.append((a + count, b + count, c + count))
            part.triangles.append((c, b, a))
        }
        let ccw = Geo.signedArea(pts2) >= 0
        for i in 0..<count {
            let j = (i + 1) % count
            if ccw {
                part.triangles.append((i, j, j + count))
                part.triangles.append((i, j + count, i + count))
            } else {
                part.triangles.append((j, i, i + count))
                part.triangles.append((j, i + count, j + count))
            }
        }
        parts.append(part)
    }

    mutating func addBox(name: String, material: MeshMaterial, transform: simd_float4x4, dimensions: V3) {
        let h = dimensions / 2
        let local: [V3] = [
            V3(-h.x, -h.y, -h.z), V3(h.x, -h.y, -h.z), V3(h.x, h.y, -h.z), V3(-h.x, h.y, -h.z),
            V3(-h.x, -h.y, h.z), V3(h.x, -h.y, h.z), V3(h.x, h.y, h.z), V3(-h.x, h.y, h.z),
        ]
        var part = MeshPart(name: name, material: material)
        part.vertices = local.map { transform.apply($0) }
        let quads = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (0, 4, 7, 3)]
        for q in quads {
            part.triangles.append((q.0, q.1, q.2))
            part.triangles.append((q.0, q.2, q.3))
        }
        parts.append(part)
    }

    // MARK: - Écriture

    /// OBJ en mètres, axe Y vers le haut (Blender, SketchUp, Fusion 360, Visionneuse 3D Windows…).
    func obj(mtlFileName: String, header: [String]) -> String {
        var s = header.map { "# \($0)" }.joined(separator: "\n") + "\n"
        s += "mtllib \(mtlFileName)\n"
        var offset = 1
        for part in parts {
            let objName = DXFWriter.ascii(part.name).replacingOccurrences(of: " ", with: "_")
            s += "o \(objName)\ng \(objName)\nusemtl \(part.material.rawValue)\n"
            for v in part.vertices { s += "v \(f4(v.x)) \(f4(v.y)) \(f4(v.z))\n" }
            for t in part.triangles { s += "f \(t.0 + offset) \(t.1 + offset) \(t.2 + offset)\n" }
            offset += part.vertices.count
        }
        return s
    }

    func mtl() -> String {
        var s = "# Matériaux LiDAR Scan\n"
        for m in MeshMaterial.allCases {
            s += "newmtl \(m.rawValue)\n"
            s += "Ka 0.1 0.1 0.1\nKd \(f3(m.color.x)) \(f3(m.color.y)) \(f3(m.color.z))\nKs 0.05 0.05 0.05\n"
            s += "d \(f3(m.opacity))\nillum 1\n\n"
        }
        return s
    }

    /// DXF 3D (faces 3DFACE) en millimètres, axe Z vers le haut (convention CAO).
    func dxf3D() -> String {
        var w = DXFWriter(layers: MeshMaterial.allCases.map { (name: $0.dxfLayer, color: $0.dxfColor) })
        func cad(_ p: V3) -> V3 { V3(p.x * 1000, -p.z * 1000, p.y * 1000) }
        for part in parts {
            for t in part.triangles {
                let a = cad(part.vertices[t.0]), b = cad(part.vertices[t.1]), c = cad(part.vertices[t.2])
                w.face3D(a, b, c, c, layer: part.material.dxfLayer)
            }
        }
        return w.finish()
    }
}
