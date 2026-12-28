import Foundation
import SwiftParser
import SwiftSyntax

// Writes a copy of a Swift file with calls to program-support/WorldsTrace.swift inserted.
// Every call goes on the line of the code it belongs to, so no line moves,
// and #line, the compiler's line tables and the world's calls keep the student's lines.
//
// `x = walk(2)` on line 9 becomes `__wl(9); x = walk(2); __wv(9, "x", x)`.
//
// Usage: WorldsTrace path/to/main.swift > path/to/copy/main.swift

guard CommandLine.arguments.count == 2,
    let source = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
else {
    FileHandle.standardError.write("Usage: WorldsTrace path/to/main.swift\n".data(using: .utf8)!)
    exit(2)
}

let tree = Parser.parse(source: source)
let converter = SourceLocationConverter(fileName: "main.swift", tree: tree)

func line(_ position: AbsolutePosition) -> Int {
    converter.location(for: position).line
}

func quoted(_ name: String) -> String {
    "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

// MARK: Names

func names(in pattern: PatternSyntax) -> [String] {
    if let identifier = pattern.as(IdentifierPatternSyntax.self) {
        return [identifier.identifier.text]
    }
    if let tuple = pattern.as(TuplePatternSyntax.self) {
        return tuple.elements.flatMap { names(in: $0.pattern) }
    }
    if let binding = pattern.as(ValueBindingPatternSyntax.self) {
        return names(in: binding.pattern)
    }
    return []
}

/// What a statement changed: the name to show, and the code that reads it.
struct Changed {
    let name: String
    let read: String
}

/// The variable that an assigned or called expression belongs to: robot for robot.position.x,
/// and position for self.position.x.
func root(of expression: ExprSyntax) -> Changed? {
    var expression = expression
    var member: String?
    while true {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.text
            if name == "self" {
                guard let member else { return nil }
                return Changed(name: member, read: "self." + member)
            }
            // A capitalised name is a type, as in `Counter.made += 1`, so the change is to its member.
            if let first = name.first, first.isUppercase {
                guard let member else { return nil }
                return Changed(name: member, read: name + "." + member)
            }
            return Changed(name: name, read: name)
        } else if let access = expression.as(MemberAccessExprSyntax.self), let base = access.base {
            member = access.declName.baseName.text
            expression = base
        } else if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            member = nil
            expression = subscriptCall.calledExpression
        } else if let chain = expression.as(OptionalChainingExprSyntax.self) {
            expression = chain.expression
        } else if let unwrap = expression.as(ForceUnwrapExprSyntax.self) {
            expression = unwrap.expression
        } else {
            return nil
        }
    }
}

func isAssignment(_ element: ExprSyntax) -> Bool {
    if element.is(AssignmentExprSyntax.self) { return true }
    guard let op = element.as(BinaryOperatorExprSyntax.self)?.operator.text else { return false }
    return op.hasSuffix("=") && !["==", "!=", "<=", ">=", "===", "!=="].contains(op)
}

/// The expression a statement holds, under any `try` and `await`.
func expression(of item: CodeBlockItemSyntax) -> ExprSyntax? {
    var expression: ExprSyntax?
    if let e = item.item.as(ExprSyntax.self) { expression = e }
    if let statement = item.item.as(ExpressionStmtSyntax.self) { expression = statement.expression }
    while let e = expression {
        if let t = e.as(TryExprSyntax.self) {
            expression = t.expression
        } else if let a = e.as(AwaitExprSyntax.self) {
            expression = a.expression
        } else {
            break
        }
    }
    return expression
}

/// The variables a statement sets: those it declares with a value, and those it assigns.
func assigned(by item: CodeBlockItemSyntax) -> [Changed] {
    if let declaration = item.item.as(VariableDeclSyntax.self) {
        if declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) { return [] }
        return declaration.bindings
            .filter { $0.initializer != nil && $0.accessorBlock == nil }
            .flatMap { names(in: $0.pattern) }
            .filter { $0 != "_" }
            .map { Changed(name: $0, read: $0) }
    }
    guard let sequence = expression(of: item)?.as(SequenceExprSyntax.self) else { return [] }
    let elements = Array(sequence.elements)
    guard elements.count >= 3, isAssignment(elements[1]) else { return [] }
    if let tuple = elements[0].as(TupleExprSyntax.self) {
        var found: [Changed] = []
        for changed in tuple.elements.compactMap({ root(of: $0.expression) }) where !found.contains(where: { $0.name == changed.name }) {
            found.append(changed)
        }
        return found
    }
    return root(of: elements[0]).map { [$0] } ?? []
}

