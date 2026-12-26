import Network
import UIKit

/// Serve l'IPA su 127.0.0.1 e apre itms-services (manifest HTTPS generato da api.palera.in).
final class Installer {
    static let shared = Installer()
    private var listener: NWListener?

    @MainActor func install(_ app: SignedApp) throws {
        listener?.cancel()
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        let server = try NWListener(using: params, on: 8765)
        server.newConnectionHandler = { @Sendable c in
            c.start(queue: .global())
            Self.handle(c, app.ipa)
        }
        let name = app.name.filter { !"&=#?".contains($0) }
        let manifest = "https://api.palera.in/genPlist?bundleid=\(app.id)&name=\(name)&version=\(app.version)&fetchurl=http://127.0.0.1:8765/app.ipa"
        let encoded = manifest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let link = URL(string: "itms-services://?action=download-manifest&url=\(encoded)")!
        server.stateUpdateHandler = { @Sendable state in
            Trace.log("listener: \(state)")
            if case .ready = state { DispatchQueue.main.async { UIApplication.shared.open(link) } }
        }
        server.start(queue: .global())
        listener = server

        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
    }

    private static func handle(_ c: NWConnection, _ file: URL) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
            guard let data, let req = String(data: data, encoding: .utf8),
                  let h = try? FileHandle(forReadingFrom: file),
                  let size = try? h.seekToEnd(), size > 0 else { return c.cancel() }
            var start: UInt64 = 0, end = size - 1
            var status = "200 OK", extra = ""
            if let line = req.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("range: bytes=") }) {
                let p = line.dropFirst(13).split(separator: "-", omittingEmptySubsequences: false)
                start = UInt64(p[0]) ?? 0
                if p.count > 1, let e = UInt64(p[1]) { end = min(e, end) }
                status = "206 Partial Content"
                extra = "Content-Range: bytes \(start)-\(end)/\(size)\r\n"
            }
            guard start <= end, (try? h.seek(toOffset: start)) != nil else { return c.cancel() }
            let length = end - start + 1
            let head = "HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n\(extra)Connection: close\r\n\r\n"
            send(c, Data(head.utf8), h, req.hasPrefix("HEAD") ? 0 : length)
        }
    }

    private static func send(_ c: NWConnection, _ chunk: Data, _ h: FileHandle, _ left: UInt64) {
        c.send(content: chunk, completion: .contentProcessed { error in
            guard error == nil, left > 0,
                  let next = try? h.read(upToCount: Int(min(left, 262_144))), !next.isEmpty else {
                c.send(content: nil, contentContext: .finalMessage, isComplete: true,
                       completion: .contentProcessed { _ in c.cancel() })
                return
            }
            send(c, next, h, left - UInt64(next.count))
        })
    }
}
