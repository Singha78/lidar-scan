import Foundation
import ModelIO
import RealityKit
import simd

/// Reconstruction 3D d'un objet à partir des photos Object Capture, directement sur l'iPhone.
/// Produit : modele.usdz (texturé), modele_mm.stl et modele_mm.obj (géométrie, en millimètres).
enum ObjectReconstructor {
    static let photosFolderName = "Photos"
    static let markerName = "reconstruction_en_cours.txt"

    enum Failure: LocalizedError {
        case unsupported, notEnoughPhotos(Int), noMesh

        var errorDescription: String? {
            switch self {
            case .unsupported: return "La reconstruction 3D n'est pas disponible sur cet appareil."
            case .notEnoughPhotos(let n): return "Pas assez de photos (\(n)). Il en faut au moins 20, idéalement plus de 80."
            case .noMesh: return "Aucun maillage n'a pu être calculé à partir des photos."
            }
        }
    }

    static func photosFolder(_ folder: URL) -> URL {
        folder.appendingPathComponent(photosFolderName, isDirectory: true)
    }

    static func photoURLs(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: photosFolder(folder), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func photoCount(in folder: URL) -> Int { photoURLs(in: folder).count }

    static func run(folder: URL, checkpoint: URL?, info: ScanInfo,
                    progress: @escaping @MainActor (Double, String) -> Void) async throws -> ScanInfo {
        guard PhotogrammetrySession.isSupported else { throw Failure.unsupported }
        let count = photoCount(in: folder)
        guard count >= 20 else { throw Failure.notEnoughPhotos(count) }

        // Si un essai précédent a planté en qualité moyenne (mémoire), on passe directement en qualité réduite.
        let marker = folder.appendingPathComponent(markerName)
        let previous = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
        var levels: [(PhotogrammetrySession.Request.Detail, String)] = [(.medium, "medium"), (.reduced, "reduced")]
        if previous.contains("medium") { levels.removeFirst() }

        let usdz = folder.appendingPathComponent("modele.usdz")
        var bounds: BoundingBox?
        var usedLevel: String?
        var lastError: Error?

        for (detail, label) in levels {
            try? label.write(to: marker, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: usdz)
            let title = label == "medium" ? "qualité moyenne" : "qualité réduite"
            await progress(0, "Calcul du modèle 3D (\(title))…")
            do {
                var config = PhotogrammetrySession.Configuration()
                if let checkpoint { config.checkpointDirectory = checkpoint }
                config.sampleOrdering = .sequential
                config.featureSensitivity = .high
                config.isObjectMaskingEnabled = true
                let session = try PhotogrammetrySession(input: photosFolder(folder), configuration: config)
                try session.process(requests: [.modelFile(url: usdz, detail: detail), .bounds])
                var requestFailure: Error?
                for try await output in session.outputs {
                    switch output {
                    case .requestProgress(_, fractionComplete: let fraction):
                        await progress(fraction, "Calcul du modèle 3D (\(title))…")
                    case .requestComplete(_, let result):
                        if case .bounds(let b) = result { bounds = b }
                    case .requestError(let request, let error):
                        if case .modelFile = request { requestFailure = error }
                    default:
                        break
                    }
                }
                if let requestFailure { throw requestFailure }
                guard FileManager.default.fileExists(atPath: usdz.path) else { throw Failure.noMesh }
                usedLevel = label
                break
            } catch {
                lastError = error
            }
        }
        guard let usedLevel else { throw lastError ?? Failure.noMesh }
        try? FileManager.default.removeItem(at: marker)
        if let checkpoint { try? FileManager.default.removeItem(at: checkpoint) }

        await progress(1, "Conversion en STL et OBJ (millimètres)…")
        let expected = bounds.map { max($0.extents.x, $0.extents.y, $0.extents.z) }
        let result = try await Task.detached(priority: .userInitiated) { () throws -> ObjectSummary in
            var mesh = try MeshConverter.load(usdz: usdz)
            MeshConverter.normalize(&mesh, expectedMaxExtentMeters: expected)
            try MeshConverter.writeSTL(mesh, to: folder.appendingPathComponent("modele_mm.stl"))
            try MeshConverter.writeOBJ(mesh, to: folder.appendingPathComponent("modele_mm.obj"), title: info.name)
            let size = mesh.extents * 1000
            return ObjectSummary(photoCount: count, passes: info.object?.passes,
                                 sizeMM: [size.x, size.y, size.z],
                                 vertexCount: mesh.vertices.count, faceCount: mesh.triangles.count,
                                 detail: usedLevel)
        }.value

        var newInfo = info
        newInfo.object = result
        try ScanStore.writeInfo(newInfo, to: folder)
        try? readme(for: newInfo).write(to: folder.appendingPathComponent("LISEZMOI_PC.txt"), atomically: true, encoding: .utf8)
        return newInfo
    }

    static func readme(for info: ScanInfo) -> String {
        var s = """
        LiDAR Scan - objet : \(info.name)
        Date : \(Fmt.date.string(from: info.date))

        FICHIERS
        - modele_mm.stl : géométrie en MILLIMÈTRES, axe Z vers le haut (Fusion 360, FreeCAD, slicers d'impression 3D).
        - modele_mm.obj : géométrie en MILLIMÈTRES, axe Y vers le haut (Blender, MeshLab, CloudCompare, visionneuse).
        - modele.usdz   : modèle texturé (couleurs réelles), en mètres (Blender, aperçu iPhone).
        - Photos/       : photos HEIC d'origine (avec profondeur LiDAR).
        - Photos_JPEG/  : photos JPEG pour la reconstruction sur PC (bouton « Préparer les photos JPEG » dans l'app).

        """
        if let o = info.object, let sz = o.sizeMM, sz.count == 3 {
            s += "DIMENSIONS (boîte englobante) : \(Fmt.mm(sz[0])) × \(Fmt.mm(sz[2])) × \(Fmt.mm(sz[1])) (hauteur)\n"
            s += "Photos : \(o.photoCount) · triangles : \(o.faceCount ?? 0) · calcul iPhone : \(o.detail ?? "?")\n\n"
        }
        s += """
        PRÉCISION
        Le modèle calculé sur l'iPhone est à l'échelle réelle (grâce au LiDAR) avec une précision de l'ordre
        du millimètre. Vérifiez toujours une cote connue au pied à coulisse et comparez.

        ALLER PLUS LOIN SUR PC (beaucoup plus de détails)
        1. Dans l'app : fiche du scan > « Préparer les photos JPEG pour le PC », puis téléchargez Photos_JPEG.
        2. Sur le PC : lancez PC\\reconstruire.ps1 (COLMAP + OpenMVS, gratuit, fonctionne sans carte NVIDIA).
        3. Ouvrez le résultat dans PC\\visionneuse.html, outil « Échelle » : cliquez deux repères de la mire
           (PC\\mire_echelle.html, imprimée à 100 %) et saisissez la distance réelle. Exportez ensuite en STL (mm).

        """
        return s
    }
}

// MARK: - Maillage triangulé simple

struct TriMesh {
    var vertices: [V3]
    var triangles: [SIMD3<UInt32>]

