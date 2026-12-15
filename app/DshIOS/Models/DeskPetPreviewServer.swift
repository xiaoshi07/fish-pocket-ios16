import Foundation
import WebKit

/// `fishpet://preview/` in the workbench browser: the renderer the app draws desk pets with
/// (KuroWorkshopRenderer), showing the skin and keyboard files an agent is writing before it runs
/// `desk-pet add` or `desk-pet keyboard` (engine/skills/desk-pet). The user sees the pet move in the
/// workbench; the agent takes a screenshot.
///
/// `?cat=` and `?keyboard=` are the files, as full engine paths; left out, the pet and keyboard in use
/// are shown. `?pose=` holds one motion instead of going through them. Only `.kurocat` and `.kurokb`
/// files are read, and only from the engine's own files, since any page in that browser could link here.
final class DeskPetPreviewServer: NSObject, WKURLSchemeHandler {
    static let scheme = "fishpet"
    static let host = "preview"
    /// The motions the renderer knows (`PetActivity.workshopName`), for `?pose=`.
    static let poses = ["resting", "coding", "thinking", "searching", "playing", "celebrating", "waiting", "standby"]

    @MainActor static let shared = DeskPetPreviewServer()

    private static let scripts: Set<String> = ["spec.js", "renderer.js", "scene.js", "preview.js"]
    private let queue = DispatchQueue(label: "fishpet.server", qos: .userInitiated)
    /// Tasks WebKit stopped: answering them would throw.
    private var stopped = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let id = ObjectIdentifier(task)
        let inUse = MainActor.assumeIsolated { InUse.now() }
        queue.async { [self] in
            let response = Self.respond(to: url, inUse: inUse)
            DispatchQueue.main.async { [self] in
                guard !stopped.contains(id) else { stopped.remove(id); return }
                let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: [
                    "Content-Type": response.type,
                    "Content-Length": String(response.body.count),
                    "Cache-Control": "no-store",
                ])!
                task.didReceive(http)
                task.didReceive(response.body)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    /// What the user has now, shown for whichever file the address leaves out.
    private struct InUse: Sendable {
        var skin: String?
        var name = "KuroCat"
        var keyboard: String?
        var keyboardName: String?

        @MainActor static func now() -> InUse {
            let library = DeskPetLibrary.shared
            var inUse = InUse(keyboard: library.keyboard?.json, keyboardName: library.keyboard?.title)
            let selected = UserDefaults.standard.string(forKey: PetDefaults.style) ?? PetDefaults.initialStyle
            if case .custom(let pet)? = DeskPetStyle(id: selected, library: library), pet.hasSkin,
               let skin = library.skinJSON(for: pet) {
                inUse.skin = skin
                inUse.name = pet.name
            }
            return inUse
        }
    }

    private struct Response {
        var status = 200
        var type: String
        var body: Data

        static func text(_ text: String, type: String, status: Int = 200) -> Response {
            Response(status: status, type: "\(type); charset=utf-8", body: Data(text.utf8))
        }

        static let notFound = text("Not found", type: "text/plain", status: 404)
    }

    private static func respond(to url: URL, inUse: InUse) -> Response {
        guard url.host() == host else { return .notFound }
        let path = url.path(percentEncoded: false)
        if path.isEmpty || path == "/" { return page(url, inUse: inUse) }
        let name = String(path.dropFirst())
        guard scripts.contains(name),
              let file = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "KuroWorkshopRenderer"),
              let data = try? Data(contentsOf: file) else { return .notFound }
        return Response(type: "text/javascript; charset=utf-8", body: data)
    }

    private static func page(_ url: URL, inUse: InUse) -> Response {
        guard let template = Bundle.main.url(forResource: "preview", withExtension: "html", subdirectory: "KuroWorkshopRenderer"),
              let html = try? String(contentsOf: template, encoding: .utf8) else { return .notFound }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            guard let value = query.last(where: { $0.name == name })?.value?.trimmingCharacters(in: .whitespaces),
                  !value.isEmpty else { return nil }
            return value
        }

        var problems: [String] = []
        var cat: [String: Any] = ["text": inUse.skin ?? NSNull(), "name": inUse.name]
        if let file = value("cat") {
            switch read(file, type: "kurocat", limit: 2 << 20) {
            case .success(let text): cat = ["text": text, "name": "", "file": file]
            case .failure(let problem): problems.append(problem.message)
            }
        }
        var keyboard: [String: Any] = ["text": inUse.keyboard ?? NSNull(), "name": inUse.keyboardName ?? ""]
        if let file = value("keyboard") {
            switch read(file, type: "kurokb", limit: KuroWorkshop.Kind.keyboard.limit) {
            case .success(let text):
                if let problem = WorkshopKeyboard.problem(in: text) {
                    problems.append("\(file): \(problem)")
                } else {
                    keyboard = ["text": text, "name": WorkshopKeyboard.name(in: text) ?? "", "file": file]
                }
            case .failure(let problem): problems.append(problem.message)
            }
        }
        var pose: Any = NSNull()
        if let wanted = value("pose") {
            if poses.contains(wanted) { pose = wanted }
            else { problems.append("pose must be one of \(poses.joined(separator: ", "))") }
        }

        let preview: [String: Any] = ["cat": cat, "keyboard": keyboard, "problems": problems, "pose": pose]
        guard let data = try? JSONSerialization.data(withJSONObject: preview) else { return .notFound }
        // `<` only occurs inside strings, so this keeps the data from closing its script element.
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
        let script = #"<script type="application/json" id="preview">"# + json + "</script>"
        return .text(html.replacingOccurrences(of: "<!--PREVIEW-->", with: script), type: "text/html")
    }

    private struct Problem: Error {
        let message: String
    }

    /// An agent's skin or keyboard file, by its engine path.
    private static func read(_ file: String, type: String, limit: Int) -> Result<String, Problem> {
        var path = file
        if path.hasPrefix("~/") { path = EnginePaths.home + path.dropFirst() }
        guard path.hasPrefix("/") else {
            return .failure(Problem(message: "\(file): give the full path, such as the one `realpath \(file)` prints"))
        }
        path = (path as NSString).standardizingPath
        guard (path as NSString).pathExtension.lowercased() == type else {
            return .failure(Problem(message: "\(file): only .\(type) files are shown here"))
        }
        let root = EnginePaths.real("/").resolvingSymlinksInPath().standardizedFileURL.path
        let real = EnginePaths.real(path).resolvingSymlinksInPath().standardizedFileURL
        let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard real.path.hasPrefix(root + "/"), values?.isRegularFile == true else {
            return .failure(Problem(message: "\(file): no such file"))
        }
        guard (values?.fileSize ?? 0) <= limit else {
            return .failure(Problem(message: "\(file): over \(limit >= 1 << 20 ? "\(limit >> 20) MB" : "\(limit >> 10) KB")"))
        }
        guard let data = try? Data(contentsOf: real), let text = String(data: data, encoding: .utf8) else {
            return .failure(Problem(message: "\(file): cannot be read as UTF-8 text"))
        }
        return .success(text)
    }
}
