import SwiftUI
import RealityKit

/// Scan d'objet haute précision : Apple Object Capture (photogrammétrie guidée + profondeur LiDAR pour l'échelle).
@MainActor
final class ObjectScanModel: ObservableObject {
    enum Phase: Equatable {
        case tips, starting, ready, detecting, capturing, passDone, finishing, reconstructing
        case failed(String)
    }

    @Published var phase: Phase = .tips
    @Published private(set) var session: ObjectCaptureSession?
    @Published var feedback: [String] = []
    @Published var shots = 0
    @Published var pass = 1
    @Published var flipped = false
    @Published var progress: Double = 0
    @Published var progressLabel = ""

    var onDone: ((ScanItem) -> Void)?

    private var folder: URL?
    private var checkpoint: URL?
    private var info: ScanInfo?
    private var pollTask: Task<Void, Never>?
    private var captureCompleted = false

    static let feedbackMessages: [String: String] = [
        "objectTooClose": "Trop près : reculez un peu",
        "objectTooFar": "Trop loin : rapprochez-vous",
        "movingTooFast": "Trop rapide : ralentissez",
        "environmentLowLight": "Lumière faible : éclairez davantage",
        "environmentTooDark": "Trop sombre : ajoutez de la lumière",
        "outOfFieldOfView": "L'objet sort du cadre",
        "objectNotFlippable": "Cet objet ne devrait pas être retourné",
        "overCapturing": "Assez de photos ici : changez de hauteur",
        "objectNotDetected": "Objet non détecté",
    ]

    /// Espace libre sur l'iPhone, en octets.
    nonisolated static func freeSpace() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    /// Object Capture exige environ 4 Go libres avant de démarrer.
    nonisolated static let requiredSpace: Int64 = 4_000_000_000