    var bounds: (min: V3, max: V3) {
        var mn = V3(repeating: .greatestFiniteMagnitude), mx = V3(repeating: -.greatestFiniteMagnitude)
        for v in vertices { mn = simd_min(mn, v); mx = simd_max(mx, v) }
        return vertices.isEmpty ? (V3(repeating: 0), V3(repeating: 0)) : (mn, mx)
    }

    var extents: V3 { let b = bounds; return b.max - b.min }
}

enum MeshConverter {

    /// Lit toutes les géométries d'un USDZ (positions monde, triangles).
    static func load(usdz: URL) throws -> TriMesh {
        let asset = MDLAsset(url: usdz)
        var mesh = TriMesh(vertices: [], triangles: [])
        for object in asset.childObjects(of: MDLMesh.self) {
            guard let m = object as? MDLMesh,
                  let attr = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3)
            else { continue }
            let transform = MDLTransform.globalTransform(with: m, atTime: 0)
            let base = UInt32(mesh.vertices.count)
            mesh.vertices.reserveCapacity(mesh.vertices.count + m.vertexCount)
            for i in 0..<m.vertexCount {
                let p = attr.dataStart.advanced(by: i * attr.stride).assumingMemoryBound(to: Float.self)
                mesh.vertices.append(transform.apply(V3(p[0], p[1], p[2])))
            }
            let submeshes = (m.submeshes as? [MDLSubmesh]) ?? []
            for sub in submeshes where sub.geometryType == .triangles {
                let map = sub.indexBuffer.map()
                let bytes = map.bytes
                let indexType = sub.indexType
                func index(_ i: Int) -> UInt32 {
                    switch indexType {
                    case .uInt8: return UInt32(bytes.load(fromByteOffset: i, as: UInt8.self))
                    case .uInt16: return UInt32(bytes.load(fromByteOffset: i * 2, as: UInt16.self))
                    default: return bytes.load(fromByteOffset: i * 4, as: UInt32.self)
                    }
                }
                var t = 0
                while t + 2 < sub.indexCount {
                    mesh.triangles.append(SIMD3(base + index(t), base + index(t + 1), base + index(t + 2)))
                    t += 3
                }
                withExtendedLifetime(map) {}
            }
        }
        guard !mesh.triangles.isEmpty else { throw ObjectReconstructor.Failure.noMesh }
        return mesh
    }

