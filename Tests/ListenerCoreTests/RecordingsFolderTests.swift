import Foundation
import Testing

@testable import ListenerCore

struct RecordingsFolderTests {
    @Test func recordingsAreKeptBesideTheCallsNotAmongThem() {
        let paths = ListenerPaths(home: URL(fileURLWithPath: "/Users/someone"))
        let support = "/Users/someone/Library/Application Support/Listener"

        #expect(SessionStore.root(for: StorageSettings(), paths: paths).path == "\(support)/sessions")
        #expect(SessionStore.recordingsRoot(for: StorageSettings(), paths: paths).path == "\(support)/recordings")
        #expect(
            SessionStore.roots(for: StorageSettings(), paths: paths).map(\.lastPathComponent)
                == ["sessions", "recordings"])
    }

    @Test func theRecordingsFolderCanBeSetWithTheHomeFolderExpanded() throws {
        let home = try temporaryDirectory("recordings-folder")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = ListenerPaths(home: home)
        let file = home.appendingPathComponent("settings.json")
        try Data(#"{"storage": {"recordingsDirectory": "~/Transcripts"}}"#.utf8).write(to: file)

        let loaded = try SettingsLoader(paths: paths).load(explicitPath: file.path)

        #expect(loaded.warnings.isEmpty)
        #expect(loaded.settings.storage.recordingsDirectory == home.appendingPathComponent("Transcripts").path)
        #expect(
            SessionStore.recordingsRoot(for: loaded.settings.storage, paths: paths).path
                == home.appendingPathComponent("Transcripts").path)
        // Calls stay where they were.
        #expect(loaded.settings.storage.directory == nil)
    }

    @Test func aRecordingSaysWhichSiteItCameFrom() {
        func site(_ source: String) -> String? {
            SessionRecord.Recording(source: source, title: "", duration: 0).site
        }

        #expect(site("https://www.youtube.com/watch?v=abc123") == "youtube.com")
        #expect(site("https://vimeo.com/12345") == "vimeo.com")
        #expect(site("Board memo.m4a") == nil)
        #expect(site("http-notes.m4a") == nil)
    }
}