    nonisolated static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f Go", Double(bytes) / 1_000_000_000).replacingOccurrences(of: ".", with: ",")
    }

    /// Message clair pour chaque erreur Object Capture (au lieu de « error 1 »).
    static func describe(_ error: Error) -> String {
        if let e = error as? ObjectCaptureSession.Error {
            switch e {
            case .insufficientStorage(requiredBytes: let required):
                return "Espace de stockage insuffisant : Object Capture demande \(gigabytes(required)) libres "
                    + "(actuellement \(gigabytes(freeSpace()))). Libérez de l'espace (Réglages › Général › Stockage iPhone) puis réessayez."
            case .directoryNotEmpty(let url):
                return "Le dossier de photos n'est pas vide (\(url.lastPathComponent)). Relancez un nouveau scan."
            case .sensorFailed:
                return "Erreur d'un capteur (caméra / LiDAR). Fermez les autres apps utilisant la caméra, redémarrez l'iPhone puis réessayez."
            case .trackingFailed:
                return "Suivi perdu de façon irrécupérable : plus de lumière, plus de texture autour de l'objet, mouvements plus lents."
            case .cancelled:
                return "Capture annulée."
            default:
                return String(describing: e)
            }
        }
        return "\(error.localizedDescription) [\(String(describing: error))]"
    }

    func begin(name: String) {
        let free = Self.freeSpace()
        if free > 0 && free < Self.requiredSpace {
            phase = .failed("Espace de stockage insuffisant : Object Capture demande environ \(Self.gigabytes(Self.requiredSpace)) libres, "
                + "il reste \(Self.gigabytes(free)). Libérez de l'espace (Réglages › Général › Stockage iPhone) puis réessayez.")
            return
        }
        do {
            let date = Date()
            let folder = try ScanStore.makeFolder(name: name, date: date)
            let photos = ObjectReconstructor.photosFolder(folder)
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            let checkpoint = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("checkpoint_" + folder.lastPathComponent, isDirectory: true)
            try FileManager.default.createDirectory(at: checkpoint, withIntermediateDirectories: true)

            let info = ScanInfo(name: name, date: date, kind: .object, room: nil, mesh: nil,
                                object: ObjectSummary(photoCount: 0))
            try ScanStore.writeInfo(info, to: folder)
            self.folder = folder
            self.checkpoint = checkpoint
            self.info = info

            var config = ObjectCaptureSession.Configuration()
            config.checkpointDirectory = checkpoint
            config.isOverCaptureEnabled = true
            let s = ObjectCaptureSession()
            s.start(imagesDirectory: photos, configuration: config)
            session = s
            phase = .starting
            startPolling()
        } catch {
            phase = .failed("Impossible de démarrer : \(error.localizedDescription)")
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func poll() {
        guard let s = session else { return }
        feedback = s.feedback.compactMap { Self.feedbackMessages[String(describing: $0)] }.sorted()
        if let folder { shots = ObjectReconstructor.photoCount(in: folder) }
        switch s.state {
        case .initializing:
            phase = .starting
        case .ready:
            phase = .ready
        case .detecting:
            phase = .detecting
        case .capturing:
            phase = s.userCompletedScanPass ? .passDone : .capturing
        case .finishing:
            phase = .finishing
        case .completed:
            handleCompleted()
        case .failed(let error):
            stopPolling()
            // La session est morte : on la retire de l'écran (sinon « deinitialized ObjectCaptureSession »).
            session = nil
            phase = .failed("La capture a échoué. \(Self.describe(error))")
        @unknown default:
            break
        }
    }

    // MARK: Actions

    func detect() { _ = session?.startDetecting() }
    func resetDetection() { session?.resetDetection() }
    func startCapturing() { session?.startCapturing() }

    func nextPass() {
        session?.beginNewScanPass()
        pass += 1
    }

    func flipPass() {
        session?.beginNewScanPassAfterFlip()
        pass += 1
        flipped = true
    }

    func finishCapture() {
        session?.finish()
        phase = .finishing
    }

    /// Abandon : supprime le scan s'il n'y a pas encore de photos exploitables.
    func cancel() {
        stopPolling()
        if !captureCompleted {
            session?.cancel()
            session = nil
            if let folder { try? FileManager.default.removeItem(at: folder) }
            if let checkpoint { try? FileManager.default.removeItem(at: checkpoint) }
        }
    }

    private func handleCompleted() {
        guard !captureCompleted, let folder = folder, var info = info else { return }
        captureCompleted = true
        stopPolling()
        session = nil
        phase = .reconstructing
        progress = 0
        progressLabel = "Préparation…"

        info.object = ObjectSummary(photoCount: ObjectReconstructor.photoCount(in: folder), passes: pass)
        try? ScanStore.writeInfo(info, to: folder)
        let startInfo = info
        let checkpoint = self.checkpoint

        Task {
            // Laisse la session de capture libérer la caméra et la mémoire.
            try? await Task.sleep(nanoseconds: 800_000_000)
            do {
                let newInfo = try await ObjectReconstructor.run(folder: folder, checkpoint: checkpoint, info: startInfo) { [weak self] p, label in
                    self?.progress = p
                    self?.progressLabel = label
                }
                onDone?(ScanItem(folder: folder, info: newInfo))
            } catch {
                phase = .failed("""
                    Le calcul du modèle a échoué : \(error.localizedDescription)
                    Les \(startInfo.object?.photoCount ?? 0) photos sont conservées : relancez le calcul depuis la fiche du scan, \
                    ou traitez-les sur le PC (plus précis).
                    """)
            }
        }
    }

    var passInstruction: String {
        if flipped { return "Objet retourné : faites un tour complet à hauteur moyenne." }
        switch pass {
        case 1: return "Passe 1/3 – hauteur BASSE (≈ 15° au-dessus du support) : faites lentement le tour complet."
        case 2: return "Passe 2/3 – hauteur MOYENNE (≈ 45°) : refaites un tour complet."
        case 3: return "Passe 3/3 – vue PLONGEANTE (≈ 70°) : dernier tour, au-dessus de l'objet."
        default: return "Passe \(pass) : complétez les zones manquantes (dessous, creux, faces cachées)."
        }
    }
}

// MARK: - Écran

struct ObjectCaptureScreen: View {
    var onSaved: (ScanItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @StateObject private var model = ObjectScanModel()
    @State private var name = "Objet du " + Fmt.date.string(from: Date())

    var body: some View {
        ZStack {
            if let session = model.session {
                ObjectCaptureView(session: session)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }

            if model.phase == .tips {
                ObjectTipsView(name: $name, onStart: {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    model.begin(name: n.isEmpty ? "Objet" : n)
                }, onCancel: { dismiss() })
            } else {
                overlay
            }
        }
        .onAppear {
            model.onDone = { item in
                store.reload()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onSaved(item) }
            }
        }
        .onDisappear {
            model.cancel()
            store.reload()
        }
    }

    private var overlay: some View {
        VStack(spacing: 10) {
            HStack {
                if model.phase != .reconstructing {
                    Button("Annuler") {
                        model.cancel()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                if ([.capturing, .passDone, .detecting, .ready] as [ObjectScanModel.Phase]).contains(model.phase) {
                    Text("\(model.shots) photos")
                        .font(.subheadline.monospacedDigit().bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .padding(.horizontal)
            .tint(.white)

            ForEach(model.feedback, id: \.self) { msg in
                Text(msg)
                    .font(.callout.bold())
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.orange.opacity(0.85), in: Capsule())
                    .foregroundStyle(.black)
            }

            Spacer()
            bottomPanel
        }
        .padding(.vertical)
    }

    @ViewBuilder
    private var bottomPanel: some View {
        switch model.phase {
        case .tips:
            EmptyView()
        case .starting:
            panel { ProgressView("Démarrage de la caméra…") }
        case .ready:
            panel {
                Text(model.flipped
                     ? "Objet retourné : visez-le à nouveau avec le point central."
                     : "Visez l'objet avec le point au centre de l'écran, à 30–60 cm.")
                Button("Continuer") { model.detect() }
                    .buttonStyle(.borderedProminent)
            }
        case .detecting:
            panel {
                Text("Ajustez la boîte (poignées) pour englober TOUT l'objet, sans la mire ni le support.")
                HStack {
                    Button("Recommencer") { model.resetDetection() }
                        .buttonStyle(.bordered)
                    Button("Lancer la capture") { model.startCapturing() }
                        .buttonStyle(.borderedProminent)
                }
            }
        case .capturing:
            panel {
                Text(model.passInstruction)
                Text("Gardez l'objet immobile. Avancez lentement, l'iPhone prend les photos tout seul.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Terminer maintenant") { model.finishCapture() }
                    .buttonStyle(.bordered)
            }
        case .passDone:
            panel {
                Text("Passe \(model.pass) terminée – \(model.shots) photos").font(.headline)
                Text(model.pass < 3
                     ? "Pour un maximum de précision, faites 3 passes à des hauteurs différentes."
                     : "Retournez l'objet pour capturer le dessous, si besoin, ou terminez.")
                    .font(.callout)
                Button { model.nextPass() } label: {
                    Label("Passe suivante (autre hauteur)", systemImage: "arrow.up.and.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { model.flipPass() } label: {
                    Label("Retourner l'objet (capturer le dessous)", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { model.finishCapture() } label: {
                    Label("Terminer et calculer le modèle", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        case .finishing:
            panel { ProgressView("Enregistrement des photos…") }
        case .reconstructing:
            panel {
                Text(model.progressLabel).font(.headline)
                ProgressView(value: model.progress)
                Text("\(Int(model.progress * 100)) % · ne quittez pas l'application (2 à 15 min selon le nombre de photos).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .failed(let message):
            panel {
                Text(message)
                Button("Fermer") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal)
    }
}

// MARK: - Conseils de précision

struct ObjectTipsView: View {
    @Binding var name: String
    var onStart: () -> Void
    var onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Nom de l'objet", text: $name)
                } footer: {
                    let free = ObjectScanModel.freeSpace()
                    Text("Espace libre : \(ObjectScanModel.gigabytes(free)) (≈ 4 Go nécessaires pendant la capture)")
                        .foregroundStyle(free < ObjectScanModel.requiredSpace ? Color.red : Color.secondary)
                }
                Section("1 · Préparer la pièce") {
                    tip("drop.triangle", "Matifiez les surfaces brillantes, chromées, noires ou transparentes : spray de scan (AESUB, s'évapore seul) ou, à défaut, talc / shampoing sec.")
                    tip("sparkles", "Nettoyez la pièce : graisse et poussière créent des reflets et du bruit.")
                    tip("ruler", "Taille idéale : 8 cm à 1 m. En dessous, les détails fins ne seront pas capturés.")
                }
                Section("2 · L'environnement") {
                    tip("sun.max", "Lumière forte, douce et uniforme : plusieurs lampes ou ciel couvert. Pas de soleil direct ni d'ombres dures.")
                    tip("square.grid.3x3", "Posez l'objet sur un support mat et texturé (papier journal, nappe à motifs), avec de la place pour tourner autour.")
                    tip("scope", "Imprimez la mire d'échelle (PC\\mire_echelle.html, à 100 %) et posez-la à côté de l'objet : elle sert à vérifier et à recaler l'échelle sur PC.")
                }
                Section("3 · La prise de vue") {
                    tip("figure.walk", "Ne bougez jamais l'objet pendant une passe : c'est vous qui tournez autour, lentement.")
                    tip("arrow.up.and.down", "3 passes : basse (≈ 15°), moyenne (≈ 45°), plongeante (≈ 70°), à 30–60 cm. Visez 100 à 200 photos.")
                    tip("arrow.triangle.2.circlepath", "Si le dessous compte, retournez l'objet après les 3 passes (bouton dédié) et refaites un tour.")
                    tip("viewfinder", "L'objet doit remplir une bonne partie de l'écran, toujours net. Suivez les messages orange.")
                }
                Section("4 · Vérifier et aller plus loin") {
                    tip("checkmark.seal", "Mesurez une cote connue au pied à coulisse et comparez-la au modèle : c'est votre vraie précision.")
                    tip("desktopcomputer", "Pour plus de détail : « Préparer les photos JPEG pour le PC » dans la fiche, puis le script PC\\reconstruire.ps1.")
                }
            }
            .navigationTitle("Scan d'objet précis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler", action: onCancel) }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onStart) {
                    Label("Commencer la capture", systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .background(.bar)
            }
        }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        Label {
            Text(text).font(.callout)
        } icon: {
            Image(systemName: icon).foregroundStyle(.tint)
        }
    }
}
