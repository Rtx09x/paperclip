#if canImport(PaperClipCore)
import SwiftUI
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins

struct FileDevicesView: View {
    @ObservedObject var devices: FileDevices
    #if os(macOS)
    @AppStorage("fileDropTarget") private var preferred = "phone"
    #endif
    @State private var textDestination: FilePeer?
    @State private var draft = ""
    #if os(iOS)
    @State private var scanning = false
    #endif
    @State private var address = ""
    @State private var destination: FilePeer?
    @State private var removing: FilePeer?
    @State private var importing = false
    @State private var pickerError = ""
    @Environment(\.scenePhase) private var scene

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            #if os(macOS)
            Text("Sharing stays on until you stop it. Paired devices can save files to Downloads/PaperClip/Devices. Press Option during a notch drag to switch destinations.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if devices.running && !devices.peers.isEmpty {
                Picker("Preferred notch destination", selection: $preferred) {
                    Text("Paired phone when available").tag("phone")
                    ForEach(devices.peers) { peer in
                        Text(devices.label(for: peer)).tag(peer.id)
                    }
                }
            }
            #else
            Text("Keep this screen open to share. Paired devices can save files here. Your clipboard and notifications stay private.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            #endif
            if let file = devices.sharedFile {
                HStack {
                    Text(file.lastPathComponent).lineLimit(2)
                    Button("Cancel") { devices.sharedFile = nil }
                }
            }
            if devices.running {
                ForEach(devices.peers) { peer in
                    HStack {
                        Image(systemName: "desktopcomputer")
                        Text(peer.name).lineLimit(2)
                        if devices.peers.filter({ $0.name == peer.name }).count > 1 {
                            Text(peer.id.prefix(5)).font(.caption.monospaced())
                        }
                        Spacer()
                        if let file = devices.sharedFile {
                            Button("Send here") { Task { await devices.send([file], to: peer) } }
                        } else {
                            Menu("Send") {
                                Button("Files…") { destination = peer; importing = true }
                                Button("Text or link…") { draft = ""; textDestination = peer }
                            }.fixedSize()
                        }
                        Button(role: .destructive) { removing = peer } label: {
                            Image(systemName: "minus.circle")
                        }.accessibilityLabel("Forget \(peer.name)")
                    }
                    .disabled(devices.busy)
                    #if os(macOS)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard !devices.busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
                        Task { await devices.send(urls, to: peer) }
                        return true
                    }
                    #endif
                    Toggle("Receive files from " + devices.label(for: peer), isOn: Binding(
                        get: { peer.receiveFiles },
                        set: { allowed in
                            Task { await devices.perform(allowed ? "enableFiles" : "disableFiles", ["id":peer.id]) }
                        }
                    )).disabled(devices.busy).controlSize(.small)
                    #if os(macOS)
                    ForEach(devices.pending.filter { $0.peer == peer.id }) { file in
                        HStack {
                            Text(file.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Retry") { Task { await devices.perform("retry", ["id":file.id]) } }
                            Button("Clear") { Task { await devices.perform("discard", ["id":file.id]) } }
                        }.disabled(devices.busy)
                    }
                    #endif
                    if let token = peer.textToken {
                        Button("Copy shared text from " + devices.label(for: peer)) {
                            Task {
                                await devices.perform("takeText", ["id": peer.id, "token": token])
                                await devices.perform("status")
                            }
                        }.disabled(devices.busy)
                    }
                }
                Divider()
                if devices.invitation.isEmpty {
                    TextField("Private pairing address", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    HStack {
                        Button("Pair") {
                            let code = address
                            Task { if await devices.perform("pair", ["code":code]) { address = ""; await devices.perform("status") } }
                        }.disabled(address.isEmpty)
                        #if os(iOS)
                        if PairScanner.supported { Button("Scan QR") { scanning = true } }
                        #endif
                        Button("Show my code") { Task { await devices.perform("invite") } }
                    }.disabled(devices.busy)
                } else {
                    if let image = qr(devices.invitation) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .frame(width: 182, height: 182).padding(10).background(.white)
                    }
                    Text("Private for three minutes. Share only with your own device.").font(.caption)
                    Text(devices.invitation).textSelection(.enabled).font(.caption.monospaced())
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Cancel pairing") { Task { await devices.perform("cancelInvite") } }
                }
                HStack {
                    #if os(macOS)
                    Button("Received files") { NSWorkspace.shared.open(devices.inbox) }
                    #else
                    Text("Find received files in the PaperClip folder in Files.").font(.footnote)
                    #endif
                    Spacer()
                    Button("Stop sharing") {
                        #if os(macOS)
                        UserDefaults.standard.set(false, forKey: "fileDevicesEnabled")
                        #endif
                        devices.stop()
                    }
                }
            } else {
                Button("Start file sharing") { Task { await devices.start() } }.disabled(devices.busy)
            }
            if let progress = devices.sending {
                HStack {
                    ProgressView(value: Double(progress.sent), total: Double(max(1, progress.size)))
                    Button("Cancel") { devices.cancel(progress.id) }
                }
            } else if devices.busy { ProgressView().controlSize(.small) }
            if !devices.status.isEmpty { Text(devices.status).font(.callout).textSelection(.enabled) }
            if !pickerError.isEmpty { Text(pickerError).foregroundStyle(.red) }
        }
        .task(id: devices.running) {
            while devices.running && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
                guard devices.running else { break }
                await devices.perform("status")
            }
        }
        .sheet(item: $textDestination, onDismiss: { draft = "" }) { peer in
            VStack(alignment: .leading, spacing: 16) {
                Text("Send to " + devices.label(for: peer)).font(.headline)
                TextField("Text or link", text: $draft, axis: .vertical)
                    .lineLimit(3...8).textFieldStyle(.roundedBorder)
                Text("Available to copy for two minutes.").foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { textDestination = nil }
                    Spacer()
                    Button("Send") {
                        let text = draft
                        Task {
                            if await devices.perform("shareText", ["id":peer.id, "text":text]) {
                                textDestination = nil
                            }
                        }
                    }.disabled(devices.busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !devices.status.isEmpty { Text(devices.status).font(.caption) }
            }.padding(24).frame(minWidth: 300)
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #endif
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let destination else { return }
            do {
                let urls = try result.get()
                pickerError = ""
                Task { await devices.send(urls, to: destination) }
            } catch { pickerError = error.localizedDescription }
        }
        .confirmationDialog("Forget this device?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { peer in
            Button("Forget \(peer.name)", role: .destructive) {
                Task {
                    if await devices.perform("forget", ["id":peer.id]) {
                        #if os(macOS)
                        if preferred == peer.id { preferred = "phone" }
                        #endif
                    }
                }
            }
        }
        #if os(macOS)
        .onDisappear {
            if !devices.invitation.isEmpty { Task { await devices.perform("cancelInvite") } }
        }
        #else
        .sheet(isPresented: $scanning) {
            NavigationStack {
                PairScanner { code in
                    if let code { address = code }
                    else { pickerError = "Camera unavailable. Paste the private address instead." }
                    scanning = false
                }
                .navigationTitle("Scan a PaperClip code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { scanning = false } }
            }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            devices.sharedFile = url
            Task { await devices.start() }
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { devices.stop() }
        }
        #endif
    }

    private func qr(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
#endif
