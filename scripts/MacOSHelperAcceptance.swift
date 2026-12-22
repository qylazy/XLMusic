import Darwin
import Foundation

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

@main
enum MacOSHelperAcceptance {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        do {
            let bundle = Bundle.main
            guard let executable = bundle.executableURL,
                  let fixture = bundle.url(forResource: "bach", withExtension: "xlplugin") else {
                throw TestFailure("Missing test host executable or Bach fixture")
            }
            let directory = executable.deletingLastPathComponent()
            let package = try String(contentsOf: fixture, encoding: .utf8)
            try testWorker(directory.appendingPathComponent("xl-source-worker"), package: package)
            try testExtensions(directory.appendingPathComponent("xl-source-worker"), bundle: bundle)
            try testLyrics(directory.appendingPathComponent("xl-lyrics-desktop"))
        } catch {
            fputs("test-macos-helpers: \(error)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    private static func testWorker(_ executable: URL, package: String) throws {
        let inspected = try workerResult(executable, request: ["action": "inspect", "package": package])
        guard let manifest = inspected as? [String: Any],
              manifest["id"] as? String == "org.xlmusic.bach",
              manifest["hosts"] as? [String] == ["upload.wikimedia.org"],
              manifest["permissions"] as? [String] == ["audio.resolve"],
              manifest["code"] == nil else {
            throw TestFailure("xl-source-worker inspect returned an unexpected Bach manifest")
        }
        print("PASS xl-source-worker inspect (Bach manifest)")

        let resolved = try workerResult(executable, request: [
            "action": "resolve",
            "package": package,
            "title": "BWV 1007",
            "artist": "Chris",
            "quality": "standard",
        ])
        let expected = "https://upload.wikimedia.org/wikipedia/commons/a/a7/"
            + "Bach_Cello_Suite_1_Prelude_(BWV_1007)_Played_by_Chris.ogg"
        guard resolved as? String == expected else {
            throw TestFailure("xl-source-worker resolve returned an unexpected URL for BWV 1007")
        }
        print("PASS xl-source-worker resolve (BWV 1007 URL)")
    }

    private static func testExtensions(_ executable: URL, bundle: Bundle) throws {
        func call(_ name: String, _ fields: [String: Any]) throws -> [String: Any] {
            guard let url = bundle.url(forResource: name, withExtension: "xlplugin") else {
                throw TestFailure("Missing fixture \(name)")
            }
            var request = fields
            request["package"] = try String(contentsOf: url, encoding: .utf8)
            guard let result = try workerResult(executable, request: request) as? [String: Any] else {
                throw TestFailure("Unexpected result for \(name)")
            }
            return result
        }
        let workspace = try call("studio", ["action": "inspect"])
        guard let edits = workspace["contributes"] as? [[String: Any]], !edits.isEmpty else {
            throw TestFailure("Missing workspace contributions")
        }
        let catalog = try call("strings", [
            "action": "catalog", "operation": "playlists", "offset": 0, "limit": 20,
        ])
        guard let items = catalog["items"] as? [[String: Any]], items.count == 1,
              items[0]["id"] as? String == "cello" else {
            throw TestFailure("Missing v2 platform playlist")
        }
        let description = try call("classifier", ["action": "describe"])
        let genres = try call("classifier", [
            "action": "classify", "mode": "genre",
            "tracks": [["title": "夜曲", "artist": "A", "album": "Jazz Session"]],
        ])
        guard let modes = description["modes"] as? [[String: Any]], modes.count == 4,
              genres["labels"] as? [String] == ["爵士"] else {
            throw TestFailure("Incorrect v2 classification")
        }
        print("PASS xl-source-worker v2 (workspace, platform catalog, local classification)")
        let ranked = try call("sense", [
            "action": "rank",
            "candidates": [
                ["score": 870, "artist": 0, "familiar": true, "recent": false],
                ["score": 866, "artist": 0, "familiar": true, "recent": false],
                ["score": 856, "artist": 1, "familiar": false, "recent": false],
            ],
        ])
        guard ranked["order"] as? [Int] == [0, 2, 1] else {
            throw TestFailure("Incorrect XL Sense ranking")
        }
        print("PASS xl-source-worker XL Sense ranking")
    }

    private static func workerResult(_ executable: URL, request: [String: Any]) throws -> Any {
        let label = "xl-source-worker \(request["action"] as? String ?? "request")"
        let input = try JSONSerialization.data(withJSONObject: request)
        let replies = try exchange(executable, label: label, input: input, timeoutMs: 4_000)
        guard replies.count == 1,
              let reply = try? JSONSerialization.jsonObject(with: replies[0]) as? [String: Any],
              reply.count == 1, let result = reply["result"] else {
            let actual = replies.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
            throw TestFailure("\(label) returned an unexpected reply: \(actual)")
        }
        return result
    }

    private struct LyricsReply: Decodable, Equatable {
        let v: Int
        let seq: Int
        let type: String
    }

    private static func testLyrics(_ executable: URL) throws {
        let input = Data("""
            {"v":1,"seq":0,"type":"hello"}
            {"v":1,"seq":1,"type":"clear"}

            """.utf8)
        let label = "xl-lyrics-desktop --stdio-v1"
        let replies = try exchange(executable, arguments: ["--stdio-v1"], label: label,
                                   input: input, timeoutMs: 10_000)
        let expected = [
            LyricsReply(v: 1, seq: 0, type: "ready"),
            LyricsReply(v: 1, seq: 1, type: "ack"),
        ]
        let decoder = JSONDecoder()
        guard replies.compactMap({ try? decoder.decode(LyricsReply.self, from: $0) }) == expected,
              replies.count == expected.count else {
            let actual = replies.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
            throw TestFailure("\(label) expected ready and ack, received: \(actual)")
        }
        print("PASS \(label) (ready, ack, EOF)")
    }

    private static func exchange(_ executable: URL, arguments: [String] = [], label: String,
                                 input: Data, timeoutMs: Int) throws -> [Data] {
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = [:]
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let writer = stdin.fileHandleForWriting
        let reader = [stdout.fileHandleForReading, stderr.fileHandleForReading]
        defer {
            try? writer.close()
            for handle in reader { try? handle.close() }
        }
        guard fcntl(writer.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else {
            throw TestFailure("\(label) could not configure the input pipe (errno \(errno))")
        }
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let deadline = DispatchTime.now() + .milliseconds(timeoutMs)
        do {
            try process.run()
        } catch {
            throw TestFailure("\(label) could not launch under the signed sandbox host: \(error)")
        }
        defer {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + .seconds(1))
            }
        }

        // Both requests fit in an empty pipe. Close it even if the child exits
        // before reading so its exit status can identify the launch failure.
        let sent = input.withUnsafeBytes { Darwin.write(writer.fileDescriptor, $0.baseAddress, $0.count) }
        try writer.close()
        let output = try readOutput(reader, label: label, deadline: deadline)
        let diagnostics = String(decoding: output[1], as: UTF8.self)
        guard exited.wait(timeout: deadline) == .success else {
            throw TestFailure("\(label) did not exit before the deadline. stderr: \(diagnostics)")
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let reason = process.terminationReason == .uncaughtSignal ? "signal" : "exit status"
            throw TestFailure("\(label) ended with \(reason) \(process.terminationStatus). stderr: \(diagnostics)")
        }
        guard sent == input.count, output[0].last == 10 else {
            throw TestFailure("\(label) ended without a complete pipe exchange. stderr: \(diagnostics)")
        }
        return Array(output[0].split(separator: 10, omittingEmptySubsequences: false).dropLast())
    }

