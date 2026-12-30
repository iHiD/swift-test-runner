// Each line and change below is checked against expected_calls.txt.

struct Robot {
    var x: Int
    mutating func step(_ by: Int) {
        x += by
    }
}

func walk(_ steps: Int) -> Int {
    var done = 0
    while done < steps && canMove() {
        move()
        done += 1
    }
    return done
}

let walked = walk(2)
var names: [String] = []
names.append("bob")
var robot = Robot(x: 0)
robot.step(3)
for i in 1...2 { turnLeft(); names.append("r\(i)") }
let label = if walked > 1 { "far" } else { "near" }
var total: Int
total = walked * 10
let maybe: Int? = nil
if let found = maybe {
    total = found
} else if total > 5 {
    total += 1
}
guard let first = names.first else { fatalError() }
var a = 1, b = 2
swap(&a, &b)
let doubled = [1, 2].map { $0 * 2 }
switch total {
case 21:
    move()
default:
    break
}
var count = 0
repeat {
    count += 1
} while count < 2
func describe(_ n: Int) -> String {
    n > 1 ? "far" : "near"
}
let word = describe(walked)
let steps = [1, 2].map { n in
    n * 10
}
