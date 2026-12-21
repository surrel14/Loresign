import SwiftUI

@main struct FirmaIPAApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

enum Slot: String, CaseIterable {
    case ipa, p12, mobileprovision
    var title: String {
        switch self {
        case .ipa: return "App (.ipa)"
        case .p12: return "Certificato (.p12)"
        case .mobileprovision: return "Profilo (.mobileprovision)"
        }
    }
    var url: URL { URL.documentsDirectory.appendingPathComponent("current.\(rawValue)") }
}

struct ContentView: View {
    @State private var slot = Slot.ipa
    @State private var picking = false
    @State private var loaded: Set<Slot> = []
    @State private var password = ""
    @State private var bundleID = ""
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section("File") {
                    ForEach(Slot.allCases, id: \.self) { s in
                        Button { slot = s; picking = true } label: {
                            Label(s.title, systemImage: loaded.contains(s) ? "checkmark.circle.fill" : "plus.circle")
                        }
                    }
                }
                Section("Firma") {
                    SecureField("Password del .p12", text: $password)
                    TextField("Nuovo bundle ID (facoltativo)", text: $bundleID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    Button("Firma e installa", action: run)
                        .disabled(busy || loaded.count < 3)
                    if busy { ProgressView() }
                } footer: { Text(status) }
            }
            .navigationTitle("FirmaIPA")
        }
        .disabled(busy)
        .onAppear { loaded = Set(Slot.allCases.filter { FileManager.default.fileExists(atPath: $0.url.path) }) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], onCompletion: importFile)
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let src = try result.get()
            guard src.pathExtension.lowercased() == slot.rawValue else { throw Failure("Serve un file .\(slot.rawValue)") }
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: slot.url)
            loaded.remove(slot)
            try FileManager.default.copyItem(at: src, to: slot.url)
            loaded.insert(slot)
            status = ""
        } catch { status = error.localizedDescription }
    }

    private func run() {
        busy = true
        status = "Firmo…"
        let pwd = password, bid = bundleID
        Task {
            do {
                let app = try await Task.detached { try Signer.sign(password: pwd, bundleID: bid) }.value
                try Installer.shared.install(app)
                status = "Tocca Installa e lascia FirmaIPA aperta finché finisce."
            } catch { status = error.localizedDescription }
            busy = false
        }
    }
}