/// The code that reads a variable where a node is, if the variable is declared there.
/// A statement can change a variable through a method call or `&`, with no assignment,
/// and a method can change an instance of a class held in a `let`.
func variable(_ name: String, at node: Syntax) -> String? {
    var child = node
    var parent = node.parent
    var inStaticFunction = false
    while let current = parent {
        if let list = current.as(CodeBlockItemListSyntax.self) {
            let topLevel = list.parent?.is(SourceFileSyntax.self) == true
            for item in list {
                // Top-level variables in main.swift are globals, which functions can use from anywhere.
                if !topLevel && item.position >= child.position { break }
                guard let declaration = item.item.as(VariableDeclSyntax.self) else { continue }
                if declaration.bindings.contains(where: { names(in: $0.pattern).contains(name) }) {
                    return name
                }
            }
        } else if let function = current.as(FunctionDeclSyntax.self) {
            if function.signature.parameterClause.parameters.contains(where: { ($0.secondName ?? $0.firstName).text == name }) {
                return name
            }
            if function.modifiers.contains(where: { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }) {
                inStaticFunction = true
            }
        } else if let closure = current.as(ClosureExprSyntax.self) {
            if let parameters = closure.signature?.parameterClause {
                let declared: [String]
                switch parameters {
                case .simpleInput(let list): declared = list.map { $0.name.text }
                case .parameterClause(let clause): declared = clause.parameters.map { ($0.secondName ?? $0.firstName).text }
                }
                if declared.contains(name) { return name }
            }
        } else if let loop = current.as(ForStmtSyntax.self), child.id == loop.body.id {
            if names(in: loop.pattern).contains(name) { return name }
        } else if let members = current.as(MemberBlockSyntax.self) {
            if inStaticFunction { return nil }
            for member in members.members {
                guard let declaration = member.decl.as(VariableDeclSyntax.self),
                    !declaration.modifiers.contains(where: { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }),
                    declaration.bindings.contains(where: { names(in: $0.pattern).contains(name) })
                else { continue }
                return "self." + name
            }
            return nil
        }
        child = current
        parent = current.parent
    }
    return nil
}

/// The variables a statement may change without assigning them:
/// the receiver of a method call, such as `names` in `names.append(x)`, and each `&x` it passes.
func mayChange(_ item: CodeBlockItemSyntax) -> [Changed] {
    guard let expression = expression(of: item) else { return [] }
    var found: [Changed] = []
    func add(_ candidate: Changed?) {
        guard let candidate, !found.contains(where: { $0.name == candidate.name }) else { return }
        if candidate.read.hasPrefix("self.") {
            if variable(candidate.name, at: Syntax(item)) == candidate.read { found.append(candidate) }
        } else if let read = variable(candidate.name, at: Syntax(item)) {
            found.append(Changed(name: candidate.name, read: read))
        }
    }
    if let call = expression.as(FunctionCallExprSyntax.self),
        let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base
    {
        add(root(of: base))
    }
    final class InOutFinder: SyntaxVisitor {
        var roots: [Changed] = []
        override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
            if let changed = root(of: node.expression) { roots.append(changed) }
            return .skipChildren
        }
        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }
    let finder = InOutFinder(viewMode: .sourceAccurate)
    finder.walk(expression)
    finder.roots.forEach(add)
    return found
}

// MARK: Where calls can't go

func containsAwait(_ node: CodeBlockItemSyntax) -> Bool {
    final class Finder: SyntaxVisitor {
        var found = false
        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }
    }
    let finder = Finder(viewMode: .sourceAccurate)
    finder.walk(node)
    return finder.found
}

/// A call such as `fatalError()`, which never returns, can stand in for any value, and wrapping it breaks that.
func neverReturns(_ expression: ExprSyntax) -> Bool {
    guard let call = expression.as(FunctionCallExprSyntax.self),
        let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
    else { return false }
    return ["fatalError", "preconditionFailure", "abort", "exit"].contains(name)
}

func isDeclarationOnly(_ item: CodeBlockItemSyntax) -> Bool {
    if let variable = item.item.as(VariableDeclSyntax.self) {
        return variable.bindings.allSatisfy { $0.initializer == nil }
    }
    return item.item.is(DeclSyntax.self)
}

