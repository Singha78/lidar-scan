import Foundation

/// Rapport HTML autonome (plan coté + tableaux), à ouvrir dans n'importe quel navigateur sur PC.
enum ReportBuilder {

    static func html(name: String, date: Date, summary r: RoomSummary, svg: String, files: [String]) -> String {
        let e = PlanDrawing.xml
        var cards: [(String, String)] = []
        if let a = r.floorArea { cards.append(("Surface au sol", Fmt.m2(a))) }
        cards.append(("Hauteur sous plafond", Fmt.m(r.ceilingHeight)))
        cards.append(("Périmètre des murs", Fmt.m(r.perimeter)))
        if let v = r.volume { cards.append(("Volume", Fmt.m3(v))) }
        if r.footprint.count == 2 {
            cards.append(("Emprise", "\(Fmt.num(r.footprint[0])) × \(Fmt.num(r.footprint[1])) m"))
        }

        func table(_ title: String, _ items: [Dimension], depth: Bool, sill: Bool) -> String {
            guard !items.isEmpty else { return "" }
            var s = "<h2>\(e(title))</h2><table><tr><th>Repère</th><th>Largeur</th><th>Hauteur</th>"
            if depth { s += "<th>Profondeur</th>" }
            if sill { s += "<th>Allège</th>" }
            s += "</tr>"
            for d in items {
                s += "<tr><td>\(e(d.label))</td><td>\(Fmt.m(d.width))</td><td>\(Fmt.m(d.height))</td>"
                if depth { s += "<td>\(d.depth.map(Fmt.m) ?? "–")</td>" }
                if sill { s += "<td>\(d.sillHeight.map(Fmt.m) ?? "–")</td>" }
                s += "</tr>"
            }
            return s + "</table>"
        }

        let fileList = files.sorted().map { "<li><a href=\"\(e($0))\">\(e($0))</a> – \(e(describe(file: $0)))</li>" }.joined()

        return """
        <!doctype html>
        <html lang="fr"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(e(name)) – relevé LiDAR</title>
        <style>
        body{font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;margin:0;background:#f5f5f2;color:#1c1c1c}
        main{max-width:1100px;margin:0 auto;padding:24px 16px 48px}
        h1{margin:0 0 4px;font-size:28px} h2{margin:32px 0 10px;font-size:19px}
        .date{color:#666;margin:0 0 20px}
        .cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px}
        .card{background:#fff;border-radius:12px;padding:14px 16px;box-shadow:0 1px 3px rgba(0,0,0,.08)}
        .card b{display:block;font-size:22px;margin-top:4px}
        .card span{color:#666;font-size:13px}
        .plan{background:#fff;border-radius:12px;padding:8px;margin-top:20px;box-shadow:0 1px 3px rgba(0,0,0,.08);overflow:auto}
        .plan svg{width:100%;height:auto;display:block}
        table{border-collapse:collapse;width:100%;background:#fff;border-radius:12px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.08)}
        th,td{padding:8px 12px;text-align:left;border-bottom:1px solid #eee;font-variant-numeric:tabular-nums}
        th{background:#fafaf7;font-weight:600;font-size:14px}
        li{margin:4px 0} a{color:#1f6fb0}
        .note{color:#666;font-size:13px;margin-top:28px}
        </style></head><body><main>
        <h1>\(e(name))</h1>
        <p class="date">Relevé LiDAR du \(e(Fmt.date.string(from: date)))</p>
        <div class="cards">\(cards.map { "<div class=\"card\"><span>\(e($0.0))</span><b>\($0.1)</b></div>" }.joined())</div>
        <div class="plan">\(svg)</div>
        \(table("Murs", r.walls, depth: false, sill: false))
        \(table("Portes", r.doors, depth: false, sill: false))
        \(table("Fenêtres", r.windows, depth: false, sill: true))
        \(table("Ouvertures", r.openings, depth: false, sill: true))
        \(table("Mobilier détecté", r.objects, depth: true, sill: false))
        <h2>Fichiers</h2><ul>\(fileList)</ul>
        <p class="note">Mesures issues d'Apple RoomPlan (précision typique de l'ordre de 1 à 3 cm selon les conditions).
        Vérifiez les cotes critiques au mètre ruban avant toute commande ou travaux.</p>
        </main></body></html>
        """
    }

    static func describe(file: String) -> String {
        switch (file as NSString).pathExtension.lowercased() {
        case "obj":
            if file.hasPrefix("maillage") { return "maillage brut LiDAR (Blender, MeshLab, CloudCompare)" }
            if file.contains("_mm") { return "modèle 3D en mm, Y vers le haut (Blender, MeshLab, CloudCompare)" }
            return "modèle 3D (Blender, SketchUp, Fusion 360, Visionneuse 3D)"
        case "stl": return "modèle 3D en mm, Z vers le haut (Fusion 360, FreeCAD, impression 3D)"
        case "txt": return "mode d'emploi pour le PC"
        case "mtl": return "couleurs du modèle OBJ (à garder à côté du .obj)"
        case "usdz": return "modèle 3D Apple / Blender"
        case "dxf": return file.hasPrefix("plan") ? "plan 2D coté en mm (AutoCAD, LibreCAD, FreeCAD)" : "modèle 3D en mm (AutoCAD, BricsCAD)"
        case "svg": return "plan coté (navigateur, Inkscape, Illustrator)"
        case "csv": return "tableau des cotes (Excel)"
        case "json": return "données brutes"
        case "html": return "ce rapport"
        default: return ""
        }
    }
}