    private static func readOutput(_ pipes: [FileHandle], label: String,
                                   deadline: DispatchTime) throws -> [Data] {
        var descriptors = pipes.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var output = pipes.map { _ in Data() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while descriptors.contains(where: { $0.fd >= 0 }) {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else {
                let diagnostics = String(decoding: output[1], as: UTF8.self)
                throw TestFailure("\(label) timed out waiting for pipe output. stderr: \(diagnostics)")
            }
            let remaining = deadline.uptimeNanoseconds - now
            let milliseconds = Int32((remaining + 999_999) / 1_000_000)
            let ready = poll(&descriptors, nfds_t(descriptors.count), milliseconds)
            if ready < 0 {
                if errno == EINTR { continue }
                throw TestFailure("\(label) could not poll pipes (errno \(errno))")
            }
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let fd = descriptors[index].fd
                let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                if count < 0 {
                    if errno == EINTR { continue }
                    throw TestFailure("\(label) could not read a pipe (errno \(errno))")
                }
                if count == 0 {
                    descriptors[index].fd = -1
                    continue
                }
                guard output[index].count + count <= 32 * 1024 else {
                    throw TestFailure("\(label) exceeded the pipe output limit")
                }
                output[index].append(contentsOf: buffer.prefix(count))
            }
        }
        return output
    }
}
