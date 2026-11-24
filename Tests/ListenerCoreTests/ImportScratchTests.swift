import Foundation
import Synchronization
import Testing

@testable import ListenerCore

struct ImportScratchTests {
    @Test func theFolderIsDeletedWhenTheWorkIsDone() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }

        let folder = try await scratch.withFolder { folder in
            try Data("audio".utf8).write(to: folder.appendingPathComponent("audio.m4a"))
            #expect(contents(of: scratch.root) == [folder.lastPathComponent])
            return folder
        }

        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(contents(of: scratch.root).isEmpty)
    }

    @Test func theFolderIsDeletedWhenTheWorkFails() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }

        await #expect(throws: ImportError.noSpeech) {
            try await scratch.withFolder { folder in
                try Data("audio".utf8).write(to: folder.appendingPathComponent("audio.m4a"))
                throw ImportError.noSpeech
            }
        }

        #expect(contents(of: scratch.root).isEmpty)
    }

    @Test func theFolderIsDeletedWhenTheWorkIsCancelled() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }
        let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)

        let work = Task {
            try await scratch.withFolder { folder in
                try Data("audio".utf8).write(to: folder.appendingPathComponent("audio.m4a"))
                startedContinuation.yield()
                try await Task.sleep(for: .seconds(60))
            }
        }
        _ = await started.first { _ in true }
        #expect(contents(of: scratch.root).count == 1)
        work.cancel()

        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(contents(of: scratch.root).isEmpty)
    }

    @Test func aSweepDeletesWhatAKilledImportLeft() throws {
        let outside = try temporaryDirectory("strays")
        defer { try? FileManager.default.removeItem(at: outside) }
        let stray = outside.appendingPathComponent("converted.raw")
        let asked = Mutex<[Date]>([])
        let scratch = try makeScratch { since in
            asked.withLock { $0.append(since) }
            return [stray]
        }
        defer { removeScratch(scratch) }
        // What a force quit leaves: the import's folder, and the recognizer's own copy.
        let leftover = scratch.root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: leftover.appendingPathComponent("audio.m4a"))
        try Data("samples".utf8).write(to: stray)

        #expect(scratch.sweep())

        #expect(contents(of: scratch.root).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stray.path))
        // Asked for what was written since the leftover folder was made, not before.
        let since = try #require(asked.withLock { $0.first })
        #expect(since <= Date())
    }

    @Test func aSweepLeavesARunningImportAlone() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }

        try await scratch.withFolder { folder in
            let audio = folder.appendingPathComponent("audio.m4a")
            try Data("audio".utf8).write(to: audio)
            #expect(!scratch.sweep())
            #expect(FileManager.default.fileExists(atPath: audio.path))
        }

        #expect(scratch.sweep())
    }

    @Test func theNextImportStartsByDeletingLeftovers() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }
        let leftover = scratch.root.appendingPathComponent("left-by-a-crash")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: leftover.appendingPathComponent("audio.m4a"))

        try await scratch.withFolder { folder in
            #expect(contents(of: scratch.root) == [folder.lastPathComponent])
        }
    }

    @Test func oneImportWaitsForAnother() async throws {
        let scratch = try makeScratch()
        defer { removeScratch(scratch) }
        let (firstRunning, firstContinuation) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseContinuation) = AsyncStream.makeStream(of: Void.self)
        let (waiting, waitingContinuation) = AsyncStream.makeStream(of: Void.self)
        let order = Collected<String>()

        let first = Task {
            try await scratch.withFolder { _ in
                firstContinuation.yield()
                _ = await release.first { _ in true }
                order.add("first done")
            }
        }
        _ = await firstRunning.first { _ in true }
        let second = Task {
            try await scratch.withFolder(onWait: { waitingContinuation.yield() }) { folder in
                order.add("second running")
                // The first import's folder is gone by the time the second has one.
                #expect(contents(of: scratch.root) == [folder.lastPathComponent])
            }
        }
        _ = await waiting.first { _ in true }
        releaseContinuation.yield()

        try await first.value
        try await second.value
        #expect(order.all == ["first done", "second running"])
        #expect(contents(of: scratch.root).isEmpty)
    }
}

/// A scratch folder of the test's own, so tests never touch a real import's audio.
func makeScratch(strays: @escaping @Sendable (Date) -> [URL] = { _ in [] }) throws -> ImportScratch {
    let parent = try temporaryDirectory("scratch")
    return ImportScratch(root: parent.appendingPathComponent("imports", isDirectory: true), strays: strays)
}

func removeScratch(_ scratch: ImportScratch) {
    try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent())
}

/// The names of what is in a folder; nothing for a folder that is not there.
func contents(of folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}
