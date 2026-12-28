// Each print below is checked against expected_calls.txt with its line number.

struct Robot: CustomStringConvertible {
    var x: Int
    var description: String { "Robot at \(x)" }
}

print("one", 1)
print("two",
      "lines", separator: " ")
print("a\ttab")
print("!", terminator: "")
print()
print("back\\slash")
var text = ""
print("kept", to: &text)
print(text, terminator: "")
move()
print(Robot(x: 3), [1, 2], nil as Int?)
debugPrint("quoted")
func greet(_ name: String) {
    print("hello", name)
}
greet("bob")
