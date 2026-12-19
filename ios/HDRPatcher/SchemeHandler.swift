import Foundation
import UniformTypeIdentifiers
import WebKit

// Serves the engine with cross-origin isolation headers.
final class SchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "app"
    var input: URL?
    private let root = Bundle.main.resourceURL!.appendingPathComponent("www", isDirectory: true)

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let file: URL?
        if path.hasPrefix("input/") {
            file = input
        } else {
            let candidate = root.appendingPathComponent(path.isEmpty ? "engine.html" : path).standardizedFileURL
            file = candidate.path.hasPrefix(root.standardizedFileURL.path) ? candidate : nil
        }

        var headers = [
            "Cross-Origin-Opener-Policy": "same-origin",
            "Cross-Origin-Embedder-Policy": "require-corp",
            "Cross-Origin-Resource-Policy": "same-origin",
            "Cache-Control": "no-store",
        ]
        guard let file, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: headers)!)
            task.didFinish()
            return
        }
        headers["Content-Type"] = mime(file)
        headers["Content-Length"] = String(data.count)
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func mime(_ file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "wasm": return "application/wasm"
        case "json": return "application/json"
        default: return UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
