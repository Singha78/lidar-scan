import Foundation

/// Gère les dossiers de scans dans Documents/Scans (visible dans l'app Fichiers
/// et dans le partage de fichiers iTunes / Appareils Apple sur PC).
final class ScanStore: ObservableObject {
    @Published private(set) var scans: [ScanItem] = []

    static var rootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Scans", isDirectory: true)
    }

    init() {
        try? FileManager.default.createDirectory(at: Self.rootURL, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        scans = Self.loadAll()
    }

    static func loadAll() -> [ScanItem] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap(load(folder:)).sorted { $0.info.date > $1.info.date }
    }

    static func load(folder: URL) -> ScanItem? {
        let url = folder.appendingPathComponent("info.json")
        guard let data = try? Data(contentsOf: url),
              let info = try? JSONDecoder.scan.decode(ScanInfo.self, from: data) else { return nil }
        return ScanItem(folder: folder, info: info)
    }

    func delete(_ item: ScanItem) {
        try? FileManager.default.removeItem(at: item.folder)
        reload()
    }

    static func makeFolder(name: String, date: Date) throws -> URL {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let folder = rootURL.appendingPathComponent("\(df.string(from: date))_\(sanitize(name))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Nom de fichier ASCII sûr (pour Windows, le Wi-Fi et les logiciels de CAO).
    static func sanitize(_ s: String) -> String {
        let folded = s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        var out = ""
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                out.unicodeScalars.append(scalar)
            } else if !out.hasSuffix("_") {
                out += "_"
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return out.isEmpty ? "scan" : String(out.prefix(40))
    }

    static func writeInfo(_ info: ScanInfo, to folder: URL) throws {
        let data = try JSONEncoder.scan.encode(info)
        try data.write(to: folder.appendingPathComponent("info.json"), options: .atomic)
    }

    static func files(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

enum Zipper {
    /// Crée un .zip du dossier (API système, sans dépendance externe).
    static func zip(folder: URL) throws -> URL {
        var coordinatorError: NSError?
        var copyError: Error?
        var result: URL?
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(folder.lastPathComponent + ".zip")
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [.forUploading], error: &coordinatorError) { zipURL in
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: zipURL, to: dest)
                result = dest
            } catch {
                copyError = error
            }
        }
        if let e = coordinatorError { throw e }
        if let e = copyError { throw e }
        guard let url = result else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}
