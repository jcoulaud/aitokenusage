import Darwin
import Foundation
import os

/// A command-line tool to start with no shell, and the JSON lines to send it.
struct CLICommand: Sendable {
    var executable: URL
    var arguments: [String]
    var environment: [String: String]
    var workingDirectory: URL
    var input: [String]
    /// Closes stdin after the input, for a CLI that reads it to the end
    /// before it answers.
    var closesInput = false
    /// Redirects stdout to `/dev/null` as well as stderr, for commands such as
    /// browser sign-in whose output may contain sensitive URLs.
    var discardsOutput = false
}

enum CLIError: Error, Equatable {
    case launchFailed(Int32)
    case outputTooLarge
    case timedOut
    case noAnswer
}

/// Reads a CLI's output lines until they hold the answer.
protocol AnswerParser: Sendable {
    associatedtype Answer: Sendable
    /// The answer once `line` completes it, nil to read on.
    mutating func take(_ line: Data) throws -> Answer?
}

/// Runs CLIs for their answers.
package enum CLIProcess {
    /// A probe answers in a few kilobytes; more output than this is no answer.
    static let maxOutputBytes = 1 << 20

    /// The answer `parser` reads from the lines of `command`, or
    /// `CLIError.timedOut` once `timeout` passes.
    static func answer<Parser: AnswerParser>(of command: CLICommand, timeout: Duration, parser: Parser) async throws -> Parser.Answer {
        try await withTimeout(timeout) {
            var parser = parser
            for try await line in lines(of: command) {
                if let answer = try parser.take(line) { return answer }
            }
            throw CLIError.noAnswer
        }
    }

    /// Everything `command` writes to stdout, one line after another.
    static func output(of command: CLICommand, timeout: Duration) async throws -> Data {
        try await withTimeout(timeout) {
            var output = Data()
            for try await line in lines(of: command) { output.append(line + [UInt8(ascii: "\n")]) }
            return output
        }
    }

    /// Runs `command` with stdout and stderr discarded and returns its exit code
    /// (`0` on normal success), stopping its process group on cancellation or timeout.
    static func run(_ command: CLICommand, timeout: Duration) async throws -> Int32 {
        var prepared = command
        prepared.closesInput = true
        prepared.discardsOutput = true
        let quiet = prepared
        return try await withTimeout(timeout) {
            let state = OSAllocatedUnfairLock<(process: SpawnedProcess?, cancelled: Bool, resumed: Bool)>(initialState: (nil, false, false))
            let finish = OSAllocatedUnfairLock<(@Sendable (Result<Int32, any Error>) -> Void)?>(initialState: nil)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let resume: @Sendable (Result<Int32, any Error>) -> Void = { result in
                        let shouldResume = state.withLock { box in
                            guard !box.resumed else { return false }
                            box.resumed = true
                            return true
                        }
                        if shouldResume { continuation.resume(with: result) }
                    }
                    finish.withLock { $0 = resume }
                    if state.withLock({ $0.cancelled }) {
                        resume(.failure(CancellationError()))
                        return
                    }
                    do {
                        let process = try SpawnedProcess(quiet, receive: { _ in }, onExit: { code in resume(.success(code)) })
                        let alreadyCancelled = state.withLock { box in
                            box.process = process
                            return box.cancelled
                        }
                        if alreadyCancelled {
                            process.stop()
                            resume(.failure(CancellationError()))
                        } else {
                            process.startReading()
                        }
                    } catch {
                        resume(.failure(error))
                    }
                }
            } onCancel: {
                let process = state.withLock { box -> SpawnedProcess? in
                    box.cancelled = true
                    return box.process
                }
                process?.stop()
                finish.withLock({ $0 })?(.failure(CancellationError()))
            }
        }
    }

    /// The lines the command writes to stdout, as they come, until stdout
    /// closes or the command exits. Stdin stays open until the stream ends,
    /// then the command's whole process group stops, whether it ended,
    /// failed, or the reader stopped reading.
    static func lines(of command: CLICommand) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let lines = OSAllocatedUnfairLock(initialState: LineBuffer())
            let process: SpawnedProcess
            do {
                process = try SpawnedProcess(command) { chunk in
                    do {
                        for line in try lines.withLock({ try $0.take(chunk) }) { continuation.yield(line) }
                        if chunk == nil { continuation.finish() }
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            } catch {
                continuation.finish(throwing: error)
                return
            }
            continuation.onTermination = { _ in process.stop() }
            process.startReading()
        }
    }

    /// The result of `operation`, or `CLIError.timedOut` once `timeout` passes.
    /// The operation is cancelled either way, which stops its CLI.
    static func withTimeout<T: Sendable>(_ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await Task.sleep(for: timeout)
                throw CLIError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CLIError.noAnswer }
            return result
        }
    }

    /// Stops every CLI still running and waits for them to end, for the app's quit.
    package static func stopAll() {
        let running = SpawnedProcess.running.withLock { Array($0.values) }
        running.forEach { $0.stop() }
        let deadline = Date.now.addingTimeInterval(SpawnedProcess.stopGrace + 1)
        while SpawnedProcess.running.withLock({ !$0.isEmpty }), Date.now < deadline { usleep(20_000) }
    }
}

