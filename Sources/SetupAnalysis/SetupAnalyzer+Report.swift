import TimingCore

extension SetupAnalyzer {
    /// Returns the setup slacks for the given wires.
    ///
    /// - Throws: ``SetupAnalysisError/invalidWires(net:reason:)`` or `CancellationError`.
    /// - Complexity: O((*a* + *p*) · *c*) for *a* arcs, *p* pins and *c* clocks.
    public func report(for wires: WireEstimate) throws -> SetupReport {
        var pass = SetupPass(self)
        try pass.loadWires(wires)
        try pass.propagateArrivals()
        let endpoints = pass.checkEndpoints()
        try pass.propagateRequirements()
        return pass.report(endpoints)
    }
}
