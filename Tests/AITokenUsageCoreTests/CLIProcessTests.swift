import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct CLIProcessTests {
    private func shell(_ script: String, input: [String] = [], environment: [String: String] = [:]) -> CLICommand {
        CLICommand(
            executable: URL(filePath: "/bin/sh"), arguments: ["-c", script], environment: environment,
            workingDirectory: FileManager.default.temporaryDirectory, input: input)
    }

    private func collect(_ command: CLICommand) async throws -> [String] {
        var lines: [String] = []
        for try await line in CLIProcess.lines(of: command) { lines.append(String(decoding: line, as: UTF8.self)) }
        return lines
    }

    @Test func readsTheLinesTheCommandWrites() async throws {
        #expect(try await collect(shell("printf 'one\\ntwo\\n'")) == ["one", "two"])
    }

    @Test func keepsALastLineWithoutNewline() async throws {
        #expect(try await collect(shell("printf 'one\\ntwo'")) == ["one", "two"])
    }

    @Test func closesTheInputWhenAsked() async throws {
        var command = shell("cat; echo done")
        command.closesInput = true
        #expect(try await collect(command) == ["done"])
    }

    @Test func sendsTheInputLines() async throws {
        #expect(try await collect(shell("read a; read b; echo \"$b $a\"", input: ["first", "second"])) == ["second first"])
    }

    @Test func passesOnlyTheGivenEnvironment() async throws {
        #expect(try await collect(shell("echo \"$GIVEN|${HOME:-none}\"", environment: ["GIVEN": "yes"])) == ["yes|none"])
    }

    @Test func stopsAtTheTimeout() async throws {
        let command = shell("sleep 30")
        let start = ContinuousClock.now
        await #expect(throws: CLIError.timedOut) {
            try await CLIProcess.withTimeout(.milliseconds(200)) { try await collect(command) }
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func refusesEndlessOutput() async throws {
        await #expect(throws: CLIError.outputTooLarge) { try await collect(shell("yes")) }
    }

    @Test func reapsACLIThatExitsAtOnce() async throws {
        let pid = try #require(try await collect(shell("echo $$")).first.flatMap { pid_t($0) })
        let deadline = ContinuousClock.now + .seconds(5)
        while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(kill(pid, 0) == -1)
    }

    @Test func endsWhenTheCLIExitsThoughAProcessItLeftKeepsStdoutOpen() async throws {
        let command = shell("perl -MPOSIX -e 'fork and exit; POSIX::setsid(); sleep 30'; echo done")
        let start = ContinuousClock.now
        #expect(try await CLIProcess.withTimeout(.seconds(10)) { try await collect(command) } == ["done"])
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func failsToLaunchAMissingFile() async throws {
        var command = shell("")
        command.executable = URL(filePath: "/nonexistent/cli")
        await #expect(throws: CLIError.self) { try await collect(command) }
    }

    @Test func runsAQuietCommandAndReturnsItsExitCode() async throws {
        #expect(try await CLIProcess.run(shell("echo secret-url; exit 0"), timeout: .seconds(5)) == 0)
        #expect(try await CLIProcess.run(shell("exit 7"), timeout: .seconds(5)) == 7)
    }

    @Test func stopsARunningCommandWhenCancelled() async throws {
        let task = Task { try await CLIProcess.run(shell("sleep 30"), timeout: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