/// Whether an `if` or a `switch` gives a value, as in `let label = if ready { "go" } else { "wait" }`.
/// Each branch of one must stay a single expression.
func givesValue(_ node: Syntax) -> Bool {
    guard let parent = node.parent else { return false }
    if parent.is(IfExprSyntax.self) { return givesValue(parent) }
    let holder = parent.is(ExpressionStmtSyntax.self) ? parent.parent : parent
    guard let holder else { return false }
    if let item = holder.as(CodeBlockItemSyntax.self) {
        guard let list = item.parent?.as(CodeBlockItemListSyntax.self) else { return false }
        return isValueList(list)
    }
    return true
}

/// Whether a list of statements is a single expression that gives its block's value:
/// the body of a closure, a getter, a function that returns something, or a branch of an `if` or `switch` that gives a value.
func isValueList(_ list: CodeBlockItemListSyntax) -> Bool {
    guard list.count == 1, let only = list.first else { return false }
    guard only.item.is(ExprSyntax.self) || only.item.is(ExpressionStmtSyntax.self) else { return false }
    guard let parent = list.parent else { return false }
    if parent.is(ClosureExprSyntax.self) || parent.is(AccessorBlockSyntax.self) { return true }
    if let switchCase = parent.as(SwitchCaseSyntax.self),
        let switchExpression = switchCase.parent?.parent?.as(SwitchExprSyntax.self)
    {
        return givesValue(Syntax(switchExpression))
    }
    guard let block = parent.as(CodeBlockSyntax.self), let owner = block.parent else { return false }
    if let function = owner.as(FunctionDeclSyntax.self) { return function.signature.returnClause != nil }
    if owner.is(AccessorDeclSyntax.self) { return true }
    if owner.is(IfExprSyntax.self) { return givesValue(owner) }
    return false
}

func isInInitializer(_ node: Syntax) -> Bool {
    var parent = node.parent
    while let current = parent {
        if current.is(InitializerDeclSyntax.self) || current.is(DeinitializerDeclSyntax.self) { return true }
        if current.is(FunctionDeclSyntax.self) || current.is(ClosureExprSyntax.self) || current.is(MemberBlockSyntax.self) { return false }
        parent = current.parent
    }
    return false
}

// MARK: The rewrite

final class Tracer: SyntaxVisitor {
    var inserts: [(offset: Int, text: String)] = []

    func insert(_ text: String, at position: AbsolutePosition) {
        inserts.append((position.utf8Offset, text))
    }

    func reports(_ changed: [Changed], line: Int, call: String = "__wv") -> String {
        changed.map { "\(call)(\(line), \(quoted($0.name)), \($0.read))" }.joined(separator: "; ")
    }

    override func visit(_ list: CodeBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        if isValueList(list) {
            traceValue(list)
            return .visitChildren
        }
        let reportsVariables = !isInInitializer(Syntax(list))
        for item in list {
            // A directive such as #if must start its own line.
            if item.item.is(IfConfigDeclSyntax.self) || isDeclarationOnly(item) { continue }
            let start = item.positionAfterSkippingLeadingTrivia
            let n = line(start)
            insert("__wl(\(n)); ", at: start)
            guard reportsVariables else { continue }

            var after: [String] = []
            let set = assigned(by: item)
            if !set.isEmpty { after.append(reports(set, line: n)) }
            let changed = mayChange(item).filter { c in !set.contains { $0.name == c.name } }
            if !changed.isEmpty { after.append(reports(changed, line: n, call: "__wm")) }
            if let guardStatement = item.item.as(GuardStmtSyntax.self) {
                let bound = bindings(in: guardStatement.conditions)
                if !bound.isEmpty { after.append(reports(bound, line: n)) }
            }
            if !after.isEmpty {
                insert("; " + after.joined(separator: "; "), at: item.item.endPositionBeforeTrailingTrivia)
            }
        }
        return .visitChildren
    }

