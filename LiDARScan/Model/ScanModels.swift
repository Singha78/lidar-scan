import Foundation

enum ScanKind: String, Codable {
    case room = "piece"
    case mesh = "maillage"
    case object = "objet"
}

/// Résultat d'un scan d'objet (photogrammétrie Apple Object Capture).
struct ObjectSummary: Codable, Hashable {
    var photoCount: Int
    var passes: Int?
    /// Dimensions de la boîte englobante en millimètres [X, Y (hauteur), Z].
    var sizeMM: [Float]?
    var vertexCount: Int?
    var faceCount: Int?
    /// Niveau de détail utilisé sur l'iPhone ("medium" ou "reduced").
    var detail: String?
}

/// Une cote d'un élément (mur, porte, fenêtre, objet). Toutes les valeurs sont en mètres.
struct Dimension: Codable, Hashable, Identifiable {
    var id: String { label }
    var label: String
    var category: String
    var width: Float
    var height: Float
    var depth: Float?
    var sillHeight: Float?
}

struct RoomSummary: Codable, Hashable {
    var floorArea: Float?
    var perimeter: Float
    var ceilingHeight: Float
    var volume: Float?
    /// Emprise au sol [X, Z] en mètres.
    var footprint: [Float]
    var walls: [Dimension]
    var doors: [Dimension]
    var windows: [Dimension]
    var openings: [Dimension]
    var objects: [Dimension]
}

struct MeshSummary: Codable, Hashable {
    var vertexCount: Int
    var faceCount: Int
    /// Taille de la boîte englobante [X, Y (hauteur), Z] en mètres.
    var size: [Float]
}

struct ScanInfo: Codable, Hashable {
    var name: String
    var date: Date
    var kind: ScanKind
    var room: RoomSummary?
    var mesh: MeshSummary?
    var object: ObjectSummary? = nil
}

struct ScanItem: Identifiable, Hashable {
    var id: String { folder.lastPathComponent }
    let folder: URL
    let info: ScanInfo
}

enum Fmt {
    /// Nombre au format français : 3,45
    static func num(_ v: Float, _ digits: Int = 2) -> String {
        String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",")
    }
    static func m(_ v: Float) -> String { num(v) + " m" }
    static func mm(_ v: Float) -> String { num(v, 1) + " mm" }
    static func m2(_ v: Float) -> String { num(v) + " m²" }
    static func m3(_ v: Float) -> String { num(v) + " m³" }

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func describe(_ d: Dimension) -> String {
        var s = "L \(num(d.width)) × H \(num(d.height))"
        if let p = d.depth { s += " × P \(num(p))" }
        if let a = d.sillHeight, a > 0.05 { s += " · allège \(num(a))" }
        return s + " m"
    }

    static func fileSize(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

extension JSONEncoder {
    static var scan: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var scan: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
