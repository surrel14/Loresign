import Foundation
import ZIPFoundation
import Zsign

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct SignedApp { let ipa: URL; let id, name, version: String }

enum Signer {
    static func sign(password: String, bundleID: String) throws -> SignedApp {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("work")
        let out = fm.temporaryDirectory.appendingPathComponent("signed.ipa")
        try? fm.removeItem(at: work)
        try? fm.removeItem(at: out)
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        try fm.unzipItem(at: Slot.ipa.url, to: work)

        let payload = work.appendingPathComponent("Payload")
        guard let app = try fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw Failure("IPA non valido") }

        guard Zsign.sign(appPath: app.path,
                         provisionPath: Slot.mobileprovision.url.path,
                         p12Path: Slot.p12.url.path,
                         p12Password: password,
                         customIdentifier: bundleID)
        else { throw Failure("Firma fallita: controlla password, certificato e profilo") }

        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
              let id = info["CFBundleIdentifier"] as? String else { throw Failure("Info.plist illeggibile") }
        let name = (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String ?? "App"
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"

        try fm.zipItem(at: payload, to: out)
        return SignedApp(ipa: out, id: id, name: name, version: version)
    }
}
