// bin/prepare-programs.sh compiles this file into the WorldsTrace module when the image is built,
// and bin/build-program.sh links it into a copy of the program that src/WorldsTrace has rewritten.
// It receives the calls inserted in main.swift. Each line is sent to the caller as @line_started
// when it starts, and each variable a line set as @variable_changed after it,
// on the pipe that carries the program's calls.
// Each event is written at once, and the world's library flushes each call,
// so the caller reads lines, changes and calls in the order they happened, even if the program crashes.

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
import Darwin
#endif

private let worldsLineLimit = 10_000
private let worldsValueLimit = 200

// -2 until the pipe has been opened, and -1 if there is no pipe.
nonisolated(unsafe) private var worldsTraceCalls: Int32 = -2
nonisolated(unsafe) private var worldsStopped = false
nonisolated(unsafe) private var worldsLines = 0
// Each call of a function the student wrote is a frame, with the last value sent for each of its variables.
nonisolated(unsafe) private var worldsFrames: [(id: Int, values: [String: String])] = [(0, [:])]
nonisolated(unsafe) private var worldsNextFrame = 1
// The frame and line of the last event, if it was a line, so the same line isn't sent twice in a row.
nonisolated(unsafe) private var worldsLastLine: (frame: Int, line: Int)?

private func worldsSend(_ event: String) {
    if worldsTraceCalls == -2 {
        if let path = getenv("INTEROP_CALLS") {
            worldsTraceCalls = open(path, O_WRONLY | O_CLOEXEC)
        } else {
            worldsTraceCalls = -1
        }
    }
    guard worldsTraceCalls >= 0 else { return }
    let bytes = Array(event.utf8)
    var start = 0
    while start < bytes.count {
        let written = bytes.withUnsafeBytes { write(worldsTraceCalls, $0.baseAddress! + start, $0.count - start) }
        if written < 0 && errno == EINTR { continue }
        if written <= 0 { return }
        start += written
    }
}

private func worldsEscape(_ text: String) -> String {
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

// Strings show as Swift writes them ("bob"), and an optional shows its value or nil.
// An instance of a class shows its properties, as a struct does: Counter(count: 2).
private func worldsFormat(_ value: Any, depth: Int = 0) -> String {
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .optional {
        guard let wrapped = mirror.children.first else { return "nil" }
        return worldsFormat(wrapped.value, depth: depth)
    }
    var text: String
    if value is String || value is Substring || value is Character {
        text = String(reflecting: value)
    } else if mirror.displayStyle == .class && depth < 2
        && !(value is CustomStringConvertible) && !(value is CustomDebugStringConvertible)
    {
        let properties = mirror.children.map { ($0.label ?? "_") + ": " + worldsFormat($0.value, depth: depth + 1) }
        text = "\(type(of: value))(" + properties.joined(separator: ", ") + ")"
    } else {
        text = String(describing: value)
    }
    if text.count > worldsValueLimit {
        text = String(text.prefix(worldsValueLimit)) + "…"
    }
    return text
}

public func __wenter() {
    worldsFrames.append((worldsNextFrame, [:]))
    worldsNextFrame += 1
}

public func __wexit() {
    if worldsFrames.count > 1 { worldsFrames.removeLast() }
    worldsLastLine = nil
}

public func __wl(_ line: Int) {
    if worldsStopped { return }
    let frame = worldsFrames[worldsFrames.count - 1].id
    // Several statements on one line, such as a one-line if, are one run of that line.
    if let last = worldsLastLine, last.frame == frame, last.line == line { return }
    worldsLastLine = (frame, line)
    worldsLines += 1
    if worldsLines > worldsLineLimit {
        worldsStopped = true
        worldsSend("@lines_stopped\t\(line)\n")
    } else {
        worldsSend("@line_started\t\(line)\n")
    }
}

// A loop's condition, which sends the loop's line each time it is checked.
public func __wc(_ line: Int) -> Bool {
    __wl(line)
    return true
}

/// Sends the line of a single expression that gives its block's value, such as a closure's body, and gives the value.
public func __wlv<T>(_ line: Int, _ value: @autoclosure () throws -> T) rethrows -> T {
    __wl(line)
    return try value()
}

/// Sends a variable the line set.
public func __wv<T>(_ line: Int, _ name: String, _ value: T) {
    if worldsStopped { return }
    let text = worldsFormat(value)
    worldsFrames[worldsFrames.count - 1].values[name] = text
    worldsLastLine = nil
    worldsSend("@variable_changed\t\(line)\t\(worldsEscape(name))\t\(worldsEscape(text))\n")
}

/// Sends a variable the line may have changed, such as `names` in `names.append(x)`, if its value has changed.
public func __wm<T>(_ line: Int, _ name: String, _ value: T) {
    if worldsStopped { return }
    let text = worldsFormat(value)
    if worldsFrames[worldsFrames.count - 1].values[name] == text { return }
    __wv(line, name, value)
}
