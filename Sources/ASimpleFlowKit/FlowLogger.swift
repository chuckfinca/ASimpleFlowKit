/// Where the kit's log lines go. The app passes its own (os.Logger, a file, print); silent by default.
public struct FlowLogger: Sendable {
    private let write: @Sendable (String) -> Void

    public init(_ write: @escaping @Sendable (String) -> Void) {
        self.write = write
    }

    public func log(_ message: String) {
        write(message)
    }

    public static let silent = FlowLogger { _ in }
    public static let print = FlowLogger { Swift.print($0) }
}
