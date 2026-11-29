import SwiftUI
import QuickLook
import WebKit

struct ScanDetailView: View {
    @State private var scan: ScanItem

    @State private var files: [URL] = []
    @State private var folders: [URL] = []
    @State private var previewURL: URL?
    @State private var zipURL: URL?
    @State private var zipFailed = false
    @State private var folderZips: [String: URL] = [:]
    @State private var zippingFolder: String?
    @State private var planHTML: String?
    @State private var busyLabel: String?
    @State private var busyProgress: Double = 0
    @State private var message: String?

    init(scan: ScanItem) {
        _scan = State(initialValue: scan)
    }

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

            if let o = scan.info.object {
                objectSection(o)
            }

            if let label = busyLabel {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(label)
                        ProgressView(value: busyProgress)
                        Text("Ne quittez pas l'application.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let message {
                Section { Text(message).font(.callout) }
            }

            Section("Exporter") {
                if let usdz = file(named: "modele.usdz") ?? file(named: "modele_3d.usdz") {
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
                        Label("Partager modèles et cotes (.zip)", systemImage: "archivebox")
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

            if !folders.isEmpty {
                Section {
                    ForEach(folders, id: \.self) { folder in
                        folderRow(folder)
                    }
                } header: {
                    Text("Dossiers de photos")
                } footer: {
                    Text("Les photos JPEG servent à recalculer l'objet sur PC en plus haute précision (script PC\\reconstruire.ps1).")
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
                Text("STL : Fusion 360, FreeCAD, impression 3D (mm). OBJ/USDZ : Blender, MeshLab, CloudCompare. DXF : AutoCAD, LibreCAD (mm). CSV : Excel. rapport.html : navigateur.")
            }
        }
        .navigationTitle(scan.info.name)
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($previewURL)
        .task { await load() }
    }

    // MARK: - Objet

    @ViewBuilder
    private func objectSection(_ o: ObjectSummary) -> some View {
        Section("Objet") {
            if let s = o.sizeMM, s.count == 3 {
                LabeledContent("Longueur (X)", value: Fmt.mm(s[0]))
                LabeledContent("Profondeur (Z)", value: Fmt.mm(s[2]))
                LabeledContent("Hauteur (Y)", value: Fmt.mm(s[1]))
            }
            LabeledContent("Photos", value: "\(o.photoCount)")
            if let f = o.faceCount { LabeledContent("Triangles", value: f.formatted()) }
            if let d = o.detail {
                LabeledContent("Calcul iPhone", value: d == "medium" ? "qualité moyenne" : "qualité réduite")
            }
        }
        Section {
            if file(named: "modele_mm.stl") == nil {
                Button {
                    Task { await reconstruct() }
                } label: {
                    Label("Calculer le modèle 3D sur l'iPhone", systemImage: "cube.transparent")
                }
                .disabled(busyLabel != nil)
            }
            Button {
                Task { await exportJPEG() }
            } label: {
                Label(folders.contains { $0.lastPathComponent == PhotoExporter.jpegFolderName }
                      ? "Refaire les photos JPEG pour le PC"
                      : "Préparer les photos JPEG pour le PC",
                      systemImage: "photo.stack")
            }
            .disabled(busyLabel != nil || o.photoCount == 0)
        } footer: {
            Text("Mesurez une cote connue au pied à coulisse pour vérifier la précision réelle du modèle.")
        }
    }

    @ViewBuilder
    private func folderRow(_ folder: URL) -> some View {
        let name = folder.lastPathComponent
        let st = ScanStore.stats(of: folder)
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(name)
                    Text("\(st.count) fichiers · \(ByteCountFormatter.string(fromByteCount: st.bytes, countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "folder")
            }
            Spacer()
            if let zip = folderZips[name] {
                ShareLink(item: zip) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
            } else if zippingFolder == name {
                ProgressView()
            } else {
                Button("Préparer .zip") {
                    Task { await zipFolder(folder) }
                }
                .buttonStyle(.borderless)
                .disabled(zippingFolder != nil)
            }
        }
    }

    private func reconstruct() async {
        busyLabel = "Calcul du modèle 3D…"
        busyProgress = 0
        message = nil
        do {
            let info = try await ObjectReconstructor.run(folder: scan.folder, checkpoint: nil, info: scan.info) { p, label in
                busyProgress = p
                busyLabel = label
            }
            scan = ScanItem(folder: scan.folder, info: info)
            message = "Modèle calculé : modele_mm.stl, modele_mm.obj et modele.usdz."
        } catch {
            message = "Échec du calcul : \(error.localizedDescription)"
        }
        busyLabel = nil
        await load()
    }

    private func exportJPEG() async {
        busyLabel = "Conversion des photos en JPEG…"
        busyProgress = 0
        message = nil
        let folder = scan.folder
        do {
            let n = try await PhotoExporter.exportJPEG(scanFolder: folder) { p in busyProgress = p }
            message = "\(n) photos JPEG prêtes dans Photos_JPEG. Partagez le dossier ou téléchargez-le via le Wi-Fi."
            folderZips[PhotoExporter.jpegFolderName] = nil
        } catch {
            message = "Échec de la conversion : \(error.localizedDescription)"
        }
        busyLabel = nil
        await load()
    }

    private func zipFolder(_ folder: URL) async {
        let name = folder.lastPathComponent
        zippingFolder = name
        let zipName = scan.folder.lastPathComponent + "_" + name
        let task = Task.detached(priority: .utility) { try Zipper.zip(folder: folder, name: zipName) }
        if let url = try? await task.value {
            folderZips[name] = url
        } else {
            message = "Impossible de créer le .zip de \(name)."
        }
        zippingFolder = nil
    }

    // MARK: - Pièce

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
        case "obj", "stl": return "cube"
        case "usdz": return "arkit"
        case "dxf": return "ruler"
        case "svg": return "map"
        case "html": return "doc.richtext"
        case "csv": return "tablecells"
        case "json": return "curlybraces"
        case "mtl": return "paintpalette"
        case "txt": return "doc.text"
        default: return "doc"
        }
    }

    private func load() async {
        files = ScanStore.files(in: scan.folder)
        folders = ScanStore.subfolders(in: scan.folder)
        let svgURL = scan.folder.appendingPathComponent("plan_cote.svg")
        if let svg = try? String(contentsOf: svgURL, encoding: .utf8) {
            planHTML = """
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6">
            <style>body{margin:0;background:#fff} svg{width:100%;height:auto;display:block}</style>
            </head><body>\(svg)</body></html>
            """
        }
        let folder = scan.folder
        zipURL = nil
        zipFailed = false
        do {
            zipURL = try await Task.detached(priority: .utility) { try Zipper.zipTopLevel(folder: folder) }.value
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
