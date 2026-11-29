import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

extension simd_float4x4 {
    func apply(_ p: V3) -> V3 {
        let r = self * SIMD4<Float>(p, 1)
        return V3(r.x, r.y, r.z)
    }
    var translation: V3 { V3(columns.3.x, columns.3.y, columns.3.z) }
    var axisX: V3 { V3(columns.0.x, columns.0.y, columns.0.z) }
}

enum Geo {
    /// Projection en plan (vue de dessus) : X reste X, Z devient l'axe vertical du plan.
    static func plan(_ p: V3) -> V2 { V2(p.x, p.z) }

    static func newellNormal(_ pts: [V3]) -> V3 {
        var n = V3(repeating: 0)
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            n.x += (a.y - b.y) * (a.z + b.z)
            n.y += (a.z - b.z) * (a.x + b.x)
            n.z += (a.x - b.x) * (a.y + b.y)
        }
        return n
    }

    static func signedArea(_ pts: [V2]) -> Float {
        guard pts.count >= 3 else { return 0 }
        var a: Float = 0
        for i in 0..<pts.count {
            let p = pts[i], q = pts[(i + 1) % pts.count]
            a += p.x * q.y - q.x * p.y
        }
        return a / 2
    }

    static func centroid(_ pts: [V2]) -> V2 {
        guard !pts.isEmpty else { return V2(repeating: 0) }
        return pts.reduce(V2(repeating: 0), +) / Float(pts.count)
    }

    /// Triangulation par « oreilles » d'un polygone simple. Triangles renvoyés dans le sens trigonométrique.
    static func triangulate(_ pts: [V2]) -> [(Int, Int, Int)] {
        let n = pts.count
        guard n >= 3 else { return [] }
        var idx = Array(0..<n)
        if signedArea(pts) < 0 { idx.reverse() }
        var result: [(Int, Int, Int)] = []
        var safety = 0
        while idx.count > 3 && safety < n * n {
            safety += 1
            var found = false
            for i in 0..<idx.count {
                let i0 = idx[(i + idx.count - 1) % idx.count]
                let i1 = idx[i]
                let i2 = idx[(i + 1) % idx.count]
                let a = pts[i0], b = pts[i1], c = pts[i2]
                let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                if cross <= 1e-9 { continue }
                var inside = false
                for j in idx where j != i0 && j != i1 && j != i2 {
                    if pointInTriangle(pts[j], a, b, c) { inside = true; break }
                }
                if inside { continue }
                result.append((i0, i1, i2))
                idx.remove(at: i)
                found = true
                break
            }
            if !found { break }
        }
        if idx.count == 3 {
            result.append((idx[0], idx[1], idx[2]))
        } else if idx.count > 3 {
            for k in 1..<(idx.count - 1) { result.append((idx[0], idx[k], idx[k + 1])) }
        }
        return result
    }

    static func pointInTriangle(_ p: V2, _ a: V2, _ b: V2, _ c: V2) -> Bool {
        func s(_ p1: V2, _ p2: V2, _ p3: V2) -> Float {
            (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
        }
        let d1 = s(p, a, b), d2 = s(p, b, c), d3 = s(p, c, a)
        let hasNeg = d1 < 0 || d2 < 0 || d3 < 0
        let hasPos = d1 > 0 || d2 > 0 || d3 > 0
        return !(hasNeg && hasPos)
    }

    /// Angle (degrés) d'un texte posé le long d'une direction, retourné pour rester lisible.
    static func readableAngle(_ dx: Float, _ dy: Float) -> Float {
        var a = atan2(dy, dx) * 180 / .pi
        if a > 90.5 { a -= 180 } else if a <= -89.5 { a += 180 }
        return a
    }
}

/// Format numérique pour les fichiers (point décimal, indépendant de la langue).
@inline(__always) func f3(_ v: Float) -> String { String(format: "%.3f", v) }
@inline(__always) func f4(_ v: Float) -> String { String(format: "%.4f", v) }
