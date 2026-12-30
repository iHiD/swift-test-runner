#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
import Darwin
#endif

enum Interop {
    nonisolated(unsafe) private static let pipes = open()

    /// Sends a call and returns the reply's value.
    @discardableResult
    static func exec(_ name: String, line: Int, _ args: CustomStringConvertible...) -> String {
        send(([name, String(line)] + args.map { $0.description }).joined(separator: "\t"))
    }

    private static func open() -> (calls: UnsafeMutablePointer<FILE>, replies: UnsafeMutablePointer<FILE>) {
        guard let callsPath = getenv("INTEROP_CALLS"), let repliesPath = getenv("INTEROP_REPLIES"),
            let calls = fopen(callsPath, "w"), let replies = fopen(repliesPath, "r")
        else {
            let message = "INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n"
            _ = message.withCString { write(2, $0, strlen($0)) }
            _exit(1)
        }
        send("program_started\t0", calls, replies)
        return (calls, replies)
    }

    private static func send(_ call: String) -> String {
        send(call, pipes.calls, pipes.replies)
    }

    @discardableResult
    private static func send(
        _ call: String, _ calls: UnsafeMutablePointer<FILE>, _ replies: UnsafeMutablePointer<FILE>
    ) -> String {
        fputs(call + "\n", calls)
        fflush(calls)

        var buffer: UnsafeMutablePointer<CChar>? = nil
        var capacity = 0
        defer { free(buffer) }
        guard getline(&buffer, &capacity, replies) > 0, let buffer else { stop(1) }

        var reply = String(cString: buffer)
        if reply.hasSuffix("\n") { reply.removeLast() }
        let parts = reply.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        if parts[0] == "done" { stop(0) }
        if parts[0] != "ok" { stop(1) }
        return parts.count > 1 ? String(parts[1]) : ""
    }

    // No defer block or atexit handler in the student's code runs after _exit.
    private static func stop(_ code: Int32) -> Never {
        fflush(nil)
        _exit(code)
    }
}
