import Foundation
import Synchronization

/// Stands in for the screen in tests and the scripted demo: the same picture every
/// time, or the same failure.
public final class ScriptedScreenCamera: ScreenCamera {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    public static let picture = PromptImage(data: Data("a picture of the screen".utf8), mediaType: "image/jpeg")

    private let failure: Failure?
    private let delay: Duration
    private let taken = Mutex(0)

    /// `delay` is how long each picture takes.
    public init(failing reason: String? = nil, delay: Duration = .zero) {
        failure = reason.map(Failure.init)
        self.delay = delay
    }

    /// How many pictures have been asked for.
    public var pictureCount: Int { taken.withLock { $0 } }

    public func picture() async throws -> PromptImage {
        taken.withLock { $0 += 1 }
        try await Task.sleep(for: delay)
        if let failure {
            throw failure
        }
        return Self.picture
    }
}
