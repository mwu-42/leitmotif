import Darwin
import Foundation

/// Runs a program with `posix_spawn`, its arguments passed as their own UTF-8 bytes. Foundation's
/// `Process` turns each argument into a file-system path first, which decomposes it ("é" becomes "e" and
/// an accent, Korean comes apart into its letters), and a message sent that way arrives changed. The
/// child gets only its three standard streams (nothing else of the app's is inherited).
enum Spawn {
    struct Result: Sendable {
        var status: Int32
        var output: String
        var errors: String
        /// Stopped for taking longer than it was given.
        var timedOut: Bool
    }

    struct Failure: Error, Sendable {
        let code: Int32
    }

    static func run(_ path: String, _ arguments: [String], wait: TimeInterval) throws(Failure) -> Result {
        var output: [Int32] = [0, 0], errors: [Int32] = [0, 0]
        guard pipe(&output) == 0 else { throw Failure(code: errno) }
        guard pipe(&errors) == 0 else {
            close(output[0]); close(output[1])
            throw Failure(code: errno)
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The child starts with no signals blocked and every one as it comes by default: otherwise it
        // takes on this thread's mask (Swift's own threads block SIGTERM), and couldn't be stopped.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, path, &actions, &attributes, argv, environ)
        close(output[1])
        close(errors[1])
        guard spawned == 0 else {
            close(output[0]); close(errors[0])
            throw Failure(code: spawned)
        }

        // Given up on after `wait`: stopped, then its pipes read to their ends.
        let stopped = Stopped()
        let deadline = DispatchWorkItem {
            stopped.set()
            kill(pid, SIGTERM)
            // And if asking didn't stop it, made to (before it's waited for, so the pid is still its).
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if !stopped.reaped { kill(pid, SIGKILL) } }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + wait, execute: deadline)
        // Both read at once, so a child filling one pipe can't block on it while the other's read.
        let group = DispatchGroup()
        var said = Data(), complained = Data()
        group.enter()
        DispatchQueue.global().async {
            said = FileHandle(fileDescriptor: output[0], closeOnDealloc: true).readDataToEndOfFile()
            group.leave()
        }
        complained = FileHandle(fileDescriptor: errors[0], closeOnDealloc: true).readDataToEndOfFile()
        group.wait()
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        stopped.reap()
        deadline.cancel()
        // Exited normally: its code; stopped by a signal: 128 and the signal, as shells say it.
        let code = status & 0x7F == 0 ? (status >> 8) & 0xFF : 128 + (status & 0x7F)
        return Result(status: code, output: String(decoding: said, as: UTF8.self), errors: String(decoding: complained, as: UTF8.self),
                      timedOut: stopped.value)
    }

    private final class Stopped: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        private var done = false
        func set() { lock.withLock { stopped = true } }
        var value: Bool { lock.withLock { stopped } }
        func reap() { lock.withLock { done = true } }
        var reaped: Bool { lock.withLock { done } }
    }
}