    /// Met le modèle en mètres (corrige un éventuel facteur d'unité du USDZ),
    /// le centre en X/Z et le pose sur Y = 0.
    static func normalize(_ mesh: inout TriMesh, expectedMaxExtentMeters: Float?) {
        let b = mesh.bounds
        let ext = b.max - b.min
        let maxExt = max(ext.x, ext.y, ext.z)
        guard maxExt > 0 else { return }
        var scale: Float = 1
        if let e = expectedMaxExtentMeters, e > 0 {
            let r = e / maxExt
            if r < 0.5 || r > 2 { scale = pow(10, log10(r).rounded()) }
        } else if maxExt > 20 {
            scale = 0.01
        }
        let offset = V3((b.min.x + b.max.x) / 2, b.min.y, (b.min.z + b.max.z) / 2)
        for i in mesh.vertices.indices {
            mesh.vertices[i] = (mesh.vertices[i] - offset) * scale
        }
    }

    /// STL binaire en millimètres, axe Z vers le haut.
    static func writeSTL(_ mesh: TriMesh, to url: URL) throws {
        func cad(_ p: V3) -> V3 { V3(p.x, -p.z, p.y) * 1000 }
        var data = Data(capacity: 84 + mesh.triangles.count * 50)
        var header = Data("LiDAR Scan - millimetres, Z vers le haut".utf8)
        header.count = 80
        data.append(header)
        func appendU32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func appendF(_ f: Float) { var x = f.bitPattern.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        appendU32(UInt32(mesh.triangles.count))
        for t in mesh.triangles {
            let a = cad(mesh.vertices[Int(t.x)]), b = cad(mesh.vertices[Int(t.y)]), c = cad(mesh.vertices[Int(t.z)])
            var n = simd_cross(b - a, c - a)
            let len = simd_length(n)
            n = len > 0 ? n / len : V3(0, 0, 1)
            for v in [n, a, b, c] { appendF(v.x); appendF(v.y); appendF(v.z) }
            data.append(contentsOf: [0, 0])
        }
        try data.write(to: url, options: .atomic)
    }

    /// OBJ en millimètres, axe Y vers le haut.
    static func writeOBJ(_ mesh: TriMesh, to url: URL, title: String) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buffer = "# LiDAR Scan - objet - \(DXFWriter.ascii(title))\n# Unites : millimetres, axe Y vers le haut\no objet\n"
        func flushIfNeeded(force: Bool = false) throws {
            if force || buffer.utf8.count > (1 << 20) {
                try handle.write(contentsOf: Data(buffer.utf8))
                buffer.removeAll(keepingCapacity: true)
            }
        }
        for v in mesh.vertices {
            let p = v * 1000
            buffer += "v \(f3(p.x)) \(f3(p.y)) \(f3(p.z))\n"
            try flushIfNeeded()
        }
        for t in mesh.triangles {
            buffer += "f \(t.x + 1) \(t.y + 1) \(t.z + 1)\n"
            try flushIfNeeded()
        }
        try flushIfNeeded(force: true)
    }
}
