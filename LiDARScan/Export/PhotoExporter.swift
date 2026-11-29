import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Convertit les photos HEIC d'Object Capture en JPEG (qualité maximale, EXIF conservé : focale, appareil…)
/// pour les logiciels de photogrammétrie sur PC (COLMAP, OpenMVS, Meshroom, RealityScan, Metashape).
enum PhotoExporter {
    static let jpegFolderName = "Photos_JPEG"

    static func jpegFolder(_ folder: URL) -> URL {
        folder.appendingPathComponent(jpegFolderName, isDirectory: true)
    }

    static func exportJPEG(scanFolder: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> Int {
        let sources = ObjectReconstructor.photoURLs(in: scanFolder)
        let dest = jpegFolder(scanFolder)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        var written = 0
        for (i, url) in sources.enumerated() {
            let out = dest.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".jpg")
            if url.pathExtension.lowercased() == "jpg" || url.pathExtension.lowercased() == "jpeg" {
                try FileManager.default.copyItem(at: url, to: out)
                written += 1
            } else if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
                CGImageDestinationAddImageFromSource(dst, src, 0, options as CFDictionary)
                if CGImageDestinationFinalize(dst) { written += 1 }
            }
            await progress(Double(i + 1) / Double(max(sources.count, 1)))
        }
        return written
    }
}
