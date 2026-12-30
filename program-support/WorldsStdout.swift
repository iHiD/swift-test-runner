// bin/prepare-programs.sh compiles this file into the WorldsStdout module when the image is built.
// bin/build-program.sh links the module into the program and imports it into each of the program's files,
// so its print functions take the place of the standard library's.
// Each print sends its text to the caller as @stdout_written, with the line that printed it,
// on the pipe that carries the program's calls.
// Swift fills in `line: Int = #line` with the line of the code that calls the function.

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
import Darwin
#endif

// -2 until the pipe has been opened, and -1 if there is no pipe.
nonisolated(unsafe) private var worldsStdoutCalls: Int32 = -2

private func worldsStdoutPipe() -> Int32 {
    if worldsStdoutCalls == -2 {
        if let path = getenv("INTEROP_CALLS") {
            worldsStdoutCalls = open(path, O_WRONLY | O_CLOEXEC)
        } else {
            worldsStdoutCalls = -1
        }
    }
    return worldsStdoutCalls
}

private func worldsStdoutEscape(_ text: String) -> String {
    var escaped = ""
    for character in text.unicodeScalars {
        switch character {
        case "\\": escaped += "\\\\"
        case "\t": escaped += "\\t"
        case "\n": escaped += "\\n"
        case "\r": escaped += "\\r"
        default: escaped.unicodeScalars.append(character)
        }
    }
    return escaped
}

// The event is written at once, and the world's library flushes each call,
// so the caller reads prints and calls in the order they happened.
private func worldsStdoutSend(_ line: Int, _ text: String) {
    let calls = worldsStdoutPipe()
    if calls < 0 {
        Swift.print(text, terminator: "")
        return
    }
    var event = Array("@stdout_written\t\(line)\t\(worldsStdoutEscape(text))\n".utf8)
    var start = 0
    while start < event.count {
        let written = event.withUnsafeMutableBytes { write(calls, $0.baseAddress! + start, $0.count - start) }
        if written < 0 && errno == EINTR { continue }
        if written <= 0 { return }
        start += written
    }
}

// A parameter pack wins over the standard library's `_ items: Any...`.
// A function shaped like the standard library's, with `line` added, compiles but never gets a call.
public func print<each T>(_ items: repeat each T, separator: String = " ", terminator: String = "\n", line: Int = #line) {
    var text = ""
    var first = true
    for item in repeat each items {
        if !first { text += separator }
        first = false
        Swift.print(item, terminator: "", to: &text)
    }
    worldsStdoutSend(line, text + terminator)
}

// The pack version loses to the standard library's for `print()` with no items.
public func print(separator: String = " ", terminator: String = "\n", line: Int = #line) {
    worldsStdoutSend(line, terminator)
}

// Without this, the module's print would hide the standard library's print(_:to:).
public func print<Target: TextOutputStream>(
    _ items: Any..., separator: String = " ", terminator: String = "\n", to output: inout Target
) {
    var text = ""
    for (index, item) in items.enumerated() {
        if index > 0 { text += separator }
        Swift.print(item, terminator: "", to: &text)
    }
    output.write(text + terminator)
}

public func debugPrint<each T>(_ items: repeat each T, separator: String = " ", terminator: String = "\n", line: Int = #line) {
    var text = ""
    var first = true
    for item in repeat each items {
        if !first { text += separator }
        first = false
        Swift.debugPrint(item, terminator: "", to: &text)
    }
    worldsStdoutSend(line, text + terminator)
}

public func debugPrint(separator: String = " ", terminator: String = "\n", line: Int = #line) {
    worldsStdoutSend(line, terminator)
}

public func debugPrint<Target: TextOutputStream>(
    _ items: Any..., separator: String = " ", terminator: String = "\n", to output: inout Target
) {
    var text = ""
    for (index, item) in items.enumerated() {
        if index > 0 { text += separator }
        Swift.debugPrint(item, terminator: "", to: &text)
    }
    output.write(text + terminator)
}
