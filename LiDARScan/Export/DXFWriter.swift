import Foundation

/// Écrit un fichier DXF R12 (AC1009) minimal, lisible par AutoCAD, LibreCAD,
/// FreeCAD, DraftSight, SketchUp Pro, BricsCAD…
struct DXFWriter {
    private var out = ""

    init(layers: [(name: String, color: Int)]) {
        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1009")
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "TABLES")
        // Types de ligne
        pair(0, "TABLE"); pair(2, "LTYPE"); pair(70, "1")
        pair(0, "LTYPE"); pair(2, "CONTINUOUS"); pair(70, "0"); pair(3, "Solid line")
        pair(72, "65"); pair(73, "0"); pair(40, "0.0")
        pair(0, "ENDTAB")
        // Calques
        pair(0, "TABLE"); pair(2, "LAYER"); pair(70, "\(layers.count)")
        for l in layers {
            pair(0, "LAYER"); pair(2, l.name); pair(70, "0"); pair(62, "\(l.color)"); pair(6, "CONTINUOUS")
        }
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "ENTITIES")
    }

    private mutating func pair(_ code: Int, _ value: String) {
        out += "\(code)\n\(value)\n"
    }

    private mutating func point(_ base: Int, _ x: Float, _ y: Float, _ z: Float) {
        pair(base, f3(x)); pair(base + 10, f3(y)); pair(base + 20, f3(z))
    }

    mutating func line(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float, layer: String) {
        pair(0, "LINE"); pair(8, layer)
        point(10, x1, y1, 0)
        point(11, x2, y2, 0)
    }

    mutating func polyline(_ pts: [(Float, Float)], closed: Bool, layer: String) {
        guard pts.count >= 2 else { return }
        pair(0, "POLYLINE"); pair(8, layer); pair(66, "1")
        point(10, 0, 0, 0)
        pair(70, closed ? "1" : "0")
        for p in pts {
            pair(0, "VERTEX"); pair(8, layer)
            point(10, p.0, p.1, 0)
        }
        pair(0, "SEQEND"); pair(8, layer)
    }

    /// Texte centré (horizontalement et verticalement) sur (x, y).
    mutating func text(_ s: String, x: Float, y: Float, height: Float, angle: Float, layer: String) {
        pair(0, "TEXT"); pair(8, layer)
        point(10, x, y, 0)
        pair(40, f3(height))
        pair(1, Self.ascii(s))
        pair(50, f3(angle))
        pair(72, "1")
        point(11, x, y, 0)
        pair(73, "2")
    }

    mutating func face3D(_ a: V3, _ b: V3, _ c: V3, _ d: V3, layer: String) {
        pair(0, "3DFACE"); pair(8, layer)
        point(10, a.x, a.y, a.z)
        point(11, b.x, b.y, b.z)
        point(12, c.x, c.y, c.z)
        point(13, d.x, d.y, d.z)
    }

    mutating func finish() -> String {
        pair(0, "ENDSEC")
        pair(0, "EOF")
        return out
    }

    /// Le DXF R12 n'accepte pas l'UTF-8 : on retire accents et symboles.
    static func ascii(_ s: String) -> String {
        let replaced = s
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: "²", with: "2")
            .replacingOccurrences(of: "³", with: "3")
            .replacingOccurrences(of: "·", with: "-")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        var r = ""
        for scalar in replaced.unicodeScalars {
            if scalar.isASCII && scalar.value >= 32 { r.unicodeScalars.append(scalar) } else { r += "?" }
        }
        return r
    }
}
