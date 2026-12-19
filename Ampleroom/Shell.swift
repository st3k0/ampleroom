import Foundation

enum Shell {
    static let searchPaths: [String] = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        "/Applications/Docker.app/Contents/Resources/bin",
        NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.cargo/bin",
    ]

    static func which(_ name: String) -> String? {
        if name.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        for dir in searchPaths {
            let p = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    struct Result: Sendable {
        var status: Int32
        var output: String
        var error: String
        var ok: Bool { status == 0 }
    }

    /// Runs a tool off the main thread and returns its output.
    static func run(_ tool: String, _ args: [String]) async -> Result {
        guard let exe = which(tool) else {
            return Result(status: 127, output: "", error: "\(tool) not found")
        }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = searchPaths.joined(separator: ":")
                p.environment = env
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do {
                    try p.run()
                } catch {
                    cont.resume(returning: Result(status: -1, output: "", error: error.localizedDescription))
                    return
                }
                // Read stderr concurrently so neither pipe can fill up and block.
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errData = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                cont.resume(returning: Result(
                    status: p.terminationStatus,
                    output: String(decoding: outData, as: UTF8.self),
                    error: String(decoding: errData, as: UTF8.self)
                ))
            }
        }
    }

    /// Size on disk of a file or folder, in bytes (via `du`, which is fast and handles hard links).
    static func diskUsage(_ url: URL) async -> Int64 {
        let r = await run("/usr/bin/du", ["-sk", url.path])
        // du exits non-zero on unreadable subfolders but still prints a total.
        guard let first = r.output.split(separator: "\t").first, let kb = Int64(first.trimmingCharacters(in: .whitespaces)) else {
            return 0
        }
        return kb * 1024
    }
}
