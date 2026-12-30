import Foundation

extension LibertyParser {
    /// Returns the timing facts of the cells that the library declares among `cells`.
    ///
    /// - Throws: ``TimingError`` with the line of a fact that the view cannot represent.
    public func timingView(of data: Data, cells: Set<String>) throws -> LibertyTimingView {
        guard let source = String(data: data, encoding: .utf8) else {
            throw TimingError.parseFailure(format: "Liberty", line: 1, message: "Input is not UTF-8.")
        }
        var grammar = try LibertyGrammar(source: source)
        let libraries = try grammar.parse().filter { $0.name == "library" }
        guard libraries.count == 1, let library = libraries.first else {
            throw TimingError.parseFailure(format: "Liberty", line: 1, message: "Expected one library group.")
        }
        return try LibertyTimingViewBuilder(parser: self, library: library).view(of: cells)
    }
}
