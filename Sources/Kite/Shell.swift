import Foundation

// Commands run on their own: no window, and nobody to press return.
@MainActor enum Shell {
    private struct Job { let command: String, output: URL, process: Process, since = ContinuousClock.now }
    // What outlives its line: cut short by a word from the user, or sent on its way with &.
    private static var left = [Job](), groups = Set<pid_t>()
    static var busy: Bool { !left.isEmpty }

    // Without a free hand a command reads, makes and changes files. What it cannot do is lose them, reach the network or work other apps.
    // A screen recording is made in a folder of the system and then moved out.
    private static var fence: String {
        let home = NSHomeDirectory()
        return """
        (version 1)(allow default)(deny network*)(deny appleevent-send)(deny lsopen)
        (deny file-write-unlink (subpath "\(home)") (subpath "/Volumes"))(allow file-write-unlink (subpath "\(home)/Library/Caches") (subpath "\(home)/Library/Group Containers/group.com.apple.screencapture"))(deny file-write* (subpath "/Applications") (subpath "\(home)/Applications"))
        (deny file-read-data (subpath "\(home)/.ssh") (subpath "\(home)/.aws") (subpath "\(home)/.gnupg") (subpath "\(home)/.netrc") (subpath "\(home)/Library/Keychains"))
        """
    }

    static func run(_ command: String, free: Bool, until called: () -> Bool) async throws -> (status: Int32?, text: String) {
        let process = Process(), work = FileManager.default.temporaryDirectory.appending(path: "kite-\(UUID())")
        let output = work.appendingPathExtension("txt")
        // macOS checks unlink even to rename a temporary file. Work on copies, away from the originals.
        if !free { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        defer {
            if !free {
                let group = process.processIdentifier
                Task.detached {
                    // A child started with & may still be using this folder.
                    while group > 0 && kill(-group, 0) == 0 { try? await Task.sleep(for: .seconds(1)) }
                    try? FileManager.default.removeItem(at: work)
                }
            }
        }
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let shell = ["/bin/zsh", "-lc", "path+=(/opt/homebrew/bin /usr/local/bin)\n" + command]
        let line = free ? shell : ["/usr/bin/sandbox-exec", "-p", fence] + shell
        process.executableURL = URL(filePath: line[0]); process.arguments = Array(line.dropFirst())
        process.environment = ProcessInfo.processInfo.environment.merging(["TERM": "dumb", "LANG": "en_US.UTF-8"]) { $1 }
        process.currentDirectoryURL = free ? URL(filePath: NSHomeDirectory()) : work
        let file = try FileHandle(forWritingTo: output)
        process.standardInput = FileHandle.nullDevice; process.standardOutput = file; process.standardError = file
        try process.run(); try? file.close()
        let job = Job(command: command, output: output, process: process)
        groups.insert(process.processIdentifier)
        // Someone who only has a word to say does not want it to start over.
        while process.isRunning {
            if called() { left.append(job); return (nil, "Still running, and it goes on. You will be told when it ends") }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { left.append(job); throw error }
            if job.since.duration(to: .now) > .seconds(600) { left.append(job); return (nil, "Still running after ten minutes, and it goes on. You will be told when it ends") }
        }
        // What it started with & may still be at it.
        if kill(-process.processIdentifier, 0) != 0 { groups.remove(process.processIdentifier) }
        defer { try? FileManager.default.removeItem(at: output) }
        return (process.terminationStatus, tail(output))
    }
    // How the commands stand that were left running.
    static func news() -> [String] {
        defer { left.removeAll { !$0.process.isRunning } }
        return left.map { $0.process.isRunning ? "Still running, do not start it again: \($0.command)" : "Ended with status \($0.process.terminationStatus): \($0.command)\n" + tail($0.output) }
    }
    static func hold(_ yes: Bool) {
        groups = groups.filter { kill(-$0, yes ? SIGSTOP : SIGCONT) == 0 }
    }
    static func stop() { groups.forEach { kill(-$0, SIGTERM); kill(-$0, SIGCONT) }; groups = []; left = [] }
    // The end says how it went. The beginning says what it was.
    private static func tail(_ file: URL) -> String {
        let text = String(decoding: (try? Data(contentsOf: file, options: .mappedIfSafe)) ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 6000 ? text.prefix(1500) + "\n…\n" + text.suffix(4500) : text
    }
}
