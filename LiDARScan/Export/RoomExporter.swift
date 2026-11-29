import Foundation
import ARKit
import RoomPlan
import simd

/// Forme d'une surface RoomPlan (mur, porte, fenêtre, ouverture, sol) en coordonnées monde.
struct SurfaceShape {
    let label: String
    let world: [V3]
    /// Extrémités en plan (X, Z)
    let a: V2
    let b: V2
    let width: Float
    let height: Float
    let bottom: Float
    let top: Float
}

struct ObjectShape {
    let label: String
    let category: String
    let footprint: [V2]
    let dimensions: V3
    let transform: simd_float4x4
}

enum RoomExporter {

    // MARK: - Analyse géométrique

    static func shape(of s: CapturedRoom.Surface, label: String) -> SurfaceShape {
        let t = s.transform
        var local = s.polygonCorners
        var isLocal = true
        if local.count >= 3 {
            // Les coins sont normalement exprimés dans le repère local de la surface (plan z = 0).
            isLocal = local.allSatisfy { abs($0.z) < 0.02 } || local.allSatisfy { abs($0.y) < 0.02 }
        } else {
            let d = s.dimensions
            let w = d.x / 2
            if d.y < 0.001 && d.z > 0.001 {
                let l = d.z / 2
                local = [V3(-w, 0, -l), V3(w, 0, -l), V3(w, 0, l), V3(-w, 0, l)]
            } else {
                let h = d.y / 2
                local = [V3(-w, -h, 0), V3(w, -h, 0), V3(w, h, 0), V3(-w, h, 0)]
            }
        }
        let world = isLocal ? local.map { t.apply($0) } : local
        let c = t.translation
        var ax = t.axisX
        ax.y = 0
        ax = simd_length(ax) < 1e-4 ? V3(1, 0, 0) : simd_normalize(ax)
        let ts = world.map { simd_dot($0 - c, ax) }
        let tMin = ts.min() ?? 0, tMax = ts.max() ?? 0
        let ys = world.map { $0.y }
        let bottom = ys.min() ?? 0, top = ys.max() ?? 0
        let a3 = c + ax * tMin, b3 = c + ax * tMax
        return SurfaceShape(label: label, world: world,
                            a: V2(a3.x, a3.z), b: V2(b3.x, b3.z),
                            width: tMax - tMin, height: top - bottom,
                            bottom: bottom, top: top)
    }

    static let objectNames: [String: String] = [
        "storage": "Rangement", "refrigerator": "Réfrigérateur", "stove": "Cuisinière",
        "bed": "Lit", "sink": "Évier", "washerDryer": "Lave-linge", "toilet": "WC",
        "bathtub": "Baignoire", "oven": "Four", "dishwasher": "Lave-vaisselle",
        "table": "Table", "sofa": "Canapé", "chair": "Chaise", "fireplace": "Cheminée",
        "television": "Télévision", "stairs": "Escalier",
    ]

    static func frenchName(_ category: CapturedRoom.Object.Category) -> String {
        let key = String(describing: category)
        return objectNames[key] ?? key.capitalized
    }

    static func outwardNormal(_ a: V2, _ b: V2, center: V2) -> V2 {
        let d = b - a
        let len = simd_length(d)
        guard len > 1e-5 else { return V2(0, -1) }
        var n = V2(-d.y, d.x) / len
        if simd_dot(n, (a + b) / 2 - center) < 0 { n = -n }
        return n
    }

    static func addDimension(_ plan: inout PlanDrawing, a: V2, b: V2, outward n: V2, offset: Float, text: String) {
        guard simd_length(b - a) > 1e-4 else { return }
        let dir = simd_normalize(b - a)
        let a2 = a + n * offset, b2 = b + n * offset
        plan.add(.line(a + n * 0.05, a2 + n * 0.06, .cotes))
        plan.add(.line(b + n * 0.05, b2 + n * 0.06, .cotes))
        plan.add(.line(a2, b2, .cotes))
        let tick = simd_normalize(dir + n) * 0.06
        plan.add(.line(a2 - tick, a2 + tick, .cotes))
        plan.add(.line(b2 - tick, b2 + tick, .cotes))
        plan.add(.text(text, (a2 + b2) / 2 + n * 0.11, dir, 0.11, .cotes))
    }

    // MARK: - Export complet

