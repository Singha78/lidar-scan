import SwiftUI
import RoomPlan
import RealityKit

struct ContentView: View {
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var server: WebServer
    @Environment(\.scenePhase) private var scenePhase

    @State private var path = NavigationPath()
    @State private var showRoomCapture = false
    @State private var showMeshCapture = false
    @State private var showObjectCapture = false

    private let roomSupported = RoomCaptureSession.isSupported
    private let meshSupported = MeshScanModel.isSupported

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button {
                        showRoomCapture = true
                    } label: {
                        row(title: "Scanner une pièce",
                            subtitle: "Murs, portes, fenêtres, mobilier — plan coté + modèle 3D",
                            icon: "cube.transparent")
                    }
                    .disabled(!roomSupported)

                    Button {
                        showMeshCapture = true
                    } label: {
                        row(title: "Scanner un maillage 3D",
                            subtitle: "Reconstruction brute de tout l'environnement (OBJ)",
                            icon: "square.stack.3d.up")
                    }
                    .disabled(!meshSupported)

                    Button {
                        showObjectCapture = true
                    } label: {
                        row(title: "Scanner un objet (haute précision)",
                            subtitle: "Pièce mécanique, auto… photogrammétrie guidée, export STL en mm",
                            icon: "gearshape.2")
                    }
                    .disabled(!ObjectCaptureSession.isSupported)

                    if !roomSupported {
                        Text("Cet appareil n'a pas de capteur LiDAR compatible (iPhone 12 Pro ou plus récent, modèles Pro uniquement, ou iPad Pro).")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Nouveau scan")
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { server.isRunning },
                        set: { $0 ? server.start() : server.stop() })) {
                        Label("Partage Wi-Fi vers le PC", systemImage: "wifi")
                    }
                    if server.isRunning {
                        if let address = server.address {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Sur le PC, ouvrez dans le navigateur :")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text(address)
                                    .font(.title3.monospaced().bold())
                                    .textSelection(.enabled)
                            }
                        } else {
                            Text("Connectez l'iPhone au Wi-Fi pour obtenir l'adresse.")
                                .font(.footnote)
                        }
                    }
                    if let err = server.lastError {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Transfert vers le PC")
                } footer: {
                    Text("Le PC et l'iPhone doivent être sur le même réseau Wi-Fi. Gardez l'application ouverte pendant le transfert. Les scans sont aussi accessibles par câble (app « Appareils Apple » ou iTunes → Partage de fichiers) et dans l'app Fichiers.")
                }

                Section {
                    if store.scans.isEmpty {
                        Text("Aucun scan enregistré.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.scans) { scan in
                        NavigationLink(value: scan) {
                            ScanRow(scan: scan)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { store.scans[$0] }.forEach(store.delete)
                    }
                } header: {
                    Text("Mes scans")
                }
            }
            .navigationTitle("LiDAR Scan")
            .navigationDestination(for: ScanItem.self) { scan in
                ScanDetailView(scan: scan)
            }
            .refreshable { store.reload() }
            .fullScreenCover(isPresented: $showRoomCapture) {
                RoomCaptureScreen { item in path.append(item) }
                    .environmentObject(store)
            }
            .fullScreenCover(isPresented: $showMeshCapture) {
                MeshCaptureScreen { item in path.append(item) }
                    .environmentObject(store)
            }
            .fullScreenCover(isPresented: $showObjectCapture) {
                ObjectCaptureScreen { item in path.append(item) }
                    .environmentObject(store)
            }
        }
        .onChange(of: server.isRunning) { _, running in
            UIApplication.shared.isIdleTimerDisabled = running
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.reload()
                server.resumeIfNeeded()
            }
        }
    }

    private func row(title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ScanRow: View {
    let scan: ScanItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(scan.info.name).font(.headline)
            Text(Fmt.date.string(from: scan.info.date))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let r = scan.info.room {
                HStack(spacing: 10) {
                    if let a = r.floorArea { Text(Fmt.m2(a)) }
                    Text("H \(Fmt.m(r.ceilingHeight))")
                    Text("\(r.walls.count) murs")
                }
                .font(.caption.monospacedDigit())
            } else if let m = scan.info.mesh {
                Text("Maillage · \(m.vertexCount.formatted()) sommets")
                    .font(.caption)
            } else if let o = scan.info.object {
                if let s = o.sizeMM, s.count == 3 {
                    Text("Objet · \(Fmt.num(s[0], 0)) × \(Fmt.num(s[2], 0)) × \(Fmt.num(s[1], 0)) mm")
                        .font(.caption.monospacedDigit())
                } else {
                    Text("Objet · \(o.photoCount) photos · modèle à calculer")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}