/// Splits output into lines, and refuses more than `CLIProcess.maxOutputBytes`.
private struct LineBuffer {
    private var pending = Data()
    private var total = 0

    /// The lines `chunk` completes; a nil chunk ends the output, and with it
    /// a last line that has no newline.
    mutating func take(_ chunk: Data?) throws -> [Data] {
        guard let chunk else {
            defer { pending = Data() }
            return pending.isEmpty ? [] : [pending]
        }
        total += chunk.count
        guard total <= CLIProcess.maxOutputBytes else { throw CLIError.outputTooLarge }
        pending.append(chunk)
        var lines: [Data] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(Data(pending[start..<newline]))
            start = pending.index(after: newline)
        }
        pending = Data(pending[start...])
        return lines
    }
}

/// A child process in a process group of its own, with pipes on stdin and
/// stdout. It inherits no other descriptor and no variable it was not given.
// Dispatch sources are thread-safe, but Dispatch does not mark them Sendable.
private final class SpawnedProcess: @unchecked Sendable {
    /// The processes not reaped yet, by pid.
    static let running = OSAllocatedUnfairLock<[pid_t: SpawnedProcess]>(initialState: [:])
    /// How long a stopped group gets to end before it is killed.
    static let stopGrace: TimeInterval = 2
    /// The one queue every CLI's output and exit arrive on.
    private static let queue = DispatchQueue(label: "app.aitokenusage.cli-output")

    private let input: FileHandle
    private let pid: pid_t
    private let output: (any DispatchSourceRead)?
    private let exited: any DispatchSourceProcess
    private let lifecycle = OSAllocatedUnfairLock<(started: Bool, stopped: Bool)>(initialState: (false, false))

    /// Starts `command`. `receive` gets each chunk of stdout, then nil once
    /// stdout closes or the child exits, after what it wrote: a process it
    /// left behind in a group of its own can keep stdout open.
    init(_ command: CLICommand, receive: @escaping @Sendable (Data?) -> Void, onExit: (@Sendable (Int32) -> Void)? = nil) throws {
        var stdin: [Int32] = [-1, -1]
        var stdout: [Int32] = [-1, -1]
        guard pipe(&stdin) == 0 else { throw CLIError.launchFailed(errno) }
        if !command.discardsOutput {
            guard pipe(&stdout) == 0 else {
                let code = errno
                stdin.forEach { close($0) }
                throw CLIError.launchFailed(code)
            }
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdin[0], STDIN_FILENO)
        if command.discardsOutput {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        } else {
            posix_spawn_file_actions_adddup2(&actions, stdout[1], STDOUT_FILENO)
        }
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir_np(&actions, command.workingDirectory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own group, so stopping it stops what it started; and no descriptor but the three above.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = ([command.executable.path] + command.arguments).map { strdup($0) } + [nil]
        let envp = command.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }

        var pid: pid_t = 0
        let result = posix_spawn(&pid, command.executable.path, &actions, &attributes, argv, envp)
        close(stdin[0])
        if !command.discardsOutput { close(stdout[1]) }
        guard result == 0 else {
            close(stdin[1])
            if !command.discardsOutput { close(stdout[0]) }
            throw CLIError.launchFailed(result)
        }

        // A CLI that exits early must not end the app with SIGPIPE.
        _ = fcntl(stdin[1], F_SETNOSIGPIPE, 1)
        self.pid = pid
        self.input = FileHandle(fileDescriptor: stdin[1], closeOnDealloc: true)
        let exited = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: Self.queue)
        self.exited = exited

