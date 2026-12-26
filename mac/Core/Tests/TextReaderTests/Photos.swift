import CoreGraphics
import Foundation
@testable import TextReader
import Vision

/// Apple's recognition holds its thread while it waits for another one. Tests share only a few
/// threads, one per core, so several recognitions at once can wait for each other for ever. That
/// happened on GitHub's small Mac. Here they run one after the other, on a thread that no test needs.
enum Photos {
    private static let queue = DispatchQueue(label: "photos in tests")

    private struct Carried<Value>: @unchecked Sendable { let value: Value }

    static func alone<Value>(_ work: @escaping () throws -> Value) async throws -> Value {
        let work = Carried(value: work)
        let result: Carried<Value> = try await withCheckedThrowingContinuation { waiting in
            queue.async { waiting.resume(with: Result { Carried(value: try work.value()) }) }
        }
        return result.value
    }
}
