import Foundation
import TimingCore

extension SetupConstraints {
    /// Reads the commands of an SDC source.
    ///
    /// - Parameters:
    ///   - timeUnit: The seconds of one unit of time in the source.
    ///   - capacitanceUnit: The farads of one unit of capacitance in the source.
    /// - Throws: ``SetupAnalysisError`` with the line of any command or option that setup analysis does not evaluate.
    public init(sdc data: Data, timeUnit: Double, capacitanceUnit: Double) throws {
        guard let source = String(data: data, encoding: .utf8) else {
            throw SetupAnalysisError.constraint(line: 1, message: "The source is not UTF-8.")
        }
        self.init()
        var reader = SDCReader(timeUnit: timeUnit, capacitanceUnit: capacitanceUnit)
        for command in try SDCCommand.commands(in: source) { try reader.apply(command, to: &self) }
    }
}