        if command.discardsOutput {
            self.output = nil
            Self.running.withLock { $0[self.pid] = self }
            let inputHandle = self.input
            let lifecycleLock = self.lifecycle
            exited.setEventHandler {
                guard
                    lifecycleLock.withLock({ state in
                        guard !state.stopped else { return false }
                        state.stopped = true
                        return true
                    })
                else { return }
                exited.cancel()
                try? inputHandle.close()
                var status: Int32 = 0
                let waited = waitpid(pid, &status, 0)
                // Clean up any helper processes left in the process group.
                kill(-pid, SIGTERM)
                Self.reap(pid, deadline: .now() + Self.stopGrace, reaped: waited > 0)
                let code: Int32 = waited > 0 ? ((status & 0x7f) == 0 ? ((status >> 8) & 0xff) : -(status & 0x7f)) : -1
                onExit?(code)
            }
        } else {
            _ = fcntl(stdout[0], F_SETFL, O_NONBLOCK)
            let fd = stdout[0]
            let output = DispatchSource.makeReadSource(fileDescriptor: fd, queue: Self.queue)
            self.output = output
            Self.running.withLock { $0[self.pid] = self }

            let end = {
                guard !output.isCancelled else { return }
                output.cancel()
                exited.cancel()
                receive(nil)
            }
            // One chunk per event, so a CLI that floods its output never holds the queue every CLI shares.
            output.setEventHandler { if Self.drain(fd, into: receive, chunks: 1) { end() } }
            exited.setEventHandler {
                // A stop meanwhile may have closed the descriptor.
                guard !output.isCancelled else { return }
                // Bounded: a process the CLI left behind may keep writing.
                _ = Self.drain(fd, into: receive, chunks: CLIProcess.maxOutputBytes / Self.chunkSize + 1)
                end()
            }
            output.setCancelHandler { close(fd) }
        }
        try? input.write(contentsOf: Data(command.input.map { $0 + "\n" }.joined().utf8))
        if command.closesInput { try? input.close() }
    }

    /// Starts reading stdout; until then no chunk comes.
    func startReading() {
        let shouldStart = lifecycle.withLock { state -> Bool in
            guard !state.started, !state.stopped else { return false }
            state.started = true
            return true
        }
        guard shouldStart else { return }
        output?.resume()
        exited.resume()
    }

    private static let chunkSize = 1 << 16

    /// Reads what `fd` holds now into `receive`, at most `chunks` chunks of
    /// it; true once it is closed or failed.
    private static func drain(_ fd: Int32, into receive: (Data?) -> Void, chunks: Int) -> Bool {
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var left = chunks
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                receive(Data(buffer[..<count]))
                left -= 1
                if left == 0 { return false }
            } else if count < 0, errno == EINTR {
                continue
            } else {
                return !(count < 0 && errno == EAGAIN)
            }
        }
    }

    /// Stops reading, asks the group to stop, kills what is left after
    /// `stopGrace`, and reaps the child.
    func stop() {
        let needsResume = lifecycle.withLock { state -> Bool? in
            guard !state.stopped else { return nil }
            state.stopped = true
            let wasSuspended = !state.started
            state.started = true
            return wasSuspended
        }
        guard let needsResume else { return }
        exited.cancel()
        output?.cancel()
        // Cancelled DispatchSources must be resumed once before release if they were never started.
        if needsResume {
            output?.resume()
            exited.resume()
        }
        try? input.close()
        kill(-pid, SIGTERM)
        Self.reap(pid, deadline: .now() + Self.stopGrace, reaped: false)
    }

    /// Looks every 50 ms whether the stopped group ended, holding no thread
    /// in between, and kills what is left at `deadline`.
    private static func reap(_ pid: pid_t, deadline: DispatchTime, reaped: Bool) {
        var status: Int32 = 0
        let reaped = reaped || waitpid(pid, &status, WNOHANG) != 0
        // The group outlives its leader while a child, such as a language server, runs.
        let groupEnded = reaped && kill(-pid, 0) != 0
        guard !groupEnded, DispatchTime.now() < deadline else {
            if !groupEnded { kill(-pid, SIGKILL) }
            if !reaped { waitpid(pid, &status, 0) }
            _ = running.withLock { $0.removeValue(forKey: pid) }
            return
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(50)) { reap(pid, deadline: deadline, reaped: reaped) }
    }
}
