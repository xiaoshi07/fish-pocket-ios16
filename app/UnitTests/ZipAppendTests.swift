import Foundation

/// `ZipAppend`: a file added to a ZIP someone else wrote reads back whole, beside what was there,
/// with its Chinese name; what is not a ZIP is left alone. Checked with the Mac's own `zip`,
/// `unzip` and `ditto`.
@main
enum ZipAppendTests {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zip-append-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // A ZIP with a compressed file and a folder in it, and a comment at its end.
        try String(repeating: "{\"event\":1}\n", count: 400).write(to: folder.appendingPathComponent("log.jsonl"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "child\n".write(to: folder.appendingPathComponent("sub/child.txt"), atomically: true, encoding: .utf8)
        let zip = folder.appendingPathComponent("export.zip")
        precondition(run("/usr/bin/zip", "-q", "-r", "-z", zip.path, "log.jsonl", "sub", in: folder, input: "a comment\n") == 0)

        precondition(ZipAppend.add("内容由 AI 生成.txt", contents: Data("内容由 AI 生成\n".utf8), to: zip))
        precondition(run("/usr/bin/unzip", "-tq", zip.path, in: folder) == 0, "unzip finds the archive broken")
        let out = folder.appendingPathComponent("out")
        precondition(run("/usr/bin/ditto", "-x", "-k", zip.path, out.path, in: folder) == 0)
        let label = try String(contentsOf: out.appendingPathComponent("内容由 AI 生成.txt"), encoding: .utf8)
        precondition(label == "内容由 AI 生成\n")
        let child = try String(contentsOf: out.appendingPathComponent("sub/child.txt"), encoding: .utf8)
        precondition(child == "child\n")
        let log = try String(contentsOf: out.appendingPathComponent("log.jsonl"), encoding: .utf8)
        precondition(log.count == 12 * 400)

        // Twice: the second goes after the first.
        precondition(ZipAppend.add("again.txt", contents: Data("x".utf8), to: zip))
        precondition(run("/usr/bin/unzip", "-tq", zip.path, in: folder) == 0)

        // Not a ZIP: nothing written.
        let text = folder.appendingPathComponent("not.zip")
        try "plain text\n".write(to: text, atomically: true, encoding: .utf8)
        precondition(!ZipAppend.add("x.txt", contents: Data("x".utf8), to: text))
        let untouched = try String(contentsOf: text, encoding: .utf8)
        precondition(untouched == "plain text\n")

        print("added beside the files, read back by unzip and ditto, a second time, not a ZIP left alone passed")
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: String..., in folder: URL, input: String? = nil) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        if input != nil { process.standardInput = pipe }
        try? process.run()
        if let input {
            pipe.fileHandleForWriting.write(Data(input.utf8))
            try? pipe.fileHandleForWriting.close()
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
