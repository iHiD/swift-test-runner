// A program's own print takes the place of the standard library's.

func print(_ text: String) {
    Swift.print("mine: " + text)
}

print("hi")
