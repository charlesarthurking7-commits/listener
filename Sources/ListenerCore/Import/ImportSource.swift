import Foundation

public enum ImportError: Error, Equatable, CustomStringConvertible {
    case notALinkOrFile(String)
    case isAFolder(String)
    case noSpeech

    public var description: String {
        switch self {
        case .notALinkOrFile(let text):
            "\"\(text)\" is not an http or https link, or a file on this Mac."
        case .isAFolder(let name):
            "\(name) is a folder. Choose a recording inside it."
        case .noSpeech:
            "No speech was found in the recording."
        }
    }
}

/// A recording to transcribe: a link to a video, or a file on this Mac.
public enum ImportSource: Sendable, Equatable {
    case link(URL)
    case file(URL)

    /// What was typed, pasted or dropped. A file is looked for first, so a file whose
    /// name looks like a link is still a file. Only http and https links are taken.
    public init(_ text: String, paths: ListenerPaths = .current) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var isDirectory: ObjCBool = false
        let path = paths.expandingTilde(text)
        if !text.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            let file = URL(fileURLWithPath: path).standardizedFileURL
            guard !isDirectory.boolValue else {
                throw ImportError.isAFolder(file.lastPathComponent)
            }
            self = .file(file)
            return
        }
        guard !text.contains(where: \.isWhitespace), let link = URL(string: text),
            ["http", "https"].contains(link.scheme?.lowercased()), link.host?.isEmpty == false
        else {
            throw ImportError.notALinkOrFile(text)
        }
        self = .link(link)
    }

    /// A dropped or chosen item.
    public init(_ url: URL) throws {
        try self.init(url.isFileURL ? url.path : url.absoluteString)
    }

    /// What to call the recording until a link has given its title: the file's name
    /// without its extension, or the link without "https://".
    public var name: String {
        switch self {
        case .file(let file):
            return file.deletingPathExtension().lastPathComponent
        case .link(let link):
            let text = Self.withoutTrackingCodes(link).absoluteString
            return String(text.dropFirst((link.scheme?.count ?? 0) + 3).trimmingPrefix("www."))
        }
    }

    /// Where the recording came from, as saved with it: the link, or the file's name.
    public var origin: String {
        switch self {
        case .file(let file): file.lastPathComponent
        case .link(let link): Self.withoutTrackingCodes(link).absoluteString
        }
    }

    /// What sites add to a link when it is copied, to see where a visit came from. They
    /// say nothing about which video it is.
    private static let trackingCodes: Set<String> = ["pp", "si", "feature", "fbclid", "gclid"]

    /// `link` as it is worth showing and keeping: without tracking codes.
    public static func withoutTrackingCodes(_ link: URL) -> URL {
        guard var parts = URLComponents(url: link, resolvingAgainstBaseURL: false), let items = parts.queryItems
        else {
            return link
        }
        let kept = items.filter { !trackingCodes.contains($0.name) && !$0.name.hasPrefix("utm_") }
        guard kept.count < items.count else {
            return link
        }
        parts.queryItems = kept.isEmpty ? nil : kept
        return parts.url ?? link
    }
}
