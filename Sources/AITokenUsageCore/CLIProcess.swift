import Darwin
import Foundation
import os

/// A command-line tool to start with no shell, and the JSON lines to send it.
public struct CLICommand: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL
    public var input: [String]
    /// Closes stdin after the input, for a CLI that reads it to the end
    /// before it answers.
    public var closesInput = false
}

public enum CLIError: Error, Equatable {
    case launchFailed(Int32)
    case outputTooLarge
    case timedOut
    case noAnswer
}

/// Runs CLIs for their answers.
public enum CLIProcess {
    /// A probe answers in a few kilobytes; more output than this is no answer.
    static let maxOutputBytes = 1 << 20

    /// The lines the command writes to stdout, as they come. Stdin stays open
    /// until the stream ends, then the command's whole process group stops,
    /// whether it ended, failed, or the reader stopped reading.
    public static func lines(of command: CLICommand) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let process: SpawnedProcess
            do {
                process = try SpawnedProcess(command)
            } catch {
                continuation.finish(throwing: error)
                return
            }
            // Set before the reader starts, so a CLI that exits at once is still reaped.
            continuation.onTermination = { _ in process.stop() }
            Task.detached {
                do {
                    var line = Data()
                    var total = 0
                    for try await byte in process.output.bytes {
                        total += 1
                        guard total <= maxOutputBytes else { throw CLIError.outputTooLarge }
                        if byte == UInt8(ascii: "\n") {
                            continuation.yield(line)
                            line.removeAll(keepingCapacity: true)
                        } else {
                            line.append(byte)
                        }
                    }
                    // The last line may have no newline after it.
                    if !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// The result of `operation`, or `CLIError.timedOut` once `timeout` passes.
    /// The operation is cancelled either way, which stops its CLI.
    public static func withTimeout<T: Sendable>(_ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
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
}

/// A child process in a process group of its own, with pipes on stdin and
/// stdout. It inherits no other descriptor and no variable it was not given.
private final class SpawnedProcess: Sendable {
    let output: FileHandle
    private let input: FileHandle
    private let pid: pid_t
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    init(_ command: CLICommand) throws {
        var stdin: [Int32] = [-1, -1]
        var stdout: [Int32] = [-1, -1]
        guard pipe(&stdin) == 0 else { throw CLIError.launchFailed(errno) }
        guard pipe(&stdout) == 0 else {
            let code = errno
            stdin.forEach { close($0) }
            throw CLIError.launchFailed(code)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdin[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stdout[1], STDOUT_FILENO)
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
        close(stdout[1])
        guard result == 0 else {
            close(stdin[1])
            close(stdout[0])
            throw CLIError.launchFailed(result)
        }

        // A CLI that exits early must not end the app with SIGPIPE.
        _ = fcntl(stdin[1], F_SETNOSIGPIPE, 1)
        self.pid = pid
        self.input = FileHandle(fileDescriptor: stdin[1], closeOnDealloc: true)
        self.output = FileHandle(fileDescriptor: stdout[0], closeOnDealloc: true)
        try? input.write(contentsOf: Data(command.input.map { $0 + "\n" }.joined().utf8))
        if command.closesInput { try? input.close() }
    }

    /// Asks the group to stop, kills what is left after 2 seconds, and reaps the child.
    func stop() {
        guard
            stopped.withLock({ wasStopped in
                defer { wasStopped = true }
                return !wasStopped
            })
        else { return }
        try? input.close()
        kill(-pid, SIGTERM)
        let pid = pid
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            let deadline = Date.now.addingTimeInterval(2)
            var reaped = false
            while Date.now < deadline {
                if waitpid(pid, &status, WNOHANG) != 0 {
                    reaped = true
                    break
                }
                usleep(50_000)
            }
            kill(-pid, SIGKILL)
            if !reaped { waitpid(pid, &status, 0) }
        }
    }
}
