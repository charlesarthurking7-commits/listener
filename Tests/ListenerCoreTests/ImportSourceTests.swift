import Foundation
import Testing

@testable import ListenerCore

struct ImportSourceTests {
    @Test func httpAndHttpsLinksAreTaken() throws {
        let link = try ImportSource("  https://www.youtube.com/watch?v=abc123\n")

        #expect(link == .link(URL(string: "https://www.youtube.com/watch?v=abc123")!))
        #expect(link.name == "youtube.com/watch?v=abc123")
        #expect(link.origin == "https://www.youtube.com/watch?v=abc123")
        #expect(try ImportSource("HTTP://example.com/talk") == .link(URL(string: "HTTP://example.com/talk")!))
    }

    @Test(arguments: [
        "", "talk", "file:///etc/passwd", "ftp://example.com/talk.mp4", "javascript:alert(1)", "https://",
        "--exec=rm https://example.com", "https://example.com/a b",
    ])
    func anythingElseThatIsNotAFileIsRefused(text: String) {
        #expect(throws: ImportError.notALinkOrFile(text)) { try ImportSource(text) }
    }

    @Test func aFileIsFoundByItsPathWithTheHomeFolderExpanded() throws {
        let home = try temporaryDirectory("source")
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("Board memo.m4a")
        try Data().write(to: file)
        let paths = ListenerPaths(home: home)

        let source = try ImportSource("~/Board memo.m4a", paths: paths)

        #expect(source == .file(file.standardizedFileURL))
        #expect(source.name == "Board memo")
        #expect(source.origin == "Board memo.m4a")
        #expect(try ImportSource(file) == source)
        #expect(throws: ImportError.isAFolder(home.lastPathComponent)) { try ImportSource(home) }
    }

    @Test func aDroppedLinkIsALink() throws {
        let link = URL(string: "https://example.com/talk")!
        #expect(try ImportSource(link) == .link(link))
    }
}