    static func export(room: CapturedRoom, meshAnchors: [ARMeshAnchor], name: String, date: Date, folder: URL) throws -> ScanInfo {
        let walls = room.walls.enumerated().map { shape(of: $0.element, label: "M\($0.offset + 1)") }
        let doors = room.doors.enumerated().map { shape(of: $0.element, label: "P\($0.offset + 1)") }
        let windows = room.windows.enumerated().map { shape(of: $0.element, label: "F\($0.offset + 1)") }
        let openings = room.openings.enumerated().map { shape(of: $0.element, label: "O\($0.offset + 1)") }
        let floors = room.floors.enumerated().map { shape(of: $0.element, label: "Sol \($0.offset + 1)") }

        let floorY: Float
        if let minWall = walls.map(\.bottom).min() {
            floorY = minWall
        } else if let f = floors.first, !f.world.isEmpty {
            floorY = f.world.map(\.y).reduce(0, +) / Float(f.world.count)
        } else {
            floorY = 0
        }

        var counters: [String: Int] = [:]
        let objects: [ObjectShape] = room.objects.map { o in
            let cat = frenchName(o.category)
            counters[cat, default: 0] += 1
            let d = o.dimensions / 2
            let corners = [V3(-d.x, -d.y, -d.z), V3(d.x, -d.y, -d.z), V3(d.x, -d.y, d.z), V3(-d.x, -d.y, d.z)]
                .map { Geo.plan(o.transform.apply($0)) }
            return ObjectShape(label: "\(cat) \(counters[cat] ?? 1)", category: cat,
                               footprint: corners, dimensions: o.dimensions, transform: o.transform)
        }

        // --- Résumé chiffré ---
        let perimeter = walls.reduce(Float(0)) { $0 + $1.width }
        let ceiling = walls.map { $0.top - floorY }.max() ?? 0
        let floorArea: Float? = floors.isEmpty ? nil
            : floors.reduce(Float(0)) { $0 + abs(Geo.signedArea($1.world.map(Geo.plan))) }
        let volume = floorArea.map { $0 * ceiling }
        var planPts: [V2] = []
        for w in walls { planPts.append(w.a); planPts.append(w.b) }
        for f in floors { planPts.append(contentsOf: f.world.map { Geo.plan($0) }) }
        var footprint: [Float] = [0, 0]
        if let fx = planPts.map(\.x).min(), let Fx = planPts.map(\.x).max(),
           let fz = planPts.map(\.y).min(), let Fz = planPts.map(\.y).max() {
            footprint = [Fx - fx, Fz - fz]
        }

        func dims(_ list: [SurfaceShape], _ cat: String, sill: Bool) -> [Dimension] {
            list.map { Dimension(label: $0.label, category: cat, width: $0.width, height: $0.height,
                                 depth: nil, sillHeight: sill ? max(0, $0.bottom - floorY) : nil) }
        }
        let summary = RoomSummary(
            floorArea: floorArea, perimeter: perimeter, ceilingHeight: ceiling, volume: volume,
            footprint: footprint,
            walls: dims(walls, "Mur", sill: false),
            doors: dims(doors, "Porte", sill: false),
            windows: dims(windows, "Fenêtre", sill: true),
            openings: dims(openings, "Ouverture", sill: true),
            objects: objects.map { Dimension(label: $0.label, category: $0.category, width: $0.dimensions.x,
                                             height: $0.dimensions.y, depth: $0.dimensions.z, sillHeight: nil) })

        // --- Plan coté 2D ---
        var plan = PlanDrawing()
        for f in floors { plan.add(.polygon(f.world.map(Geo.plan), .sol)) }
        for o in objects {
            plan.add(.polygon(o.footprint, .mobilier))
            plan.add(.text(o.label, Geo.centroid(o.footprint), V2(1, 0), 0.09, .mobilier))
        }
        for w in walls { plan.add(.line(w.a, w.b, .murs)) }
        for o in openings { plan.add(.line(o.a, o.b, .ouvertures)) }
        for d in doors { plan.add(.line(d.a, d.b, .portes)) }
        for f in windows { plan.add(.line(f.a, f.b, .fenetres)) }

        let center = Geo.centroid(walls.map { ($0.a + $0.b) / 2 })
        for w in walls where w.width > 0.05 {
            let n = outwardNormal(w.a, w.b, center: center)
            addDimension(&plan, a: w.a, b: w.b, outward: n, offset: 0.4, text: "\(w.label) : \(Fmt.num(w.width))")
        }
        var labelled: [(SurfaceShape, PlanLayer, Bool)] = []
        for d in doors { labelled.append((d, PlanLayer.portes, false)) }
        for f in windows { labelled.append((f, PlanLayer.fenetres, true)) }
        for o in openings { labelled.append((o, PlanLayer.ouvertures, true)) }
        for (s, layer, showSill) in labelled {
            let n = outwardNormal(s.a, s.b, center: center)
            var txt = "\(s.label) \(Fmt.num(s.width))×\(Fmt.num(s.height))"
            let sill = s.bottom - floorY
            if showSill && sill > 0.05 { txt += " (all. \(Fmt.num(sill)))" }
            plan.add(.text(txt, (s.a + s.b) / 2 - n * 0.25, s.b - s.a, 0.085, layer))
        }

        // --- Modèle 3D ---
        var mesh = MeshBuilder()
        for f in floors { mesh.addPlanarPrism(name: f.label, material: .sol, outline: f.world, thickness: 0.02) }
        for w in walls { mesh.addPlanarPrism(name: w.label, material: .mur, outline: w.world, thickness: 0.10) }
        for d in doors { mesh.addPlanarPrism(name: d.label, material: .porte, outline: d.world, thickness: 0.14) }
        for f in windows { mesh.addPlanarPrism(name: f.label, material: .fenetre, outline: f.world, thickness: 0.14) }
        for o in openings { mesh.addPlanarPrism(name: o.label, material: .ouverture, outline: o.world, thickness: 0.14) }
        for o in objects { mesh.addBox(name: o.label, material: .mobilier, transform: o.transform, dimensions: o.dimensions) }

        // --- Écriture des fichiers ---
        func write(_ text: String, _ file: String) throws {
            try text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }

        var header = ["LiDAR Scan - \(name)", "Date : \(Fmt.date.string(from: date))",
                      "Unites : metres, axe Y vers le haut"]
        if let a = floorArea { header.append("Surface au sol : \(Fmt.num(a)) m2") }
        header.append("Hauteur sous plafond : \(Fmt.num(ceiling)) m")
        try write(mesh.obj(mtlFileName: "modele_3d.mtl", header: header), "modele_3d.obj")
        try write(mesh.mtl(), "modele_3d.mtl")
        try write(mesh.dxf3D(), "modele_3d.dxf")
        try write(plan.dxf(title: name), "plan_cote.dxf")
        let svg = plan.svg()
        try write(svg, "plan_cote.svg")
        try write(csv(name: name, date: date, summary: summary), "cotes.csv")
        try JSONEncoder.scan.encode(summary).write(to: folder.appendingPathComponent("cotes.json"))

        // Export natif Apple (USDZ) + données brutes RoomPlan
        try? room.export(to: folder.appendingPathComponent("modele_3d.usdz"), exportOptions: .parametric)
        if let raw = try? JSONEncoder().encode(room) {
            try? raw.write(to: folder.appendingPathComponent("roomplan_brut.json"))
        }
        if !meshAnchors.isEmpty {
            _ = try? MeshExporter.writeOBJ(anchors: meshAnchors, to: folder.appendingPathComponent("maillage_brut.obj"),
                                          title: name)
        }

        let fileNames = ScanStore.files(in: folder).map(\.lastPathComponent) + ["rapport.html"]
        try write(ReportBuilder.html(name: name, date: date, summary: summary, svg: svg, files: fileNames), "rapport.html")

        return ScanInfo(name: name, date: date, kind: .room, room: summary, mesh: nil)
    }