    /// A single expression that gives its block's value stays one expression:
    /// `{ $0 * 2 }` on line 7 becomes `{ __wlv(7, $0 * 2) }`.
    /// A function's body also gets its frame and parameters, and a `return`.
    func traceValue(_ list: CodeBlockItemListSyntax) {
        guard let item = list.first, let expression = expression(of: item) else { return }
        if neverReturns(expression) { return }
        let gives = expression.is(IfExprSyntax.self) || expression.is(SwitchExprSyntax.self)
        if !gives && containsAwait(item) { return }
        if let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self) {
            insert(entry(of: function) + " return ", at: item.positionAfterSkippingLeadingTrivia)
        }
        if !gives {
            insert("__wlv(\(line(expression.positionAfterSkippingLeadingTrivia)), ", at: expression.positionAfterSkippingLeadingTrivia)
            insert(")", at: expression.endPositionBeforeTrailingTrivia)
        }
    }

    /// The calls at the start of a function's body: its frame, and its parameters on the line of its `func`.
    func entry(of function: FunctionDeclSyntax) -> String {
        let n = line(function.funcKeyword.positionAfterSkippingLeadingTrivia)
        var text = "__wenter(); defer { __wexit() };"
        let parameters = function.signature.parameterClause.parameters
            .map { ($0.secondName ?? $0.firstName).text }
            .filter { $0 != "_" }
        if !parameters.isEmpty {
            text += " " + reports(parameters.map { Changed(name: $0, read: $0) }, line: n) + ";"
        }
        return text
    }

    func bindings(in conditions: ConditionElementListSyntax) -> [Changed] {
        conditions.flatMap { element -> [Changed] in
            guard let binding = element.condition.as(OptionalBindingConditionSyntax.self) else { return [] }
            return names(in: binding.pattern).filter { $0 != "_" }.map { Changed(name: $0, read: $0) }
        }
    }

    /// Sends a loop's line each time it checks its condition.
    func announce(_ conditions: ConditionElementListSyntax, line n: Int) {
        guard let first = conditions.first,
            !conditions.contains(where: { $0.condition.is(AvailabilityConditionSyntax.self) })
        else { return }
        insert("__wc(\(n)), ", at: first.positionAfterSkippingLeadingTrivia)
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        let n = line(node.whileKeyword.positionAfterSkippingLeadingTrivia)
        announce(node.conditions, line: n)
        let bound = bindings(in: node.conditions)
        if !bound.isEmpty && !isInInitializer(Syntax(node)) {
            insert(" " + reports(bound, line: n) + ";", at: node.body.leftBrace.endPositionBeforeTrailingTrivia)
        }
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        let n = line(node.whileKeyword.positionAfterSkippingLeadingTrivia)
        insert("__wc(\(n)) && (", at: node.condition.positionAfterSkippingLeadingTrivia)
        insert(")", at: node.condition.endPositionBeforeTrailingTrivia)
        return .visitChildren
    }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        let n = line(node.ifKeyword.positionAfterSkippingLeadingTrivia)
        // An `else if` starts a line of its own, which the statement before it didn't announce.
        if node.parent?.is(IfExprSyntax.self) == true {
            announce(node.conditions, line: n)
        }
        let bound = bindings(in: node.conditions)
        if !bound.isEmpty && !isInInitializer(Syntax(node)) && !givesValue(Syntax(node)) {
            insert(" " + reports(bound, line: n) + ";", at: node.body.leftBrace.endPositionBeforeTrailingTrivia)
        }
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        let n = line(node.forKeyword.positionAfterSkippingLeadingTrivia)
        var text = " __wl(\(n));"
        let loopNames = names(in: node.pattern).filter { $0 != "_" }
        if !loopNames.isEmpty && !isInInitializer(Syntax(node)) {
            text += " " + reports(loopNames.map { Changed(name: $0, read: $0) }, line: n) + ";"
        }
        insert(text, at: node.body.leftBrace.endPositionBeforeTrailingTrivia)
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let body = node.body, !isValueList(body.statements) else { return .visitChildren }
        insert(" " + entry(of: node), at: body.leftBrace.endPositionBeforeTrailingTrivia)
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            insert(" __wenter(); defer { __wexit() };", at: body.leftBrace.endPositionBeforeTrailingTrivia)
        }
        return .visitChildren
    }
}

let tracer = Tracer(viewMode: .sourceAccurate)
tracer.walk(tree)

// Inserts are made from the end of the file, so each offset still points where it did.
// Two inserts at one place keep the order they were found in.
var bytes = Array(source.utf8)
for (_, insert) in tracer.inserts.enumerated().sorted(by: { ($0.element.offset, $0.offset) > ($1.element.offset, $1.offset) }) {
    bytes.insert(contentsOf: Array(insert.text.utf8), at: insert.offset)
}
FileHandle.standardOutput.write(Data(bytes))
