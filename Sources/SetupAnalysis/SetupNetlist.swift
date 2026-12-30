/// The gates of a design and the nets between them.
public struct SetupNetlist: Sendable {
    /// The direction of a port as seen from the design.
    public enum Direction: Sendable, Hashable {
        case input, output
    }

    /// A connection of the design to its environment.
    public struct Port: Sendable {
        public var name: String
        public var direction: Direction

        public init(name: String, direction: Direction) {
            self.name = name
            self.direction = direction
        }
    }

    /// One use of a library cell.
    public struct Instance: Sendable {
        public var name: String
        public var cell: String

        public init(name: String, cell: String) {
            self.name = name
            self.cell = cell
        }
    }

    /// An end of a net. Indices refer to ``SetupNetlist/ports`` and ``SetupNetlist/instances``.
    public enum Terminal: Sendable, Hashable {
        case port(Int)
        case pin(instance: Int, name: String)
    }

    /// A signal net.
    public struct Net: Sendable {
        public var name: String
        public var terminals: [Terminal]

        public init(name: String, terminals: [Terminal]) {
            self.name = name
            self.terminals = terminals
        }
    }

    public var name: String
    public var ports: [Port]
    public var instances: [Instance]
    public var nets: [Net]

    public init(name: String, ports: [Port], instances: [Instance], nets: [Net]) {
        self.name = name
        self.ports = ports
        self.instances = instances
        self.nets = nets
    }
}
