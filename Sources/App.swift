import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    static let colors: [(String, Color)] = [("indigo", .indigo), ("blue", .blue), ("teal", .teal), ("green", .green), ("orange", .orange), ("pink", .pink)]
    static func color(_ name: String) -> Color { colors.first { $0.0 == name }?.1 ?? .indigo }
}

@main struct LoresignApp: App {
    @State private var store = Store()
    @AppStorage("tint") private var tint = "indigo"
    @AppStorage("scheme") private var scheme = 0
    @AppStorage("keepAwake") private var keepAwake = false

    var body: some Scene {
        WindowGroup {
            TabView {
                LibraryView().tabItem { Label("Libreria", systemImage: "square.stack.3d.up.fill") }
                SourcesView().tabItem { Label("Sorgenti", systemImage: "globe") }
                CertsView().tabItem { Label("Certificati", systemImage: "checkmark.seal.fill") }
                SettingsView().tabItem { Label("Impostazioni", systemImage: "gearshape.fill") }
            }
            .environment(store)
            .tint(Theme.color(tint))
            .preferredColorScheme([nil, ColorScheme.light, .dark][scheme])
            .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
            .onChange(of: keepAwake) { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var multiple = false
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.isPresented = false
            parent.onPick(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { parent.isPresented = false }
    }
}

struct Banner: View {
    let text: String
    var body: some View {
        Text(text).font(.footnote).padding(12).frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding()
    }
}

struct Icon: View {
    let data: Data?
    let size: CGFloat
    var body: some View {
        Group {
            if let data, let img = UIImage(data: data) { Image(uiImage: img).resizable() }
            else { Image(systemName: "app.dashed").resizable().padding(size * 0.25).foregroundStyle(.secondary).background(.quaternary) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}

struct LibraryView: View {
    @Environment(Store.self) private var store
    @State private var importing = false
    @State private var selected: AppItem?
    @State private var message: String?
    @State private var query = ""
    @State private var showSigned = false
    @AppStorage("sort") private var sort = 0

    private var visible: [AppItem] {
        var list = store.apps.filter { app in
            let matches = query.isEmpty || app.name.localizedCaseInsensitiveContains(query)
            return (app.signedAt != nil) == showSigned && matches
        }
        if sort == 1 { list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        if sort == 2 { list.sort { $0.size > $1.size } }
        return list
    }

    private func subtitle(_ app: AppItem) -> String {
        var s = "\(app.version) · " + ByteCountFormatter.string(fromByteCount: Int64(app.size), countStyle: .file)
        if let d = app.signedAt { s += " · " + d.formatted(date: .abbreviated, time: .omitted) }
        return s
    }

    private func act(_ app: AppItem) {
        guard app.signedAt != nil else { selected = app; return }
        do {
            try Installer.shared.install(SignedApp(ipa: app.url, id: app.bundle, name: app.name, version: app.version))
            message = "Tocca Installa e lascia Loresign aperta finché finisce."
        } catch { message = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Vista", selection: $showSigned) {
                    Text("Importate").tag(false); Text("Firmate").tag(true)
                }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                ForEach(visible) { app in
                    HStack(spacing: 12) {
                        Icon(data: app.icon, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.headline)
                            Text(subtitle(app))
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(app.bundle).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer()
                        Button(app.signedAt == nil ? "Firma" : "Installa") { act(app) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).bold()
                    }
                    .padding(.vertical, 4)
                    .swipeActions { Button("Elimina", role: .destructive) { store.delete(app) } }
                    .contextMenu {
                        ShareLink(item: app.url) { Label("Condividi IPA", systemImage: "square.and.arrow.up") }
                        Button("Elimina", systemImage: "trash", role: .destructive) { store.delete(app) }
                    }
                }
            }
            .overlay {
                if store.apps.isEmpty {
                    ContentUnavailableView("Nessuna app", systemImage: "square.and.arrow.down",
                                           description: Text("Tocca + per importare un file .ipa"))
                }
            }
            .searchable(text: $query)
            .navigationTitle("Libreria")
            .toolbar {
                ToolbarItem {
                    Menu {
                        Picker("Ordina", selection: $sort) {
                            Text("Recenti").tag(0); Text("Nome").tag(1); Text("Dimensione").tag(2)
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                }
                ToolbarItem { Button("Importa", systemImage: "plus") { importing = true } }
            }
            .fullScreenCover(isPresented: $importing) { DocumentPicker(isPresented: $importing, multiple: true) { urls in
                message = "Importo…"
                Task {
                    var failure: String?
                    for url in urls {
                        do { store.add(try await Task.detached { try Store.prepare(url) }.value) }
                        catch { failure = "\(url.lastPathComponent): \(error.localizedDescription)" }
                    }
                    message = failure
                }
            } }
            .sheet(item: $selected) { SignView(app: $0) }
            .safeAreaInset(edge: .bottom) { if let message { Banner(text: message) } }
        }
    }
}

struct SignView: View {
    let app: AppItem
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cert") private var certID = ""
    @State private var options: Options
    @State private var picking = false
    @State private var busy = false
    @State private var status = ""
    @State private var signed: URL?

    init(app: AppItem) {
        self.app = app
        var o = Options(name: app.name, bundle: app.bundle, version: app.version)
        let d = UserDefaults.standard
        o.fileSharing = d.bool(forKey: "optFileSharing"); o.proMotion = d.bool(forKey: "optProMotion")
        o.removePlugins = d.bool(forKey: "optPlugins"); o.removeDevices = d.bool(forKey: "optDevices")
        _options = State(initialValue: o)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Icon(data: app.icon, size: 96)
                        Text(app.name).font(.title2.bold())
                    }.frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section("Personalizza") {
                    LabeledContent("Nome") { TextField("Nome", text: $options.name).multilineTextAlignment(.trailing) }
                    LabeledContent("Bundle ID") {
                        TextField("Bundle ID", text: $options.bundle).multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    LabeledContent("Versione") { TextField("Versione", text: $options.version).multilineTextAlignment(.trailing) }
                }
                Section("Certificato") {
                    if store.certs.isEmpty { Text("Aggiungilo nella tab Certificati").foregroundStyle(.secondary) }
                    else {
                        Picker("Certificato", selection: Binding(get: { store.cert(certID)?.id.uuidString ?? "" }, set: { certID = $0 })) {
                            ForEach(store.certs) { Text($0.name).tag($0.id.uuidString) }
                        }
                    }
                }
                Section {
                    ForEach(options.dylibs, id: \.self) { Label($0.lastPathComponent, systemImage: "puzzlepiece.extension") }
                        .onDelete { options.dylibs.remove(atOffsets: $0) }
                    Button("Aggiungi .dylib", systemImage: "plus") { picking = true }
                } header: { Text("Dylib da iniettare") } footer: { Text("Solo dylib autonomi: quelli che richiedono Substrate non partono.") }
                Section("Opzioni") {
                    Toggle("Condivisione file (app File)", isOn: $options.fileSharing)
                    Toggle("ProMotion 120 Hz", isOn: $options.proMotion)
                    Toggle("Rimuovi estensioni e Watch", isOn: $options.removePlugins)
                    Toggle("Rimuovi dispositivi supportati", isOn: $options.removeDevices)
                    Picker("Tema dell'app", selection: $options.forceStyle) {
                        Text("Automatico").tag(0); Text("Chiaro").tag(1); Text("Scuro").tag(2)
                    }
                }
                if let signed { Section { ShareLink("Condividi IPA firmato", item: signed) } }
                if !status.isEmpty { Section { Text(status).font(.footnote) } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: run) {
                    Group { if busy { ProgressView() } else { Text("Firma e installa").bold() } }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                .padding().background(.bar)
                .disabled(busy || store.cert(certID) == nil)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Chiudi") { dismiss() } }
            .sheet(isPresented: $picking) { DocumentPicker(isPresented: $picking) { urls in
                do {
                    guard let src = urls.first, src.pathExtension.lowercased() == "dylib" else { throw Failure("Serve un file .dylib") }
                    let dst = FileManager.default.temporaryDirectory.appendingPathComponent(src.lastPathComponent)
                    try Files.copy(src, to: dst)
                    if !options.dylibs.contains(dst) { options.dylibs.append(dst) }
                } catch { status = error.localizedDescription }
            } }
        }
        .interactiveDismissDisabled(busy)
    }

    private func run() {
        guard let cert = store.cert(certID) else { return }
        busy = true; status = "Firmo…"
        let opts = options, item = app
        Trace.reset(); Trace.log("tap")
        Task {
            do {
                let result = try await Work.run { try Signer.sign(item, cert: cert, options: opts) }
                signed = result.ipa
                try store.addSigned(result, from: item)
                Trace.log("install: start")
                try Installer.shared.install(result)
                Trace.log("install: ok")
                status = "Tocca Installa e lascia Loresign aperta finché finisce."
                if UserDefaults.standard.bool(forKey: "haptics") { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            } catch { status = error.localizedDescription }
            busy = false
        }
    }
}

struct CertsView: View {
    @Environment(Store.self) private var store
    @AppStorage("cert") private var certID = ""
    @State private var adding = false
    @State private var details: Cert?

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.certs) { c in
                    let status = state(c)
                    Button { certID = c.id.uuidString } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "checkmark.seal.fill").font(.title).foregroundStyle(status.1)
                            VStack(alignment: .leading) {
                                Text(c.name).font(.headline).foregroundStyle(.primary)
                                Text(status.0).font(.subheadline).foregroundStyle(status.1)
                            }
                            Spacer()
                            if store.cert(certID)?.id == c.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        }
                    }
                    .swipeActions { Button("Elimina", role: .destructive) { store.delete(c) } }
                    .contextMenu {
                        Button("Usa questo certificato", systemImage: "checkmark.circle") { certID = c.id.uuidString }
                        Button("Informazioni complete", systemImage: "info.circle") { details = c }
                        Button("Elimina", systemImage: "trash", role: .destructive) { store.delete(c) }
                    } preview: { CertPreview(info: CertInfo(c)) }
                }
            }
            .overlay {
                if store.certs.isEmpty {
                    ContentUnavailableView("Nessun certificato", systemImage: "checkmark.seal",
                                           description: Text("Aggiungi un .p12 e il suo .mobileprovision"))
                }
            }
            .navigationTitle("Certificati")
            .toolbar { Button("Aggiungi", systemImage: "plus") { adding = true } }
            .sheet(isPresented: $adding) { AddCertView() }
            .navigationDestination(item: $details) { CertInfoView(info: CertInfo($0)) }
        }
    }

    private func state(_ c: Cert) -> (String, Color) {
        guard let exp = c.expires else { return ("Scadenza sconosciuta", .secondary) }
        if exp < .now { return ("Scaduto", .red) }
        let days = Calendar.current.dateComponents([.day], from: .now, to: exp).day ?? 0
        return ("Scade il \(exp.formatted(date: .abbreviated, time: .omitted))", days < 14 ? .orange : .green)
    }
}

struct AddCertView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var p12: URL?
    @State private var profile: URL?
    @State private var password = ""
    @State private var picking = false
    @State private var kind = "p12"
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                pickRow("Certificato .p12", file: p12, kind: "p12")
                pickRow("Profilo .mobileprovision", file: profile, kind: "mobileprovision")
                SecureField("Password del .p12", text: $password)
            }
            .navigationTitle("Nuovo certificato")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        do { try store.addCert(p12: p12!, profile: profile!, password: password); dismiss() }
                        catch { self.message = error.localizedDescription }
                    }.disabled(p12 == nil || profile == nil)
                }
            }
            .sheet(isPresented: $picking) { DocumentPicker(isPresented: $picking) { urls in
                guard let url = urls.first else { return }
                guard url.pathExtension.lowercased() == kind else { message = "Serve un file .\(kind)"; return }
                if kind == "p12" { p12 = url } else { profile = url }
            } }
            .safeAreaInset(edge: .bottom) { if let message { Banner(text: message) } }
        }
    }

    private func pickRow(_ title: String, file: URL?, kind: String) -> some View {
        Button { self.kind = kind; picking = true } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if let file { Text(file.lastPathComponent).lineLimit(1).foregroundStyle(.secondary); Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                else { Image(systemName: "plus.circle").foregroundStyle(.tint) }
            }
        }
    }
}

