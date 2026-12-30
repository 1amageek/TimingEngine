import TimingCore

/// Holds all tables of a design in one buffer.
struct TableBuffer: Sendable {
    /// The position of a table in the buffer.
    struct Reference: Sendable {
        fileprivate let start: Int32
        fileprivate let rows: Int32
        fileprivate let columns: Int32
    }

    private var values: [Double] = []

    mutating func append(_ table: TimingLUT) -> Reference {
        let start = values.count
        values += table.inputSlews
        values += table.outputLoads
        for row in table.values { values += row }
        return .init(start: Int32(start), rows: Int32(table.inputSlews.count), columns: Int32(table.outputLoads.count))
    }

    /// Interpolates in the cell that contains the point and continues the outer cells linearly.
    func value(_ table: Reference, _ row: Double, _ column: Double) -> Double {
        values.withUnsafeBufferPointer { values in
            let start = Int(table.start), rows = Int(table.rows), columns = Int(table.columns)
            let (i, u) = Self.position(row, values, start, rows), (j, v) = Self.position(column, values, start + rows, columns)
            let base = start + rows + columns + i * columns + j
            func along(_ index: Int) -> Double {
                columns == 1 ? values[index] : values[index] + (values[index + 1] - values[index]) * v
            }
            let low = along(base)
            return rows == 1 ? low : low + (along(base + columns) - low) * u
        }
    }

    private static func position(_ value: Double, _ values: UnsafeBufferPointer<Double>, _ start: Int, _ count: Int) -> (Int, Double) {
        guard count > 1 else { return (0, 0) }
        var index = 0
        while index < count - 2, value > values[start + index + 1] { index += 1 }
        let low = values[start + index]
        return (index, (value - low) / (values[start + index + 1] - low))
    }
}
