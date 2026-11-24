import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

public enum ImportScratchError: Error, Equatable, CustomStringConvertible {
    case lockFailed(path: String, code: Int32)
    case notDeleted(path: String)

    public var description: String {
        switch self {
        case .lockFailed(let path, let code):
            "Could not lock \(path) for an import (error \(code))."
        case .notDeleted(let path):
            "The import's audio could not be deleted. It is in \(path)."
        }
    }
}

/// Where imports put audio: what a link downloads, and anything extracted or converted
/// on the way to the recognizer. Each import works in a folder of its own under `root`,
/// which is deleted when the import ends, however it ends. Only a crash or a force quit
/// can leave one behind, and `sweep` deletes those.
///
/// One import runs at a time on the Mac, across the app and the command line: each holds
/// a lock on a file beside the root for as long as it has audio on disk. Whoever holds
/// the lock knows that anything under the root is a leftover, so a sweep never deletes
/// audio that an import is still reading. The lock goes when its process dies.
public struct ImportScratch: Sendable {
    public var root: URL
    /// Audio a recognizer wrote outside the root since a date, to delete with the import
    /// that started then.
    public var strays: @Sendable (Date) -> [URL]

    public init(root: URL = ImportScratch.standardRoot, strays: @escaping @Sendable (Date) -> [URL] = { _ in [] }) {
        self.root = root
        self.strays = strays
    }

    /// `Listener/imports` in the Mac's temporary folder.
    public static var standardRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Listener/imports", isDirectory: true)
    }

    /// Runs `body` with a new, empty folder for an import's audio and deletes the folder
    /// when `body` returns or throws. An import running elsewhere is waited for first,
    /// with `onWait` called once.
    public func withFolder<Value>(
        onWait: () -> Void = {}, _ body: (URL) async throws -> Value
    ) async throws -> Value {
        let lock = try await FileLock.acquire(lockFile, onWait: onWait)
        defer { lock.release() }
        clear()
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let value: Value
        do {
            value = try await body(folder)
        } catch {
            clear()
            throw error
        }
        clear()
        guard !FileManager.default.fileExists(atPath: folder.path) else {
            throw ImportScratchError.notDeleted(path: folder.path)
        }
        return value
    }

    /// Deletes what a crashed or force quit import left behind. While an import is
    /// running anywhere it leaves everything alone and returns false: what is there is
    /// in use, and that import deletes it when it ends.
    @discardableResult
    public func sweep() -> Bool {
        guard let lock = try? FileLock.tryAcquire(lockFile) else {
            return false
        }
        defer { lock.release() }
        clear()
        return true
    }

    private var lockFile: URL { root.appendingPathExtension("lock") }

    /// Deletes every import's folder, with any audio written outside it since it was
    /// made. Only called holding the lock.
    private func clear() {
        let manager = FileManager.default
        let folders =
            (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            for stray in strays(created) {
                try? manager.removeItem(at: stray)
            }
            try? manager.removeItem(at: folder)
        }
    }
}

/// An exclusive lock on a file, shared between processes. The system drops it when the
/// file is closed, which includes the process dying.
private struct FileLock {
    private let descriptor: Int32

    /// Nil while another holder has the lock.
    static func tryAcquire(_ file: URL) throws -> FileLock? {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw ImportScratchError.lockFailed(path: file.path, code: errno)
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            if code == EWOULDBLOCK {
                return nil
            }
            throw ImportScratchError.lockFailed(path: file.path, code: code)
        }
        return FileLock(descriptor: descriptor)
    }

    static func acquire(_ file: URL, onWait: () -> Void) async throws -> FileLock {
        var waited = false
        while true {
            if let lock = try tryAcquire(file) {
                return lock
            }
            if !waited {
                waited = true
                onWait()
            }
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    func release() {
        close(descriptor)
    }
}
