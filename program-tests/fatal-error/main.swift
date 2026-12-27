func first(_ steps: [Int]) -> Int {
    return steps[3]
}

func count(_ steps: [Int]) -> Int {
    return first(steps) + 1
}

move()
print(count([1, 2]))
