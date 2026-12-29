import Observation
import Foundation
import Security
import ZIPFoundation
import Zsign

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct SignedApp { let ipa: URL; let id, name, version: String }

struct AppItem: Codable, Identifiable {
    var id = UUID()
    var name, bundle, version: String
    var size: Int
    var icon: Data?
    var signedAt: Date?
    var url: URL { Files.dir("Apps").appendingPathComponent("\(id).ipa") }
}

struct Cert: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var expires: Date?
    var p12: URL { Files.dir("Certs").appendingPathComponent("\(id).p12") }
    var profile: URL { Files.dir("Certs").appendingPathComponent("\(id).mobileprovision") }
}

struct Options {
    var name, bundle, version: String
    var dylibs: [URL] = []
    var fileSharing = false, proMotion = false, removePlugins = false, removeDevices = false
    var forceStyle = 0
}

enum Files {
    static func dir(_ name: String) -> URL {
        let u = URL.documentsDirectory.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func size(_ dir: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
        var total: Int64 = 0
        for u in files { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }
    static func copy(_ src: URL, to dst: URL) throws {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.removeItem(at: dst)
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &coordError) { url in
            do { try FileManager.default.copyItem(at: url, to: dst) } catch { copyError = error }
        }
        if let e = coordError ?? copyError { throw e }
    }
}

enum Keychain {
    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "loresign.p12", kSecAttrAccount: id.uuidString]
    }
    static func set(_ value: String, for id: UUID) {
        SecItemDelete(query(id) as CFDictionary)
        var q = query(id)
        q[kSecValueData] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
    static func get(_ id: UUID) -> String {
        var q = query(id)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        SecItemCopyMatching(q as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    static func remove(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}

@Observable final class Store {
    var apps: [AppItem] = []
    var certs: [Cert] = []
    private struct DB: Codable { var apps: [AppItem]; var certs: [Cert] }
    private let file = URL.documentsDirectory.appendingPathComponent("library.json")

    init() {
        if let d = try? Data(contentsOf: file), let db = try? JSONDecoder().decode(DB.self, from: d) {
            apps = db.apps; certs = db.certs
        }
    }
    private func save() { try? JSONEncoder().encode(DB(apps: apps, certs: certs)).write(to: file, options: .atomic) }

    func cert(_ id: String) -> Cert? { certs.first { $0.id.uuidString == id } ?? certs.first }

    static func prepare(_ src: URL) throws -> AppItem {
        let id = UUID()
        let dst = Files.dir("Apps").appendingPathComponent("\(id).ipa")
        try Files.copy(src, to: dst)
        do { return try Reader.app(from: dst, id: id) }
        catch { try? FileManager.default.removeItem(at: dst); throw error }
    }

    func addSigned(_ r: SignedApp, from item: AppItem) throws {
        let id = UUID()
        let dst = Files.dir("Apps").appendingPathComponent("\(id).ipa")
        try FileManager.default.copyItem(at: r.ipa, to: dst)
        let size = (try? dst.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        apps.insert(AppItem(id: id, name: r.name, bundle: r.id, version: r.version, size: size, icon: item.icon, signedAt: .now), at: 0)
        save()
    }

    func clearSigned() {
        for a in apps where a.signedAt != nil { try? FileManager.default.removeItem(at: a.url) }
        apps.removeAll { $0.signedAt != nil }
        save()
    }

    func add(_ item: AppItem) { apps.insert(item, at: 0); save() }

    func addCert(p12: URL, profile: URL, password: String) throws {
        var c = Cert(name: "Certificato", expires: nil)
        try Files.copy(p12, to: c.p12)
        try Files.copy(profile, to: c.profile)
        let data = try Data(contentsOf: c.profile)
        if let a = data.range(of: Data("<?xml".utf8)), let b = data.range(of: Data("</plist>".utf8)),
           let p = try? PropertyListSerialization.propertyList(from: data[a.lowerBound..<b.upperBound], format: nil) as? [String: Any] {
            c.name = (p["Name"] as? String) ?? (p["TeamName"] as? String) ?? c.name
            c.expires = p["ExpirationDate"] as? Date
        }
        Keychain.set(password, for: c.id)
        certs.append(c)
        save()
    }

    func delete(_ a: AppItem) { try? FileManager.default.removeItem(at: a.url); apps.removeAll { $0.id == a.id }; save() }
    func delete(_ c: Cert) {
        try? FileManager.default.removeItem(at: c.p12); try? FileManager.default.removeItem(at: c.profile)
        Keychain.remove(c.id); certs.removeAll { $0.id == c.id }; save()
    }
}

enum Reader {
    static func app(from url: URL, id: UUID) throws -> AppItem {
        let zip = try Archive(url: url, accessMode: .read)
        func data(_ e: Entry) throws -> Data { var d = Data(); _ = try zip.extract(e) { d.append($0) }; return d }
        guard let entry = zip.first(where: {
            let p = $0.path.split(separator: "/")
            return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
        }), let info = try PropertyListSerialization.propertyList(from: data(entry), format: nil) as? [String: Any],
              let bundle = info["CFBundleIdentifier"] as? String else { throw Failure("IPA non valido") }
        let root = String(entry.path.dropLast("Info.plist".count))
        let primary = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        let icon = (primary?["CFBundleIconFiles"] as? [String])?.last.flatMap { name in
            zip.filter { $0.path.hasPrefix(root + name) && $0.path.hasSuffix(".png") }
                .max { $0.uncompressedSize < $1.uncompressedSize }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return AppItem(id: id,
                       name: (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String ?? "App",
                       bundle: bundle,
                       version: info["CFBundleShortVersionString"] as? String ?? "1.0",
                       size: size, icon: icon.flatMap { try? data($0) })
    }
}

enum Signer {
    static func sign(_ item: AppItem, cert: Cert, options o: Options) throws -> SignedApp {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("work")
        try? fm.removeItem(at: work)
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        try fm.unzipItem(at: item.url, to: work)
        Trace.log("unzip ok")

        let payload = work.appendingPathComponent("Payload")
        guard let app = try fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw Failure("IPA non valido") }

        if !o.dylibs.isEmpty {
            guard let exe = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist"))?["CFBundleExecutable"] as? String
            else { throw Failure("Eseguibile non trovato") }
            for lib in o.dylibs {
                try Files.copy(lib, to: app.appendingPathComponent(lib.lastPathComponent))
                guard Zsign.injectDyLib(appExecutable: app.appendingPathComponent(exe).path,
                                        with: "@executable_path/\(lib.lastPathComponent)", weak: false)
                else { throw Failure("Iniezione fallita: \(lib.lastPathComponent)") }
            }
        }

        if o.removePlugins { for d in ["PlugIns", "Watch"] { try? fm.removeItem(at: app.appendingPathComponent(d)) } }
        let infoURL = app.appendingPathComponent("Info.plist")
        if o.fileSharing || o.proMotion || o.removeDevices || o.forceStyle != 0, let info = NSMutableDictionary(contentsOf: infoURL) {
            if o.fileSharing {
                info.setObject(true, forKey: "UIFileSharingEnabled" as NSString)
                info.setObject(true, forKey: "LSSupportsOpeningDocumentsInPlace" as NSString)
            }
            if o.proMotion { info.setObject(true, forKey: "CADisableMinimumFrameDurationOnPhone" as NSString) }
            if o.removeDevices { info.removeObject(forKey: "UISupportedDevices") }
            if o.forceStyle != 0 { info.setObject(o.forceStyle == 1 ? "Light" : "Dark", forKey: "UIUserInterfaceStyle" as NSString) }
            info.write(to: infoURL, atomically: true)
        }
        let name = o.name.isEmpty ? item.name : o.name
        let bundle = o.bundle.isEmpty ? item.bundle : o.bundle
        let version = o.version.isEmpty ? item.version : o.version
        Trace.log("sign: start")
        guard Zsign.sign(appPath: app.path,
                         provisionPath: cert.profile.path,
                         p12Path: cert.p12.path,
                         p12Password: Keychain.get(cert.id),
                         customIdentifier: bundle == item.bundle ? "" : bundle,
                         customName: name == item.name ? "" : name,
                         customVersion: version == item.version ? "" : version)
        else { throw Failure("Firma fallita: controlla password, certificato e profilo") }
        Trace.log("sign: ok")

        let out = fm.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".ipa")
        try? fm.removeItem(at: out)
        try fm.zipItem(at: payload, to: out)
        Trace.log("zip ok")
        return SignedApp(ipa: out, id: bundle, name: name, version: version)
    }
}

enum Trace {
    static let file = URL.documentsDirectory.appendingPathComponent("trace.txt")
    static var text: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
    static func reset() { try? "".write(to: file, atomically: false, encoding: .utf8) }
    static func log(_ s: String) { try? (text + s + "\n").write(to: file, atomically: false, encoding: .utf8) }
}

/// Esegue codice nativo (zsign) su un thread con 16 MB di stack.
enum Work {
    static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            let thread = Thread { cont.resume(with: Result { try body() }) }
            thread.stackSize = 16 << 20
            thread.start()
        }
    }
}

struct RepoApp: Identifiable {
    let id: String
    let name, bundle, version, subtitle, desc: String
    let icon: URL?
    let download: URL
    var size = 0
    var shots: [URL] = []
}

struct RepoInfo {
    let name, desc: String
    let icon: URL?
    let apps: [RepoApp]
}

enum Repo {
    static func fetch(_ url: URL) async throws -> RepoInfo {
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure("Sorgente non valida") }
        let apps = (j["apps"] as? [[String: Any]] ?? []).compactMap { a -> RepoApp? in
            let v = (a["versions"] as? [[String: Any]])?.first
            let link = (v?["downloadURL"] ?? a["downloadURL"]) as? String
            let version = (v?["version"] ?? a["version"]) as? String
            let subtitle = (a["subtitle"] ?? a["developerName"]) as? String
            let desc = (v?["localizedDescription"] ?? a["localizedDescription"]) as? String
            let size = (v?["size"] ?? a["size"]) as? Int
            let shots = (a["screenshotURLs"] as? [String] ?? []).compactMap { URL(string: $0) }
            let icon = (a["iconURL"] as? String).flatMap { URL(string: $0) }
            guard let name = a["name"] as? String, let bundle = a["bundleIdentifier"] as? String,
                  let link, let dl = URL(string: link) else { return nil }
            return RepoApp(id: bundle + link, name: name, bundle: bundle, version: version ?? "",
                           subtitle: subtitle ?? "", desc: desc ?? "", icon: icon, download: dl,
                           size: size ?? 0, shots: shots)
        }
        let icon = (j["iconURL"] as? String).flatMap { URL(string: $0) } ?? apps.first?.icon
        return RepoInfo(name: j["name"] as? String ?? url.host ?? "Sorgente",
                        desc: j["description"] as? String ?? "", icon: icon, apps: apps)
    }
}

extension Cert {
    var details: [String: Any] {
        guard let data = try? Data(contentsOf: profile),
              let a = data.range(of: Data("<?xml".utf8)), let b = data.range(of: Data("</plist>".utf8)),
              let p = try? PropertyListSerialization.propertyList(from: data[a.lowerBound..<b.upperBound], format: nil) as? [String: Any]
        else { return [:] }
        return p
    }
}