struct SettingsView: View {
    @AppStorage("tint") private var tint = "indigo"
    @AppStorage("scheme") private var scheme = 0
    @State private var trace = Trace.text
    @AppStorage("optFileSharing") private var optFileSharing = false
    @AppStorage("optProMotion") private var optProMotion = false
    @AppStorage("optPlugins") private var optPlugins = false
    @AppStorage("optDevices") private var optDevices = false
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("haptics") private var haptics = false
    @Environment(Store.self) private var store
    @State private var used = Files.size(Files.dir("Apps"))

    var body: some View {
        NavigationStack {
            Form {
                Section("Aspetto") {
                    Picker("Tema", selection: $scheme) {
                        Text("Sistema").tag(0); Text("Chiaro").tag(1); Text("Scuro").tag(2)
                    }.pickerStyle(.segmented)
                    HStack {
                        ForEach(Theme.colors, id: \.0) { name, color in
                            Circle().fill(color).frame(width: 34, height: 34)
                                .overlay { if tint == name { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white) } }
                                .onTapGesture { tint = name }
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                Section("Opzioni di firma predefinite") {
                    Toggle("Condivisione file (app File)", isOn: $optFileSharing)
                    Toggle("ProMotion 120 Hz", isOn: $optProMotion)
                    Toggle("Rimuovi estensioni e Watch", isOn: $optPlugins)
                    Toggle("Rimuovi dispositivi supportati", isOn: $optDevices)
                }
                Section("Generale") {
                    Toggle("Mantieni lo schermo acceso", isOn: $keepAwake)
                    Toggle("Feedback aptico", isOn: $haptics)
                }
                Section("Archivio") {
                    LabeledContent("Spazio usato", value: ByteCountFormatter.string(fromByteCount: used, countStyle: .file))
                    Button("Elimina app firmate", role: .destructive) {
                        store.clearSigned()
                        used = Files.size(Files.dir("Apps"))
                    }
                    Button("Svuota file temporanei", role: .destructive) {
                        let fm = FileManager.default
                        for u in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
                        used = Files.size(Files.dir("Apps"))
                    }
                }
                Section("Info") {
                    LabeledContent("Versione", value: "2.1")
                    LabeledContent("Installazione", value: "Server locale")
                }
                Section("Diagnostica") {
                    Text(trace.isEmpty ? "Nessun log" : trace).font(.caption.monospaced())
                    Button("Aggiorna") { trace = Trace.text }
                }
            }
            .navigationTitle("Impostazioni")
        }
    }
}

struct PreviewURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct RemoteIcon: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        AsyncImage(url: url) { $0.resizable() } placeholder: { Color.gray.opacity(0.2) }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}

struct RepoHeader: View {
    let info: RepoInfo
    var body: some View {
        HStack(spacing: 14) {
            RemoteIcon(url: info.icon, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(info.name).font(.title3.bold())
                if !info.desc.isEmpty { Text(info.desc).font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
                Text("\(info.apps.count) app").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

struct SourcesView: View {
    @State private var urls = UserDefaults.standard.stringArray(forKey: "sources") ?? []
    @State private var adding = false
    @State private var text = ""
    @State private var preview: PreviewURL?

    private func save() { UserDefaults.standard.set(urls, forKey: "sources") }

    var body: some View {
        NavigationStack {
            List {
                ForEach(urls, id: \.self) { s in
                    if let url = URL(string: s) {
                        NavigationLink { SourceView(url: url) } label: { SourceRow(url: url) }
                    }
                }
                .onDelete { urls.remove(atOffsets: $0); save() }
            }
            .overlay {
                if urls.isEmpty {
                    ContentUnavailableView("Nessuna sorgente", systemImage: "globe",
                                           description: Text("Aggiungi l'URL di un repository in formato AltStore"))
                }
            }
            .navigationTitle("Sorgenti")
            .toolbar { Button("Aggiungi", systemImage: "plus") { text = ""; adding = true } }
            .alert("Nuova sorgente", isPresented: $adding) {
                TextField("https://…", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Anteprima") {
                    let t = text.trimmingCharacters(in: .whitespaces)
                    guard let u = URL(string: t), u.scheme?.hasPrefix("http") == true else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { preview = PreviewURL(url: u) }
                }
                Button("Annulla", role: .cancel) {}
            }
            .sheet(item: $preview) { p in
                SourcePreview(url: p.url) {
                    if !urls.contains(p.url.absoluteString) { urls.append(p.url.absoluteString); save() }
                }
            }
        }
    }
}

struct SourceRow: View {
    let url: URL
    @State private var info: RepoInfo?

    var body: some View {
        HStack(spacing: 12) {
            RemoteIcon(url: info?.icon, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(info?.name ?? url.host ?? "Sorgente").font(.headline)
                Text(info.map { "\($0.apps.count) app" } ?? url.absoluteString)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .task { info = try? await Repo.fetch(url) }
    }
}

struct SourcePreview: View {
    let url: URL
    let onAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var info: RepoInfo?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let info {
                    List {
                        Section { RepoHeader(info: info) }
                        Section("App") {
                            ForEach(info.apps) { app in
                                HStack(spacing: 12) {
                                    RemoteIcon(url: app.icon, size: 44)
                                    VStack(alignment: .leading) {
                                        Text(app.name).font(.headline)
                                        Text("\(app.version) · \(app.subtitle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                } else if let error {
                    ContentUnavailableView("Sorgente non valida", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Anteprima")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Aggiungi") { onAdd(); dismiss() }.disabled(info == nil) }
            }
            .task {
                do { info = try await Repo.fetch(url) } catch { self.error = error.localizedDescription }
            }
        }
    }
}

struct SourceView: View {
    let url: URL
    @Environment(Store.self) private var store
    @State private var info: RepoInfo?
    @State private var message: String?

    var body: some View {
        List {
            if let info {
                Section { RepoHeader(info: info) }
                Section("App") {
                    ForEach(info.apps) { app in
                        NavigationLink { AppDetail(app: app) { await get(app) } } label: {
                            HStack(spacing: 12) {
                                RemoteIcon(url: app.icon, size: 52)
                                VStack(alignment: .leading) {
                                    Text(app.name).font(.headline)
                                    Text("\(app.version) · \(app.subtitle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button("Ottieni") {
                                    Task { message = "Scarico \(app.name)…"; message = await get(app) }
                                }
                                .buttonStyle(.bordered).buttonBorderShape(.capsule).bold()
                            }
                        }
                    }
                }
            }
        }
        .overlay { if info == nil && message == nil { ProgressView() } }
        .navigationTitle(info?.name ?? url.host ?? "Sorgente")
        .safeAreaInset(edge: .bottom) { if let message { Banner(text: message) } }
        .task {
            do { info = try await Repo.fetch(url) } catch { message = error.localizedDescription }
        }
    }

    private func get(_ app: RepoApp) async -> String {
        do {
            let (tmp, _) = try await URLSession.shared.download(from: app.download)
            store.add(try await Task.detached { try Store.prepare(tmp) }.value)
            return "\(app.name) aggiunta alla libreria"
        } catch { return error.localizedDescription }
    }
}

struct AppDetail: View {
    let app: RepoApp
    let onGet: () async -> String
    @State private var status = ""

    private var meta: String {
        var s = "Versione \(app.version)"
        if app.size > 0 { s += " · " + ByteCountFormatter.string(fromByteCount: Int64(app.size), countStyle: .file) }
        return s
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    RemoteIcon(url: app.icon, size: 88)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title2.bold())
                        Text(app.subtitle).font(.subheadline).foregroundStyle(.secondary)
                        Button("Ottieni") { Task { status = "Scarico…"; status = await onGet() } }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).bold()
                    }
                }
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.tint) }
                Text(meta).font(.footnote).foregroundStyle(.secondary)
                if !app.shots.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(app.shots, id: \.self) { u in
                                AsyncImage(url: u) { $0.resizable().scaledToFit() } placeholder: { Color.gray.opacity(0.2) }
                                    .frame(height: 340)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    }
                }
                if !app.desc.isEmpty { Text(app.desc) }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CertInfo {
    let rows: [(String, String)]
    let entitlements: [(String, String)]

    init(_ c: Cert) {
        let d = c.details
        let ent = d["Entitlements"] as? [String: Any] ?? [:]
        var type = "Ad hoc / Distribuzione"
        if d["ProvisionsAllDevices"] as? Bool == true { type = "Enterprise" }
        else if ent["get-task-allow"] as? Bool == true { type = "Sviluppo" }
        var r: [(String, String)] = [("Nome", c.name)]
        if let t = d["TeamName"] as? String { r.append(("Team", t)) }
        if let t = (d["TeamIdentifier"] as? [String])?.first { r.append(("Team ID", t)) }
        r.append(("Tipo", type))
        if let n = (d["ProvisionedDevices"] as? [String])?.count { r.append(("Dispositivi", "\(n)")) }
        if let e = d["ExpirationDate"] as? Date { r.append(("Scadenza", e.formatted(date: .long, time: .shortened))) }
        if let e = d["CreationDate"] as? Date { r.append(("Creato", e.formatted(date: .long, time: .omitted))) }
        if let u = d["UUID"] as? String { r.append(("UUID", u)) }
        rows = r
        entitlements = ent.keys.sorted().map { key in (key, String(describing: ent[key] ?? "")) }
    }
}

struct CertInfoView: View {
    let info: CertInfo
    var body: some View {
        List {
            Section("Certificato") {
                ForEach(info.rows, id: \.0) { row in LabeledContent(row.0, value: row.1) }
            }
            Section("Entitlements (\(info.entitlements.count))") {
                ForEach(info.entitlements, id: \.0) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.0).font(.caption.bold())
                        Text(e.1).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Informazioni")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CertPreview: View {
    let info: CertInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(info.rows.prefix(7), id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(.secondary)
                    Spacer()
                    Text(row.1).lineLimit(1)
                }
                .font(.footnote)
            }
            Divider()
            Text("Entitlements: \(info.entitlements.count)").font(.footnote.bold())
            ForEach(info.entitlements.prefix(6), id: \.0) { e in
                Text(e.0).font(.caption2.monospaced()).lineLimit(1)
            }
        }
        .padding()
        .frame(width: 320)
    }
}
