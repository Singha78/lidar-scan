import Foundation
import simd

enum PlanLayer: String, CaseIterable {
    case sol = "SOL"
    case mobilier = "MOBILIER"
    case murs = "MURS"
    case ouvertures = "OUVERTURES"
    case portes = "PORTES"
    case fenetres = "FENETRES"
    case cotes = "COTES"
    case textes = "TEXTES"

    var dxfColor: Int {
        switch self {
        case .sol: return 8
        case .mobilier: return 4
        case .murs: return 7
        case .ouvertures: return 40
        case .portes: return 30
        case .fenetres: return 5
        case .cotes: return 1
        case .textes: return 3
        }
    }

    /// (trait, épaisseur px, remplissage, pointillés)
    var svgStyle: (stroke: String, width: Float, fill: String, dash: String?) {
        switch self {
        case .sol: return ("#c9c9c4", 1, "#f1f0ec", nil)
        case .mobilier: return ("#3b6fb6", 1.5, "#dce8f7", nil)
        case .murs: return ("#222222", 7, "none", nil)
        case .ouvertures: return ("#e8902a", 7, "none", "8,5")
        case .portes: return ("#93603a", 9, "none", nil)
        case .fenetres: return ("#3d9be0", 9, "none", nil)
        case .cotes: return ("#c0392b", 1.2, "none", nil)
        case .textes: return ("#1d6b3a", 1, "none", nil)
        }
    }

    var textColor: String {
        switch self {
        case .cotes: return "#c0392b"
        case .mobilier: return "#2c5a99"
        case .portes: return "#7a4c2a"
        case .fenetres: return "#1f6fb0"
        default: return "#333333"
        }
    }
}

enum PlanPrim {
    case line(V2, V2, PlanLayer)
    case polygon([V2], PlanLayer)
    /// texte, position, direction de lecture, hauteur (m), calque
    case text(String, V2, V2, Float, PlanLayer)
}

/// Plan 2D en coordonnées (X, Z) monde, en mètres. Rendu en SVG et en DXF.
struct PlanDrawing {
    var prims: [PlanPrim] = []

    mutating func add(_ p: PlanPrim) { prims.append(p) }

    var bounds: (min: V2, max: V2) {
        var mn = V2(repeating: .greatestFiniteMagnitude)
        var mx = V2(repeating: -.greatestFiniteMagnitude)
        func eat(_ p: V2) { mn = simd_min(mn, p); mx = simd_max(mx, p) }
        for p in prims {
            switch p {
            case let .line(a, b, _): eat(a); eat(b)
            case let .polygon(pts, _): pts.forEach(eat)
            case let .text(_, at, _, _, _): eat(at)
            }
        }
        if mn.x > mx.x { return (V2(0, 0), V2(1, 1)) }
        return (mn, mx)
    }

    // MARK: SVG

    func svg(pxPerMeter s: Float = 100, margin m: Float = 0.9) -> String {
        let (mn, mx) = bounds
        let w = (mx.x - mn.x + 2 * m) * s
        let h = (mx.y - mn.y + 2 * m) * s + 40
        func P(_ p: V2) -> (Float, Float) { ((p.x - mn.x + m) * s, (p.y - mn.y + m) * s) }
        func n(_ v: Float) -> String { String(format: "%.1f", v) }

        var out = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(n(w)) \(n(h))\" width=\"\(n(w))\" height=\"\(n(h))\" font-family=\"Helvetica, Arial, sans-serif\">\n"
        out += "<rect x=\"0\" y=\"0\" width=\"\(n(w))\" height=\"\(n(h))\" fill=\"#ffffff\"/>\n"

        for layer in PlanLayer.allCases {
            let st = layer.svgStyle
            let dash = st.dash.map { " stroke-dasharray=\"\($0)\"" } ?? ""
            for prim in prims {
                switch prim {
                case let .polygon(pts, l) where l == layer:
                    let ps = pts.map { P($0) }.map { "\(n($0.0)),\(n($0.1))" }.joined(separator: " ")
                    out += "<polygon points=\"\(ps)\" fill=\"\(st.fill)\" stroke=\"\(st.stroke)\" stroke-width=\"\(n(st.width))\"\(dash)/>\n"
                case let .line(a, b, l) where l == layer:
                    let pa = P(a), pb = P(b)
                    out += "<line x1=\"\(n(pa.0))\" y1=\"\(n(pa.1))\" x2=\"\(n(pb.0))\" y2=\"\(n(pb.1))\" stroke=\"\(st.stroke)\" stroke-width=\"\(n(st.width))\" stroke-linecap=\"butt\"\(dash)/>\n"
                default:
                    break
                }
            }
        }
        for prim in prims {
            if case let .text(str, at, dir, size, layer) = prim {
                let p = P(at)
                let angle = Geo.readableAngle(dir.x, dir.y)
                out += "<text x=\"\(n(p.0))\" y=\"\(n(p.1))\" font-size=\"\(n(size * s))\" fill=\"\(layer.textColor)\" text-anchor=\"middle\" dominant-baseline=\"middle\" transform=\"rotate(\(n(angle)) \(n(p.0)) \(n(p.1)))\">\(Self.xml(str))</text>\n"
            }
        }
        // Échelle 1 m
        let y0 = h - 22
        out += "<line x1=\"20\" y1=\"\(n(y0))\" x2=\"\(n(20 + s))\" y2=\"\(n(y0))\" stroke=\"#000\" stroke-width=\"3\"/>\n"
        out += "<line x1=\"20\" y1=\"\(n(y0 - 6))\" x2=\"20\" y2=\"\(n(y0 + 6))\" stroke=\"#000\" stroke-width=\"2\"/>\n"
        out += "<line x1=\"\(n(20 + s))\" y1=\"\(n(y0 - 6))\" x2=\"\(n(20 + s))\" y2=\"\(n(y0 + 6))\" stroke=\"#000\" stroke-width=\"2\"/>\n"
        out += "<text x=\"\(n(28 + s))\" y=\"\(n(y0))\" font-size=\"13\" dominant-baseline=\"middle\">1 m</text>\n"
        out += "</svg>\n"
        return out
    }

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: DXF (millimètres, Y vers le haut)

    func dxf(title: String) -> String {
        var w = DXFWriter(layers: PlanLayer.allCases.map { (name: $0.rawValue, color: $0.dxfColor) })
        func C(_ p: V2) -> (Float, Float) { (p.x * 1000, -p.y * 1000) }
        for prim in prims {
            switch prim {
            case let .line(a, b, l):
                let pa = C(a), pb = C(b)
                w.line(pa.0, pa.1, pb.0, pb.1, layer: l.rawValue)
            case let .polygon(pts, l):
                w.polyline(pts.map(C), closed: true, layer: l.rawValue)
            case let .text(str, at, dir, size, l):
                let p = C(at)
                w.text(str, x: p.0, y: p.1, height: size * 1000 * 0.8,
                       angle: Geo.readableAngle(dir.x, -dir.y), layer: l.rawValue)
            }
        }
        let (mn, _) = bounds
        let t = C(V2(mn.x, mn.y - 0.6))
        w.text("\(title) - unites : mm", x: t.0 + 1500, y: t.1, height: 150, angle: 0, layer: PlanLayer.textes.rawValue)
        return w.finish()
    }
}
