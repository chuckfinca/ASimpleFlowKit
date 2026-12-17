/// The answer an action is waiting for from one presented modal. It is settled once, after the modal has
/// gone: with the answer if the modal gave one before it went, with `CancellationError` if it didn't.
@MainActor
protocol PendingModalAnswer: AnyObject {
    func settle()
}

@MainActor
final class PendingModalResult<Result: Sendable>: PendingModalAnswer {
    private var continuation: CheckedContinuation<Result, any Error>?
    private var answer: Result?

    init(_ continuation: CheckedContinuation<Result, any Error>) {
        self.continuation = continuation
    }

    /// Keeps the first answer; later ones, and any after settling, are ignored.
    /// - Returns: Whether this answer was kept.
    func accept(_ result: Result) -> Bool {
        guard continuation != nil, answer == nil else { return false }
        answer = result
        return true
    }

    func settle() {
        guard let continuation else { return }
        self.continuation = nil
        if let answer {
            continuation.resume(returning: answer)
        } else {
            continuation.resume(throwing: CancellationError())
        }
    }
}
