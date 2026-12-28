// Each function's last parameter fills itself in with the line of the code that calls it.

func move(line: Int = #line) {
    Interop.exec("move", line: line)
}

func turnLeft(line: Int = #line) {
    Interop.exec("turn_left", line: line)
}

func canMove(line: Int = #line) -> Bool {
    return Interop.exec("can_move", line: line) == "true"
}
