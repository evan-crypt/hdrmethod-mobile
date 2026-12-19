import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var engine = Engine()
    @State private var players: Players?
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var copying = false
    @State private var notice: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Group {
                if engine.source == nil && !copying {
                    Welcome()
                } else {
                    form
                }
            }
            .navigationTitle("HDR Patcher")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { bar }
        }
        .background(alignment: .topLeading) {
            EngineHost(webView: engine.webView)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .photosPicker(isPresented: $picking, selection: $photo, matching: .videos, preferredItemEncoding: .current)
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            if case .success(let url) = result { importFile(url) }
        }
        .onChange(of: photo) { _, item in
            if let item { importPhoto(item) }
        }
        .onChange(of: engine.source) { _, url in
            players?.stop()
            players = url.map(Players.init)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { engine.wake() }
        }
        .onChange(of: engine.output) { _, url in
            players?.setResult(url)
        }
        .sensoryFeedback(.success, trigger: engine.phase == .done)
        .sensoryFeedback(.error, trigger: engine.error)
        .alert("Couldn't continue", isPresented: errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(engine.error ?? "")
        }
        .alert(notice ?? "", isPresented: noticeShown) {
            Button("OK", role: .cancel) {}
        }
    }

    @State private var picking = false

    private var errorShown: Binding<Bool> {
        Binding(get: { engine.error != nil }, set: { if !$0 { engine.error = nil } })
    }

    private var noticeShown: Binding<Bool> {
        Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }

    // MARK: Form

    private var form: some View {
        Form {
            Section {
                ZStack {
                    if let players {
                        CompareView(players: players)
                    } else {
                        Color.black
                        ProgressView()
                    }
                }
                .aspectRatio(max(players?.aspect ?? 16 / 9, 0.75), contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16))
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                if engine.output != nil {
                    Text("Drag the handle to compare. The HDR10 side plays in real HDR on supported screens.")
                }
            }

            Section {
                LabeledContent {
                    Text(ByteCountFormatter.string(fromByteCount: engine.sourceSize, countStyle: .file))
                } label: {
                    Label {
                        Text(engine.sourceName).lineLimit(1).truncationMode(.middle)
                    } icon: {
                        Image(systemName: "film")
                    }
                }
                if engine.phase == .loading || copying {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(copying ? "Importing video" : engine.status).foregroundStyle(.secondary)
                    }
                }
            }

            if !engine.rows.isEmpty {
                Section {
                    Slider(value: $engine.intensity, in: 0...100, step: 1) {
                        Text("Intensity")
                    } minimumValueLabel: {
                        Image(systemName: "sun.min")
                    } maximumValueLabel: {
                        Image(systemName: "sun.max.fill")
                    }
                    .disabled(engine.busy)
                } header: {
                    HStack {
                        Text("Intensity")
                        Spacer()
                        Text("\(Int(engine.intensity))%").monospacedDigit()
                    }
                } footer: {
                    Text("Peak brightness from 100 to 1000 nits. At 0% the video is still converted to 10-bit BT.2020 PQ.")
                }

                if !engine.sdr {
                    Section {
                        Toggle("Convert Anyway", isOn: $engine.force).disabled(engine.busy)
                    } footer: {
                        Text("This video is already HDR. Only turn this on if you know it's really SDR, or colors and brightness will be wrong.")
                    }
                }

                if let warning {
                    Section {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.subheadline)
                    }
                }

                Section("Details") {
                    ForEach(engine.rows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }
            }

            if engine.phase == .done {
                Section("Result") {
                    LabeledContent("File", value: engine.outputName)
                    LabeledContent("Size", value: engine.outputStats)
                    LabeledContent("Time", value: Duration.seconds(engine.finishedIn).formatted(.units(width: .abbreviated)))
                    LabeledContent("Format", value: "HEVC Main 10 · BT.2020 · PQ")
                }
            }
        }
        .contentMargins(.bottom, 24, for: .scrollContent)
    }

    private var warning: String? {
        var parts: [String] = []
        if !engine.encoder {
            parts.append("This device's web engine can't run the multithreaded encoder. Update iOS and try again.")
        }
        if !engine.dimensionsOk { parts.append("The video's size couldn't be read, so it can't be converted.") }
        if engine.inferred && engine.sdr { parts.append("Some color tags are missing, so the video is treated as BT.709 SDR.") }
        if engine.downscaled { parts.append("Larger than 1080p, so it will be scaled to \(engine.outputSize).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bar: some View {
        Group {
            switch engine.phase {
            case .empty:
                if !copying { pickButtons }
            case .loading:
                EmptyView()
            case .ready:
                Button(action: engine.convert) {
                    Label("Convert to HDR10", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .disabled(!engine.canConvert)
            case .converting:
                progressBar
            case .done:
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        Button(action: save) {
                            Label(saved ? "Saved" : "Save to Photos", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(saved)
                        if let output = engine.output {
                            ShareLink(item: output) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.headline)
                                    .frame(width: 28)
                            }
                            .buttonStyle(.glass)
                            .accessibilityLabel("Share")
                        }
                    }
                    .controlSize(.extraLarge)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var pickButtons: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                Button {
                    picking = true
                } label: {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                Button {
                    importing = true
                } label: {
                    Label("Browse Files", systemImage: "folder")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .controlSize(.extraLarge)
        }
    }

    private var progressBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(engine.status).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer()
                    TimelineView(.periodic(from: engine.startedAt, by: 1)) { context in
                        Text(Duration.seconds(context.date.timeIntervalSince(engine.startedAt)).formatted(.time(pattern: .minuteSecond)))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if let progress = engine.progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView(value: 0).opacity(0.4)
                }
            }
            Button(role: .cancel, action: engine.cancel) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .accessibilityLabel("Cancel")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if engine.source != nil {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("Choose from Photos", systemImage: "photo.on.rectangle") { picking = true }
                    Button("Browse Files", systemImage: "folder") { importing = true }
                    Divider()
                    Button("Clear", systemImage: "trash", role: .destructive) { engine.reset() }
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(engine.phase == .converting)
                .accessibilityLabel("New video")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section("Support the creator") {
                    Link(destination: URL(string: "https://www.tiktok.com/@spiritownsyou")!) {
                        Label("TikTok", systemImage: "music.note")
                    }
                    Link(destination: URL(string: "https://discord.gg/3CRdpaeNFD")!) {
                        Label("Discord", systemImage: "bubble.left.and.bubble.right")
                    }
                }
                Link(destination: URL(string: "https://github.com/spiritwtf/hdrmethod")!) {
                    Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
        }
    }

    // MARK: Actions

    private func importPhoto(_ item: PhotosPickerItem) {
        copying = true
        Task {
            defer {
                copying = false
                photo = nil
            }
            do {
                guard let movie = try await item.loadTransferable(type: Movie.self) else {
                    engine.error = "This video couldn't be loaded from Photos."
                    return
                }
                saved = false
                engine.open(movie.url)
            } catch {
                engine.error = "This video couldn't be loaded from Photos. \(error.localizedDescription)"
            }
        }
    }

    private func importFile(_ url: URL) {
        copying = true
        Task.detached {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let dest = Engine.inbox.appendingPathComponent(url.lastPathComponent)
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: url, to: dest)
                await MainActor.run {
                    copying = false
                    saved = false
                    engine.open(dest)
                }
            } catch {
                await MainActor.run {
                    copying = false
                    engine.error = "This file couldn't be opened. \(error.localizedDescription)"
                }
            }
        }
    }

    private func save() {
        guard let output = engine.output else { return }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                notice = "Allow HDR Patcher to add to Photos in Settings, or use Share to save it to Files."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: output)
                }
                saved = true
            } catch {
                notice = "Saving failed. \(error.localizedDescription)"
            }
        }
    }

    private static let types: [UTType] = {
        var types: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        for ext in ["mkv", "webm", "avi", "m4v"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }()
}

// MARK: - Welcome

private struct Welcome: View {
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Glyph()
                .frame(width: 64, height: 64)
                .padding(28)
                .glassEffect(.regular, in: .rect(cornerRadius: 36))
            VStack(spacing: 8) {
                Text("SDR to HDR10")
                    .font(.largeTitle.bold())
                Text("Turn a regular video into 10-bit HEVC with BT.2020 and PQ. Everything happens on this iPhone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// The app's histogram mark.
struct Glyph: View {
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 560
            let bars: [(CGFloat, CGFloat, Color)] = [
                (0, 250, .gray), (152, 410, Color(white: 0.85)), (304, 320, .gray), (456, 596, .amber),
            ]
            let bottom = size.height / 2 + 298 * unit
            for (x, height, color) in bars {
                let rect = CGRect(x: x * unit, y: bottom - height * unit, width: 104 * unit, height: height * unit)
                context.fill(Path(roundedRect: rect, cornerRadius: 52 * unit), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Movie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dest = Engine.inbox.appendingPathComponent(received.file.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Movie(url: dest)
        }
    }
}

struct EngineHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
