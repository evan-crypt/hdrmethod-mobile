import Foundation
import Observation
import UIKit
import WebKit

struct Row: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

enum Phase {
    case empty, loading, ready, converting, done
}

// Drives the FFmpeg engine running in a hidden web view.
@MainActor
@Observable
final class Engine: NSObject {
    var phase: Phase = .empty
    var status = ""
    var progress: Double?
    var startedAt = Date()
    var finishedIn: TimeInterval = 0

    var source: URL?
    var sourceName = ""
    var sourceSize: Int64 = 0
    var rows: [Row] = []
    var sdr = true
    var inferred = false
    var dimensionsOk = true
    var encoder = true
    var outputSize = ""
    var downscaled = false

    var intensity: Double = 50
    var force = false

    var output: URL?
    var outputName = ""
    var outputStats = ""
    var error: String?

    let webView: WKWebView
    private let server = Server()
    @ObservationIgnored private var base: URL?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var writer: FileHandle?
    @ObservationIgnored private var writing: URL?

    nonisolated static let inbox = folder("Inbox")
    nonisolated static let outbox = folder("Output")

    override init() {
        let config = WKWebViewConfiguration()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        config.applicationNameForUserAgent = "Mobile/15E148 HDRPatcherApp/\(version)"
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        super.init()
        config.userContentController.addScriptMessageHandler(ReplyProxy(self), contentWorld: .page, name: "engine")
        webView.navigationDelegate = self
        webView.isInspectable = true
        startServer()
    }

    // Restarts the server if iOS reclaimed its socket while suspended.
    func wake() {
        if !server.alive && phase != .converting { startServer() }
    }

    private func startServer() {
        server.start { [weak self] url in
            guard let self else { return }
            self.base = url
            self.recover(busy: false)
        }
    }

    var canConvert: Bool {
        phase == .ready && encoder && dimensionsOk && (sdr || force)
    }

    var busy: Bool { phase == .loading || phase == .converting }

    func open(_ url: URL) {
        cancelIfBusy()
        source = url
        sourceName = url.lastPathComponent
        sourceSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        server.input = url
        rows = []
        force = false
        clearOutput()
        error = nil
        status = "Reading video"
        phase = .loading
        run("engine.open(\(json(sourceName)))")
    }

    func convert() {
        guard canConvert else { return }
        clearOutput()
        error = nil
        progress = nil
        status = "Preparing the encoder"
        startedAt = Date()
        phase = .converting
        UIApplication.shared.isIdleTimerDisabled = true
        run("engine.convert(\(Int(intensity.rounded())), \(force))")
    }

    func cancel() {
        guard phase == .converting else { return }
        run("engine.cancel()")
        closeWriter(delete: true)
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .ready
        progress = nil
    }

    func reset() {
        cancelIfBusy()
        server.input = nil
        if let source { try? FileManager.default.removeItem(at: source) }
        source = nil
        clearOutput()
        rows = []
        error = nil
        phase = .empty
    }

    private func cancelIfBusy() {
        if busy { run("engine.cancel()") }
        closeWriter(delete: true)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func clearOutput() {
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
        outputName = ""
        outputStats = ""
    }

    private func load() {
        loaded = false
        guard let base else { return }
        webView.load(URLRequest(url: base.appendingPathComponent("engine.html")))
    }

    private func run(_ script: String) {
        if loaded {
            webView.evaluateJavaScript(script, completionHandler: nil)
        } else {
            pending = script
        }
    }

    fileprivate func handle(_ body: Any) -> Bool {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return false }
        switch type {
        case "ready":
            loaded = true
            encoder = message["encoder"] as? Bool ?? false
            if let script = pending {
                pending = nil
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
        case "status":
            status = message["text"] as? String ?? status
        case "metadata":
            let pairs = message["rows"] as? [[String]] ?? []
            rows = pairs.compactMap { $0.count == 2 ? Row(label: $0[0], value: $0[1]) : nil }
            sdr = message["sdr"] as? Bool ?? true
            inferred = message["inferred"] as? Bool ?? false
            dimensionsOk = message["dimensionsOk"] as? Bool ?? false
            encoder = message["encoder"] as? Bool ?? false
            outputSize = message["output"] as? String ?? ""
            downscaled = message["downscaled"] as? Bool ?? false
            if phase != .done { phase = .ready }
        case "progress":
            progress = message["value"] as? Double
        case "begin":
            let name = message["name"] as? String ?? "video_HDR10.mp4"
            let url = Self.outbox.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            writer = try? FileHandle(forWritingTo: url)
            writing = url
            outputName = name
            status = "Finishing"
            return writer != nil
        case "chunk":
            guard let writer, let text = message["data"] as? String, let data = Data(base64Encoded: text) else {
                return false
            }
            do { try writer.write(contentsOf: data) } catch { return false }
        case "done":
            let url = writing
            closeWriter(delete: false)
            output = url
            outputStats = message["stats"] as? String ?? ""
            finishedIn = Date().timeIntervalSince(startedAt)
            UIApplication.shared.isIdleTimerDisabled = false
            phase = .done
        case "error":
            let text = message["text"] as? String ?? "Something went wrong."
            closeWriter(delete: true)
            UIApplication.shared.isIdleTimerDisabled = false
            error = text
            phase = phase == .loading ? .empty : (rows.isEmpty ? .empty : .ready)
            if phase == .empty { source = nil }
        default:
            break
        }
        return true
    }

    // Reloads the engine and reopens the current video.
    fileprivate func recover(busy wasBusy: Bool) {
        let wasConverting = phase == .converting
        closeWriter(delete: true)
        UIApplication.shared.isIdleTimerDisabled = false
        load()
        guard let source else { return }
        server.input = source
        if wasConverting || phase == .loading {
            phase = .loading
            status = "Reading video"
        }
        run("engine.open(\(json(sourceName)))")
        if wasConverting {
            error = wasBusy
                ? "The converter ran out of memory and stopped. Try a shorter or smaller video."
                : "The conversion was interrupted. Try again."
        }
    }

    private func closeWriter(delete: Bool) {
        try? writer?.close()
        writer = nil
        if delete, let writing { try? FileManager.default.removeItem(at: writing) }
        writing = nil
    }

    private func json(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [text])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"video\"]"
        return String(array.dropFirst().dropLast())
    }

    nonisolated private static func folder(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension Engine: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        recover(busy: busy)
    }
}

// Avoids a retain cycle with the content controller.
private final class ReplyProxy: NSObject, WKScriptMessageHandlerWithReply {
    weak var engine: Engine?
    init(_ engine: Engine) { self.engine = engine }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        let ok = MainActor.assumeIsolated { engine?.handle(message.body) ?? false }
        replyHandler(ok, nil)
    }
}
