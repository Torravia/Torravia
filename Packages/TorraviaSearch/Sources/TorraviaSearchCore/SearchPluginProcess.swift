import Foundation
import Darwin

nonisolated public enum SearchPluginProcess {
    public static func pythonExecutable() throws -> URL {
        let locations = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
                .map { String($0) + "/python3" }
        guard let path = locations.first(where: { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw SearchPluginError.pythonMissing
        }
        return URL(fileURLWithPath: path)
    }

    public static func run(script: URL, query: String, timeout: Double = 30, executable: URL? = nil) async throws -> Data {
        let python = try executable ?? pythonExecutable()
        let job = PluginProcessJob()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.start(python: python, script: script, query: query, timeout: timeout, continuation: continuation)
            }
        } onCancel: { job.cancel() }
    }
}

/// All process state is confined to queue; pipe callbacks only enqueue data.
nonisolated private final class PluginProcessJob: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.torravia.search-plugin")
    private let process = Process()
    private let stdout = Pipe()
    private let stderr = Pipe()
    private var continuation: CheckedContinuation<Data, Error>?
    private var timer: DispatchWorkItem?
    private var completed = false
    private var canceled = false
    private var output = Data()
    private var diagnostics = Data()
    private var eof: Set<Int> = []
    private var exitStatus: Int32?
    private var readers: [DispatchSourceRead] = []

    func start(python: URL, script: URL, query: String, timeout: Double,
               continuation: CheckedContinuation<Data, Error>) {
        queue.async { [self] in
            self.continuation = continuation
            guard !self.canceled else { self.finish(.failure(CancellationError())); return }
            self.process.executableURL = python
            self.process.arguments = ["-I", "-u", script.path, "--query", query]
            self.process.currentDirectoryURL = script.deletingLastPathComponent()
            // Do not pass application environment variables or stdin to plugins.
            self.process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
            self.process.standardInput = FileHandle.nullDevice
            self.process.standardOutput = self.stdout
            self.process.standardError = self.stderr
            for (index, pipe) in [self.stdout, self.stderr].enumerated() {
                let handle = pipe.fileHandleForReading
                let descriptor = handle.fileDescriptor
                _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: self.queue)
                reader.setEventHandler { [weak self] in
                    guard let self, !self.completed else { return }
                    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                    let count = read(descriptor, &buffer, buffer.count)
                    if count >= 0 { self.consume(Data(buffer.prefix(count)), stream: index) }
                    else if errno != EAGAIN && errno != EINTR {
                        self.finish(.failure(SearchPluginError.processFailed("Could not read provider output.")))
                    }
                }
                reader.setCancelHandler { try? handle.close() }
                self.readers.append(reader)
                reader.resume()
            }
            self.process.terminationHandler = { [weak self] process in
                self?.queue.async {
                    self?.exitStatus = process.terminationStatus
                    self?.completeIfReady()
                }
            }
            do {
                try self.process.run()
                try? self.stdout.fileHandleForWriting.close()
                try? self.stderr.fileHandleForWriting.close()
                let timer = DispatchWorkItem { [weak self] in self?.finish(.failure(SearchPluginError.timedOut)) }
                self.timer = timer
                self.queue.asyncAfter(deadline: .now() + max(0.01, timeout), execute: timer)
            } catch { self.finish(.failure(SearchPluginError.processFailed(error.localizedDescription))) }
        }
    }

    func cancel() {
        queue.async {
            self.canceled = true
            if self.continuation != nil { self.finish(.failure(CancellationError())) }
        }
    }

    private func consume(_ data: Data, stream: Int) {
        guard !completed else { return }
        if data.isEmpty {
            eof.insert(stream)
            readers[stream].cancel()
            completeIfReady()
        } else if stream == 0 {
            guard output.count + data.count <= 4 * 1024 * 1024 else {
                finish(.failure(SearchPluginError.outputLimit)); return
            }
            output.append(data)
        } else {
            diagnostics.append(data.prefix(max(0, 16 * 1024 - diagnostics.count)))
        }
    }

    private func completeIfReady() {
        guard let exitStatus, eof.count == 2 else { return }
        if exitStatus == 0 { finish(.success(output)) }
        else {
            let detail = String(data: diagnostics.prefix(2048), encoding: .utf8) ?? "Exit status \(exitStatus)."
            finish(.failure(SearchPluginError.processFailed(detail)))
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard !completed else { return }
        completed = true
        timer?.cancel()
        timer = nil
        readers.forEach { $0.cancel() }
        if process.isRunning {
            process.terminate()
            // A provider can ignore SIGTERM; cancellation must still be bounded.
            let process = process
            queue.asyncAfter(deadline: .now() + 0.25) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(with: result)
    }
}
