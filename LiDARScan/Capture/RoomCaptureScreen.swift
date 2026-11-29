import SwiftUI
import ARKit
import RoomPlan

/// Contrôleur UIKit qui héberge la vue de capture RoomPlan d'Apple.
final class RoomCaptureViewController: UIViewController, RoomCaptureViewDelegate {
    var onResult: ((CapturedRoom) -> Void)?
    var onError: ((Error) -> Void)?

    private var roomCaptureView: RoomCaptureView?
    private var isRunning = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let v = RoomCaptureView(frame: view.bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.delegate = self
        view.addSubview(v)
        roomCaptureView = v
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    func start() {
        guard !isRunning, let v = roomCaptureView else { return }
        isRunning = true
        v.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    func stop() {
        guard isRunning, let v = roomCaptureView else { return }
        isRunning = false
        v.captureSession.stop()
    }

    /// Maillage brut reconstruit par le LiDAR pendant la capture (si disponible).
    func currentMeshAnchors() -> [ARMeshAnchor] {
        roomCaptureView?.captureSession.arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
    }

    // MARK: RoomCaptureViewDelegate

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        if let error {
            onError?(error)
        }
        onResult?(processedResult)
    }
}

struct RoomCaptureContainer: UIViewControllerRepresentable {
    let controller: RoomCaptureViewController
    func makeUIViewController(context: Context) -> RoomCaptureViewController { controller }
    func updateUIViewController(_ uiViewController: RoomCaptureViewController, context: Context) {}
}

@MainActor
final class RoomCaptureModel: ObservableObject {
    enum Phase { case scanning, processing, review, saving }

    @Published var phase: Phase = .scanning
    @Published var errorMessage: String?
    let controller = RoomCaptureViewController()
    private var capturedRoom: CapturedRoom?
    private var meshAnchors: [ARMeshAnchor] = []

    init() {
        controller.onResult = { [weak self] room in
            self?.capturedRoom = room
            self?.phase = .review
        }
        controller.onError = { [weak self] error in
            self?.errorMessage = "Avertissement : \(error.localizedDescription)"
        }
    }

    func finish() {
        meshAnchors = controller.currentMeshAnchors()
        controller.stop()
        phase = .processing
    }

    func cancel() {
        controller.stop()
    }

    func save(name: String, store: ScanStore, completion: @escaping (ScanItem) -> Void) {
        guard let room = capturedRoom else { return }
        phase = .saving
        let anchors = meshAnchors
        Task {
            do {
                let item = try await Task.detached(priority: .userInitiated) { () throws -> ScanItem in
                    let date = Date()
                    let folder = try ScanStore.makeFolder(name: name, date: date)
                    let info = try RoomExporter.export(room: room, meshAnchors: anchors, name: name, date: date, folder: folder)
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

struct RoomCaptureScreen: View {
    var onSaved: (ScanItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @StateObject private var model = RoomCaptureModel()
    @State private var name = "Pièce du " + Fmt.date.string(from: Date())

    var body: some View {
        ZStack {
            RoomCaptureContainer(controller: model.controller)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button("Annuler") {
                        model.cancel()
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
                    Text("Balayez lentement murs, sol, portes et fenêtres. Faites le tour complet de la pièce.")
                        .font(.footnote)
                        .padding(10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal)
                }

                Spacer()

                if let msg = model.errorMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal)
                }

                switch model.phase {
                case .scanning:
                    EmptyView()
                case .processing:
                    ProgressView("Calcul du modèle 3D…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding()
                case .review:
                    savePanel
                case .saving:
                    ProgressView("Export des fichiers (OBJ, DXF, plan coté…)")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding()
                }
            }
        }
    }

    private var savePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scan terminé").font(.headline)
            TextField("Nom de la pièce", text: $name)
                .textFieldStyle(.roundedBorder)
            Button {
                let finalName = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Pièce" : name
                model.save(name: finalName, store: store) { item in
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onSaved(item) }
                }
            } label: {
                Label("Enregistrer et exporter", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding()
    }
}
