import SwiftUI
import ARKit
import RealityKit

/// Scan « maillage brut » : reconstruction 3D LiDAR de tout l'environnement (pas seulement les murs).
@MainActor
final class MeshScanModel: ObservableObject {
    enum Phase { case scanning, review, saving }

    @Published var phase: Phase = .scanning
    @Published var blockCount = 0
    @Published var vertexCount = 0
    @Published var errorMessage: String?

    let arView: ARView
    private var anchors: [ARMeshAnchor] = []
    private var statsTask: Task<Void, Never>?

    nonisolated static var isSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    }

    init() {
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        arView.debugOptions.insert(.showSceneUnderstanding)
        arView.renderOptions.insert(.disableMotionBlur)
    }

    func start() {
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .mesh
        config.environmentTexturing = .none
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateStats()
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    private func currentAnchors() -> [ARMeshAnchor] {
        arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
    }

    private func updateStats() {
        let a = currentAnchors()
        blockCount = a.count
        vertexCount = a.reduce(0) { $0 + $1.geometry.vertices.count }
    }

    func finish() {
        anchors = currentAnchors()
        stop()
        phase = .review
    }

    func stop() {
        statsTask?.cancel()
        statsTask = nil
        arView.session.pause()
    }

    func save(name: String, store: ScanStore, completion: @escaping (ScanItem) -> Void) {
        guard !anchors.isEmpty else {
            errorMessage = "Aucun maillage capturé. Recommencez en balayant plus longtemps."
            return
        }
        phase = .saving
        let captured = anchors
        Task {
            do {
                let item = try await Task.detached(priority: .userInitiated) { () throws -> ScanItem in
                    let date = Date()
                    let folder = try ScanStore.makeFolder(name: name, date: date)
                    let info = try MeshExporter.export(anchors: captured, name: name, date: date, folder: folder)
                    try ScanStore.writeInfo(info, to: folder)
                    return ScanItem(folder: folder, info: info)
                }.value
                store.reload()
                completion(item)
            } catch {
                errorMessage = "Échec de l'export : \(error.localizedDescription)"
                phase = .review
            }
        }
    }
}

struct ARViewContainer: UIViewRepresentable {
    let arView: ARView
    func makeUIView(context: Context) -> ARView { arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

struct MeshCaptureScreen: View {
    var onSaved: (ScanItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @StateObject private var model = MeshScanModel()
    @State private var name = "Maillage du " + Fmt.date.string(from: Date())

    var body: some View {
        ZStack {
            ARViewContainer(arView: model.arView)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button("Annuler") {
                        model.stop()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    if model.phase == .scanning {
                        Button("Terminer") { model.finish() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .tint(.white)

                if model.phase == .scanning {
                    VStack(spacing: 4) {
                        Text("Déplacez-vous lentement : le maillage se dessine en couleur.")
                        Text("\(model.blockCount) blocs · \(model.vertexCount.formatted()) sommets")
                            .monospacedDigit()
                    }
                    .font(.footnote)
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }

                Spacer()

                if let msg = model.errorMessage {
                    Text(msg).font(.footnote).foregroundStyle(.orange)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }

                if model.phase == .review {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Maillage capturé : \(model.vertexCount.formatted()) sommets").font(.headline)
                        TextField("Nom du scan", text: $name).textFieldStyle(.roundedBorder)
                        Button {
                            let finalName = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Maillage" : name
                            model.save(name: finalName, store: store) { item in
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onSaved(item) }
                            }
                        } label: {
                            Label("Enregistrer (OBJ)", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
                } else if model.phase == .saving {
                    ProgressView("Écriture du fichier OBJ…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding()
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
