/// One command of an SDC source with its words.
struct SDCCommand {
    /// A word or a bracketed query for objects.
    enum Word: Equatable {
        case text(String)
        case objects(query: String, names: [String])
    }

    let line: Int
    let name: String
    let words: [Word]

    /// Splits `source` into commands. Substitutions other than object queries are refused.
    static func commands(in source: String) throws -> [SDCCommand] {
        var result: [SDCCommand] = []
        var line = 1, start = 1
        var words: [Word] = []
        var characters = source.makeIterator()
        var next = characters.next()

        func fail(_ message: String) -> SetupAnalysisError { .constraint(line: line, message: message) }
        func advance() {
            if let next, next.isNewline { line += 1 }
            next = characters.next()
        }
        func end() throws {
            defer { words.removeAll() }
            guard let first = words.first else { return }
            guard case .text(let name) = first else { throw SetupAnalysisError.constraint(line: start, message: "A command begins with a query.") }
            result.append(.init(line: start, name: name, words: Array(words.dropFirst())))
        }
        /// Reads up to the brace that closes the open one.
        func braced() throws -> String {
            var text = "", depth = 1
            advance()
            while let character = next {
                if character == "{" { depth += 1 }
                if character == "}" { depth -= 1; if depth == 0 { advance(); return text } }
                text.append(character)
                advance()
            }
            throw fail("A brace is not closed.")
        }
        func quoted() throws -> String {
            var text = ""
            advance()
            while let character = next {
                if character == "\"" { advance(); return text }
                guard character != "$", character != "[", character != "\\" else { throw fail("Substitution in a quoted word.") }
                text.append(character)
                advance()
            }
            throw fail("A quote is not closed.")
        }
        func bare(until close: Character?) throws -> String {
            var text = ""
            while let character = next, !character.isWhitespace, character != ";", character != close {
                // Tcl gives these characters a meaning that this reader does not evaluate.
                guard character != "$", character != "\"", character != "{" else { throw fail("Substitution in a word.") }
                if character == "\\" {
                    advance()
                    guard let escaped = next, !escaped.isNewline else { break }
                    text.append(escaped)
                } else { text.append(character) }
                advance()
            }
            return text
        }
        func query() throws -> Word {
            advance()
            var names: [String] = []
            while let character = next, character != "]" {
                if character.isWhitespace { advance() }
                else if character == "{" { names += try braced().split(whereSeparator: \.isWhitespace).map(String.init) }
                else if character == "\"" { names += try quoted().split(whereSeparator: \.isWhitespace).map(String.init) }
                else if character == "[" { throw fail("A query inside a query.") }
                else { names.append(try bracketBare()) }
            }
            guard next == "]", !names.isEmpty else { throw fail("A query is not complete.") }
            advance()
            return .objects(query: names[0], names: Array(names.dropFirst()))
        }
        /// Reads a word of a query, in which brackets may enclose the bit of a bus.
        func bracketBare() throws -> String {
            var text = "", depth = 0
            while let character = next, !character.isWhitespace {
                if character == "]" { if depth == 0 { break }; depth -= 1 }
                if character == "[" { depth += 1 }
                guard character != "$" else { throw fail("Substitution in a word.") }
                if character == "\\" {
                    advance()
                    guard let escaped = next else { break }
                    text.append(escaped)
                } else { text.append(character) }
                advance()
            }
            return text
        }

        while let character = next {
            if words.isEmpty { start = line }
            if character == "\\" {
                advance()
                guard let following = next, following.isNewline else { throw fail("A backslash outside a word.") }
                advance()
            } else if character.isNewline || character == ";" { try end(); advance() }
            else if character.isWhitespace { advance() }
            else if character == "#", words.isEmpty { while let skipped = next, !skipped.isNewline { advance() } }
            else if character == "[" { words.append(try query()) }
            else if character == "{" { words.append(.text(try braced())) }
            else if character == "\"" { words.append(.text(try quoted())) }
            else { words.append(.text(try bare(until: nil))) }
        }
        try end()
        return result
    }
}
