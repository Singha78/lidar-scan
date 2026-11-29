import Foundation
import Network

/// Mini serveur HTTP : sur le PC, ouvrez http://<IP de l'iPhone>:8080 dans un navigateur
/// pour télécharger les scans (même réseau Wi-Fi).
final class WebServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var address: String?
    @Published private(set) var lastError: String?
    /// L'utilisateur souhaite que le serveur tourne (relancé au retour au premier plan).
    private(set) var wantsRunning = false

    let port: UInt16 = 8080
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "lidarscan.webserver")

    func start() {
        wantsRunning = true
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
            let l = try NWListener(using: params, on: nwPort)
            l.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            l.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                        self.address = WebServer.localIPAddress().map { "http://\($0):\(self.port)" }
                    case .failed(let error):
                        self.isRunning = false
                        self.lastError = error.localizedDescription
                        self.listener?.cancel()
                        self.listener = nil
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            lastError = error.localizedDescription
        }
    }

    func stop() {
        wantsRunning = false
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    /// Appelé au retour au premier plan : iOS coupe les sockets en arrière-plan.
    func resumeIfNeeded() {
        guard wantsRunning else { return }
        listener?.cancel()
        listener = nil
        start()
    }

    // MARK: - HTTP

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { c.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[buf.startIndex..<range.lowerBound], as: UTF8.self)
                self.respond(c, head: head)
            } else if isComplete || error != nil || buf.count > 65536 {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, head: String) {
        let requestLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
            send(c, status: "405 Method Not Allowed", type: "text/plain", body: Data("Methode non supportee".utf8))
            return
        }
        let headOnly = parts[0] == "HEAD"
        let rawPath = String(parts[1]).components(separatedBy: "?").first ?? "/"
        let comps = rawPath.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }

        if comps.isEmpty {
            send(c, type: "text/html; charset=utf-8", body: Data(indexPage().utf8), headOnly: headOnly)
            return
        }
        guard comps.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") }) else {
            send(c, status: "400 Bad Request", type: "text/plain", body: Data("Chemin invalide".utf8))
            return
        }

        switch comps[0] {
        case "f" where comps.count == 3:
            let url = ScanStore.rootURL.appendingPathComponent(comps[1]).appendingPathComponent(comps[2])
            serveFile(c, url: url, headOnly: headOnly)
        case "zip" where comps.count == 2 || comps.count == 3:
            let scanFolder = ScanStore.rootURL.appendingPathComponent(comps[1], isDirectory: true)
            var zipURL: URL?
            if comps.count == 2 {
                if FileManager.default.fileExists(atPath: scanFolder.path) {
                    zipURL = try? Zipper.zipTopLevel(folder: scanFolder)
                }
            } else {
                let sub = scanFolder.appendingPathComponent(comps[2], isDirectory: true)
                if FileManager.default.fileExists(atPath: sub.path) {
                    zipURL = try? Zipper.zip(folder: sub, name: comps[1] + "_" + comps[2])
                }
            }
            guard let zip = zipURL else {
                notFound(c); return
            }
            serveFile(c, url: zip, headOnly: headOnly, forceDownload: true)
            try? FileManager.default.removeItem(at: zip)
        default:
            notFound(c)
        }
    }

    private func serveFile(_ c: NWConnection, url: URL, headOnly: Bool, forceDownload: Bool = false) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            notFound(c); return
        }
        let ext = url.pathExtension.lowercased()
        let inline = ["html", "svg"].contains(ext) && !forceDownload
        var headers: [String] = []
        if !inline {
            headers.append("Content-Disposition: attachment; filename=\"\(DXFWriter.ascii(url.lastPathComponent))\"")
        }
        send(c, type: Self.mimeType(ext), body: data, extraHeaders: headers, headOnly: headOnly)
    }

    private func notFound(_ c: NWConnection) {
        send(c, status: "404 Not Found", type: "text/plain", body: Data("Introuvable".utf8))
    }

    private func send(_ c: NWConnection, status: String = "200 OK", type: String, body: Data,
                      extraHeaders: [String] = [], headOnly: Bool = false) {
        var h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        h += "Connection: close\r\nCache-Control: no-store\r\n"
        for e in extraHeaders { h += e + "\r\n" }
        h += "\r\n"
        if headOnly || body.isEmpty {
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
        } else {
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in })
            c.send(content: body, completion: .contentProcessed { _ in c.cancel() })
        }
    }

    static func mimeType(_ ext: String) -> String {
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "json": return "application/json"
        case "csv": return "text/csv; charset=utf-8"
        case "zip": return "application/zip"
        case "usdz": return "model/vnd.usdz+zip"
        default: return "application/octet-stream"
        }
    }

    // MARK: - Pages

    private func indexPage() -> String {
        let e = PlanDrawing.xml
        let scans = ScanStore.loadAll()
        var body = ""
        if scans.isEmpty {
            body = "<p>Aucun scan pour le moment. Faites un scan dans l'application.</p>"
        }
        for scan in scans {
            let id = scan.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scan.id
            let files = ScanStore.files(in: scan.folder)
            var details = ""
            if let r = scan.info.room {
                var bits: [String] = []
                if let a = r.floorArea { bits.append("Surface \(Fmt.m2(a))") }
                bits.append("Hauteur \(Fmt.m(r.ceilingHeight))")
                bits.append("\(r.walls.count) murs, \(r.doors.count) portes, \(r.windows.count) fenêtres")
                details = bits.joined(separator: " · ")
            } else if let m = scan.info.mesh {
                details = "Maillage : \(m.vertexCount) sommets"
            } else if let o = scan.info.object {
                if let s = o.sizeMM, s.count == 3 {
                    details = "Objet \(Fmt.mm(s[0])) × \(Fmt.mm(s[2])) × \(Fmt.mm(s[1])) (H) · \(o.photoCount) photos"
                } else {
                    details = "Objet · \(o.photoCount) photos (modèle non calculé)"
                }
            }
            body += "<section><h2>\(e(scan.info.name))</h2>"
            body += "<p class=meta>\(e(Fmt.date.string(from: scan.info.date))) — \(e(details))</p>"
            body += "<p class=actions><a class=btn href=\"/zip/\(id)\">⬇︎ Modèles et cotes (.zip)</a>"
            for sub in ScanStore.subfolders(in: scan.folder) {
                let st = ScanStore.stats(of: sub)
                let sn = sub.lastPathComponent
                let sid = sn.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sn
                let size = ByteCountFormatter.string(fromByteCount: st.bytes, countStyle: .file)
                body += " <a class=btn2 href=\"/zip/\(id)/\(sid)\">⬇︎ \(e(sn)) (\(st.count) fichiers, \(size))</a>"
            }
            if files.contains(where: { $0.lastPathComponent == "rapport.html" }) {
                body += " <a class=btn2 href=\"/f/\(id)/rapport.html\" target=_blank>Voir le rapport coté</a>"
            }
            body += "</p><ul>"
            for f in files {
                let fn = f.lastPathComponent
                let fid = fn.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fn
                body += "<li><a href=\"/f/\(id)/\(fid)\">\(e(fn))</a> <span>\(e(Fmt.fileSize(f)))</span> <em>\(e(ReportBuilder.describe(file: fn)))</em></li>"
            }
            body += "</ul></section>"
        }
        return """
        <!doctype html><html lang="fr"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>LiDAR Scan – transfert</title>
        <style>
        body{font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;background:#f5f5f2;margin:0;color:#1c1c1c}
        main{max-width:960px;margin:0 auto;padding:24px 16px}
        section{background:#fff;border-radius:12px;padding:16px 20px;margin:16px 0;box-shadow:0 1px 3px rgba(0,0,0,.08)}
        h2{margin:0 0 4px;font-size:20px} .meta{color:#666;margin:0 0 12px}
        .btn,.btn2{display:inline-block;padding:8px 14px;border-radius:8px;text-decoration:none;margin-right:8px}
        .btn{background:#1f6fb0;color:#fff} .btn2{background:#e8eef5;color:#1f6fb0}
        li{margin:4px 0} li span{color:#888;font-size:13px;margin-left:6px} li em{color:#666;font-size:13px;margin-left:6px}
        a{color:#1f6fb0}
        </style></head><body><main>
        <h1>LiDAR Scan</h1>
        <p>Gardez l'application ouverte sur l'iPhone pendant le transfert. Les dossiers de photos sont volumineux : leur préparation peut prendre une minute.</p>
        \(body)
        </main></body></html>
        """
    }

    // MARK: - Adresse IP Wi-Fi

    static func localIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var candidates: [String: String] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let iface = p.pointee
            ptr = iface.ifa_next
            guard let sa = iface.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                candidates[name] = String(cString: host)
            }
        }
        // en0 = Wi-Fi ; bridge100 = partage de connexion
        if let wifi = candidates["en0"] { return wifi }
        if let hotspot = candidates["bridge100"] { return hotspot }
        return candidates.first { !$0.key.hasPrefix("lo") && !$0.value.hasPrefix("169.254") }?.value
    }
}
