import SwiftUI
import QuickLook
import WebKit

struct ScanDetailView: View {
    let scan: ScanItem

    @State private var files: [URL] = []
    @State private var previewURL: URL?
    @State private var zipURL: URL?
    @State private var zipFailed = false
    @State private var planHTML: String?

    var body: some View {
        List {
            if let html = planHTML {
                Section("Plan coté") {
                    HTMLView(html: html)
                        .frame(height: 380)
                        .listRowInsets(EdgeInsets())
                }
            }

            if let r = scan.info.room {
                Section("Résumé") {
                    if let a = r.floorArea { LabeledContent("Surface au sol", value: Fmt.m2(a)) }
                    LabeledContent("Hauteur sous plafond", value: Fmt.m(r.ceilingHeight))
                    LabeledContent("Périmètre des murs", value: Fmt.m(r.perimeter))
                    if let v = r.volume { LabeledContent("Volume", value: Fmt.m3(v)) }
                    if r.footprint.count == 2 {
                        LabeledContent("Emprise", value: "\(Fmt.num(r.footprint[0])) × \(Fmt.num(r.footprint[1])) m")
                    }
                }
                dimensionSection("Murs", r.walls)
                dimensionSection("Portes", r.doors)
                dimensionSection("Fenêtres", r.windows)
                dimensionSection("Ouvertures", r.openings)
                dimensionSection("Mobilier détecté", r.objects)
            }

            if let m = scan.info.mesh {
                Section("Maillage") {
                    LabeledContent("Sommets", value: m.vertexCount.formatted())
                    LabeledContent("Triangles", value: m.faceCount.formatted())
                    if m.size.count == 3 {
                        LabeledContent("Dimensions (L × H × P)",
                                       value: "\(Fmt.num(m.size[0])) × \(Fmt.num(m.size[1])) × \(Fmt.num(m.size[2])) m")
                    }
                }
            }

            Section("Exporter") {
                if let usdz = file(named: "modele_3d.usdz") {
                    Button { previewURL = usdz } label: {
                        Label("Voir le modèle 3D (et en réalité augmentée)", systemImage: "arkit")
                    }
                }
                if let report = file(named: "rapport.html") {
                    Button { previewURL = report } label: {
                        Label("Voir le rapport coté", systemImage: "doc.richtext")
                    }
                }
                if let zip = zipURL {
                    ShareLink(item: zip) {
                        Label("Partager tout le dossier (.zip)", systemImage: "archivebox")
                    }
                } else if zipFailed {
                    Text("Impossible de créer le .zip").foregroundStyle(.red)
                } else {
                    HStack {
                        ProgressView()
                        Text("Préparation du .zip…").foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                ForEach(files, id: \.self) { url in
                    HStack {
                        Button { previewURL = url } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(url.lastPathComponent)
                                    Text(Fmt.fileSize(url)).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: icon(for: url))
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.primary)
                        Spacer()
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Fichiers")
            } footer: {
                Text("OBJ/USDZ : Blender, SketchUp, Fusion 360, Visionneuse 3D Windows. DXF : AutoCAD, LibreCAD, FreeCAD (unités en mm). CSV : Excel. rapport.html : navigateur.")
            }
        }
        .navigationTitle(scan.info.name)
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($previewURL)
        .task { await load() }
    }

    @ViewBuilder
    private func dimensionSection(_ title: String, _ items: [Dimension]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { d in
                    LabeledContent(d.label) {
                        Text(Fmt.describe(d)).monospacedDigit()
                    }
                }
            }
        }
    }

    private func file(named name: String) -> URL? {
        files.first { $0.lastPathComponent == name }
    }

    private func icon(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "obj": return "cube"
        case "usdz": return "arkit"
        case "dxf": return "ruler"
        case "svg": return "map"
        case "html": return "doc.richtext"
        case "csv": return "tablecells"
        case "json": return "curlybraces"
        case "mtl": return "paintpalette"
        default: return "doc"
        }
    }

    private func load() async {
        files = ScanStore.files(in: scan.folder)
        let svgURL = scan.folder.appendingPathComponent("plan_cote.svg")
        if let svg = try? String(contentsOf: svgURL, encoding: .utf8) {
            planHTML = """
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6">
            <style>body{margin:0;background:#fff} svg{width:100%;height:auto;display:block}</style>
            </head><body>\(svg)</body></html>
            """
        }
        let folder = scan.folder
        do {
            zipURL = try await Task.detached(priority: .utility) { try Zipper.zip(folder: folder) }.value
        } catch {
            zipFailed = true
        }
    }
}

struct HTMLView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .white
        web.loadHTMLString(html, baseURL: nil)
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