    // MARK: - CSV (Excel français : séparateur « ; », virgule décimale)

    static func csv(name: String, date: Date, summary r: RoomSummary) -> String {
        var lines: [String] = []
        lines.append("Pièce;\(name)")
        lines.append("Date;\(Fmt.date.string(from: date))")
        if let a = r.floorArea { lines.append("Surface au sol (m²);\(Fmt.num(a))") }
        lines.append("Périmètre des murs (m);\(Fmt.num(r.perimeter))")
        lines.append("Hauteur sous plafond (m);\(Fmt.num(r.ceilingHeight))")
        if let v = r.volume { lines.append("Volume (m³);\(Fmt.num(v))") }
        if r.footprint.count == 2 { lines.append("Emprise (m);\(Fmt.num(r.footprint[0])) x \(Fmt.num(r.footprint[1]))") }
        lines.append("")
        lines.append("Type;Repère;Largeur (m);Hauteur (m);Profondeur (m);Allège (m)")
        for d in r.walls + r.doors + r.windows + r.openings + r.objects {
            lines.append([d.category, d.label, Fmt.num(d.width), Fmt.num(d.height),
                          d.depth.map { Fmt.num($0) } ?? "", d.sillHeight.map { Fmt.num($0) } ?? ""]
                .joined(separator: ";"))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
